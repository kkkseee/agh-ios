import SwiftUI
import Combine

// MARK: - v6.20: производные данные Журнала — сборка в фоне

/// Готовый снимок производных данных Журнала, который читает экран:
/// лента (строки + устройства), отфильтрованные строки, секции дней,
/// домены для меток маршрута и подпись источников.
struct V5LogDerivedSnapshot: @unchecked Sendable {
    var feed = V5JournalFeed.Result()
    var allRows: [V5MergedRow] = []
    var rows: [V5MergedRow] = []
    /// Сколько строк подходит под устройство/поиск/фильтр — до лимита показа.
    var matchingCount = 0
    var daySections: [V5LogDaySection] = []
    var routeDomains: [String] = []
    var routeKey = ""
    var sourceSummary = ""
    /// Ключ входа (`derivedKey`), по которому собран этот снимок.
    var signature = ""
}

/// Вход фоновой сборки — только значения: копии массивов (COW), фильтры и
/// ключ. `Sendable`, поэтому его можно передать в `Task.detached`.
struct V5LogDerivedInput: Sendable {
    let key: String
    let snapshot: V5JournalFeedSnapshot
    let deviceID: String
    let logFilter: V5LogTrafficFilter
    let search: String
    let visibleLimit: Int
    let dateFilter: V5LogDayFilter
    /// v6.26: склейка DNS-записи (`A`/`AAAA`/`HTTPS`) и `TCP :443` одного
    /// домена и устройства рядом по времени (0–3 с) в одну строку.
    let mergeDnsAndTcp: Bool
}

/// Чистая сборка производных данных Журнала. Выполняется вне главного
/// актора (`Task.detached`): сборка 16 000+ строк, фильтрация, дни, домены
/// меток маршрута больше не блокируют прокрутку.
enum V5LogDeriver {
    static func derive(input: V5LogDerivedInput,
                       rowCache: inout V5JournalFeed.RowCache) -> V5LogDerivedSnapshot {
        let built = V5JournalFeed.build(snapshot: input.snapshot, rowCache: &rowCache)
        var out = V5LogDerivedSnapshot()
        out.feed = built
        out.signature = input.key

        // 1. Лента с учётом выбранной даты.
        let all: [V5MergedRow]
        if input.dateFilter == .all {
            all = built.rows
        } else {
            all = built.rows.filter { input.dateFilter.matches($0.date) }
        }
        out.allRows = all

        // 2. Устройство, фильтр трафика и поиск — до лимита показа, чтобы
        //    знать честное «сколько всего подходит» для подписи.
        let wantedID = input.deviceID.trimmingCharacters(in: .whitespacesAndNewlines)
        let picked: V5JournalDevice? = wantedID.isEmpty
            ? nil : built.devices.first { $0.id == wantedID }
        let q = input.search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var filtered: [V5MergedRow] = []
        filtered.reserveCapacity(all.count)
        for row in all {
            if let picked, row.deviceID != picked.id { continue }
            if !input.logFilter.matches(row) { continue }
            if !q.isEmpty {
                guard row.domain.lowercased().contains(q)
                    || row.device.lowercased().contains(q)
                    || (row.ip ?? "").contains(q) else { continue }
            }
            filtered.append(row)
        }
        // v6.26: склейка «A + TCP :443» одного домена и устройства (тумблер
        // `mergeDnsAndTcp`) — до лимита показа, чтобы склеенная строка не
        // выпадала за край ленты.
        if input.mergeDnsAndTcp {
            filtered = V5LogDeriver.mergeDnsTCP(filtered)
        }
        out.matchingCount = filtered.count

        // Для выбранного дня лимит не нужен: он уже ограничен догруженным
        // журналом дня. У NextDNS-устройства лимит тоже не нужен: страницы
        // приходят по курсору, и всё догруженное должно быть видно.
        let unlimited = input.dateFilter.historyDay != nil || picked?.kind == .nextdns
        let limit = unlimited ? Int.max : input.visibleLimit
        let limited: [V5MergedRow] = filtered.count > limit ? Array(filtered.prefix(limit)) : filtered
        out.rows = limited

        // 3. Дни ленты: по разделу на день — заголовок-разделитель и строки.
        let cal = Calendar.current
        var sections: [V5LogDaySection] = []
        sections.reserveCapacity(8)
        var currentDay: Date?
        var hasCurrent = false
        var currentRows: [V5MergedRow] = []
        func flushSection() {
            guard hasCurrent, !currentRows.isEmpty else { return }
            let stamp = currentDay.map { "day|\(Int($0.timeIntervalSince1970))" } ?? "day|none"
            sections.append(V5LogDaySection(id: stamp, day: currentDay, rows: currentRows))
            currentRows = []
        }
        for row in limited {
            if let date = row.date {
                let day = cal.startOfDay(for: date)
                if !hasCurrent || currentDay != day {
                    flushSection()
                    currentDay = day
                    hasCurrent = true
                }
            }
            currentRows.append(row)
        }
        flushSection()
        out.daySections = sections

        // 4. Домены для пакетной метки маршрута — один раз на смену набора
        //    строк, а не на каждый пересчёт body.
        var seen = Set<String>()
        var domains: [String] = []
        for row in limited where row.source != "NextDNS" {
            let d = row.routeKey.isEmpty ? routeDomainKey(row.domain) : row.routeKey
            guard !d.isEmpty else { continue }
            if seen.insert(d).inserted { domains.append(d) }
        }
        out.routeDomains = domains
        if domains.isEmpty {
            out.routeKey = ""
        } else {
            var hasher = Hasher()
            for d in domains { hasher.combine(d) }
            out.routeKey = "\(domains.count)|\(hasher.finalize())"
        }

        // 5. v6.26: из каких источников собрана ТЕКУЩАЯ отфильтрованная лента —
        // для подписи справа сверху (у «iPhone Ler» честно «Flint 4», а не
        // «Flint 4 · NextDNS · С улицы» со всего дома).
        var hasFlint = false, hasNextDNS = false, hasStreet = false
        for row in limited {
            switch row.source {
            case "Flint 4": hasFlint = true
            case "NextDNS": hasNextDNS = true
            case "С улицы": hasStreet = true
            default: break
            }
            if hasFlint && hasNextDNS && hasStreet { break }
        }
        var parts: [String] = []
        if hasFlint { parts.append("Flint 4") }
        if hasNextDNS { parts.append("NextDNS") }
        if hasStreet { parts.append("С улицы") }
        out.sourceSummary = parts.joined(separator: " · ")
        return out
    }
}

extension V5LogDeriver {
    /// Порт `TCP :443` из подписи соединения с улицы («TCP :443» → «:443»).
    static func tcp443Port(_ connection: String) -> String? {
        let s = connection.trimmingCharacters(in: .whitespaces)
        guard s.uppercased().hasPrefix("TCP") else { return nil }
        guard let r = s.range(of: ":443") else { return nil }
        let after = s[r.upperBound...]
        if let first = after.first, first.isNumber { return nil }
        return ":443"
    }

    /// v6.26: склейка DNS-записи (`A`/`AAAA`/`HTTPS`) и `TCP :443` одного
    /// домена и устройства, если они рядом по времени (0–3 с). Остаётся
    /// DNS-строка (у неё правило, ответ и задержка), а к ней приклеивается
    /// подпись `:443` и само соединение — для карточки подробностей.
    static func mergeDnsTCP(_ rows: [V5MergedRow]) -> [V5MergedRow] {
        let dnsTypes: Set<String> = ["A", "AAAA", "HTTPS"]
        // Первый проход: для каждой DNS-строки ищем ближайшее TCP :443
        // того же домена и устройства в окне 3 с (один к одному).
        var partner = [Int: Int]()      // индекс DNS-строки → индекс TCP-строки
        var used = Set<Int>()
        for i in rows.indices {
            let row = rows[i]
            guard row.connection == nil,
                  let qt = row.qtype?.uppercased(), dnsTypes.contains(qt),
                  let date = row.date else { continue }
            let ts = date.timeIntervalSince1970
            var best: (idx: Int, delta: Double)? = nil
            for j in rows.indices where j != i && !used.contains(j) {
                let other = rows[j]
                guard let conn = other.connection, tcp443Port(conn) != nil,
                      other.deviceID == row.deviceID,
                      other.domain.lowercased() == row.domain.lowercased(),
                      let od = other.date else { continue }
                let delta = abs(od.timeIntervalSince1970 - ts)
                guard delta <= 3.0 else { continue }
                if best == nil || delta < best!.delta { best = (j, delta) }
            }
            if let best {
                partner[i] = best.idx
                used.insert(best.idx)
            }
        }
        // Второй проход: DNS-строка остаётся одна со склеенной подписью,
        // её TCP-партнёр в ленту не попадает.
        var out: [V5MergedRow] = []
        out.reserveCapacity(rows.count)
        for i in rows.indices {
            if used.contains(i) { continue }
            var row = rows[i]
            if let p = partner[i], let conn = rows[p].connection {
                row.mergedConnection = conn
                row.mergedPort = ":443"
            }
            out.append(row)
        }
        return out
    }
}

/// v6.20: хранилище производных данных Журнала. Экран читает `snapshot`,
/// а пересчёт запускает `reload(input:)` — сборка идёт в `Task.detached`,
/// готовый результат приходит обратно на главный актор. Во время пересчёта
/// на экране остаётся предыдущий снимок (без пустоты и мигания).
@MainActor
final class V5LogDerivedStore: ObservableObject {
    @Published private(set) var snapshot = V5LogDerivedSnapshot()

    /// Ключ последнего запрошенного пересчёта (защита от повторного запуска).
    private(set) var requestedKey = ""

    /// Контекст, от которого зависит кэш строк Flint 4: имена устройств и
    /// фильтры (`V5JournalFeed.Result` строки AGH кэшируются по id).
    var flintContext = ""

    /// v6.19: последняя подпись меток маршрута, применённая вне прокрутки —
    /// во время свайпа лента не пересобирается из-за пришедших меток.
    var routeBadgeSig = ""

    /// v6.20: кэш счётчика «↑ N новых» — чтобы не пересчитывать срез новых
    /// записей на каждом обновлении тела экрана.
    var pendingKey = ""
    var pendingValue = 0

    private var rowCache = V5JournalFeed.RowCache()
    private var generation = 0
    private var buildTask: Task<Void, Never>?

    /// Сменились имена устройств или фильтры — строки Flint 4 собираются заново.
    func resetFlintRowCache(context: String) {
        rowCache.flint.removeAll(keepingCapacity: true)
        flintContext = context
    }

    /// v6.20: дождаться, пока текущая фоновая сборка применит снимок
    /// (`performLoadMore` так честно считает, прибавилось ли строк).
    func awaitApply() async {
        await buildTask?.value
    }

    /// Запустить фоновый пересчёт, если ключ входа изменился.
    func reload(input: V5LogDerivedInput) {
        guard input.key != requestedKey else { return }
        requestedKey = input.key
        generation += 1
        let gen = generation
        let cacheCopy = rowCache
        buildTask?.cancel()
        buildTask = Task.detached(priority: .userInitiated) { [weak self] in
            var cache = cacheCopy
            let out = V5LogDeriver.derive(input: input, rowCache: &cache)
            if Task.isCancelled { return }
            let finalCache = cache
            await MainActor.run { [weak self] in
                guard let self, self.generation == gen else { return }
                self.rowCache = finalCache
                self.snapshot = out
            }
        }
    }
}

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
    /// v6.27: склейка пары DNS-записей `A` + `HTTPS` (+ `AAAA`) одного
    /// домена, устройства, источника, статуса и маршрута в окне 0–3 с.
    let mergeDnsTypes: Bool
    /// v6.34: пересчёт для явной подгрузки ленты (`loadMore`): снимок
    /// применяется сразу, даже если палец ещё листает — старые записи
    /// приходят до того, как пользователь упрётся в самый низ.
    let bypassScrollGate: Bool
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
        for (n, row) in all.enumerated() {
            // v6.28: отмена сборки (пришёл новый вход) — выходим без
            // перезаписи свежего снимка (стор проверит Task.isCancelled).
            if n & 1023 == 0 && Task.isCancelled { return out }
            if let picked, row.deviceID != picked.id { continue }
            if !input.logFilter.matches(row) { continue }
            if !q.isEmpty {
                guard row.domain.lowercased().contains(q)
                    || row.device.lowercased().contains(q)
                    || (row.ip ?? "").contains(q) else { continue }
            }
            filtered.append(row)
        }
        // v6.27: склейка «A + HTTPS (+ AAAA)» одного домена, устройства,
        // источника, статуса и маршрута (тумблер `mergeDnsTypes`) — до лимита
        // показа. Выполняется первой: если включён и `mergeDnsAndTcp`, TCP :443
        // цепляется уже к склеенной DNS-строке.
        if input.mergeDnsTypes {
            filtered = V5LogDeriver.mergeDnsRecords(filtered)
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
        for (n, row) in limited.enumerated() {
            if n & 1023 == 0 && Task.isCancelled { return out }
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
        //    v6.34: локальный reverse-DNS и служебные имена (`*.in-addr.arpa`,
        //    `*.ip6.arpa`, `*.local`, `*.lan`, `home.arpa`) и строки типа
        //    `PTR` в очередь `route_map` не попадают — сама строка в ленте
        //    остаётся как была.
        var seen = Set<String>()
        var domains: [String] = []
        for (n, row) in limited.enumerated() where row.source != "NextDNS" {
            if n & 1023 == 0 && Task.isCancelled { return out }
            let d = row.routeKey.isEmpty ? routeDomainKey(row.domain) : row.routeKey
            guard !d.isEmpty else { continue }
            if routeMapSkipsKey(d) { continue }
            if row.qtype?.uppercased() == "PTR" { continue }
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

    /// v6.27: склейка DNS-записей `A` + `HTTPS` (+ `AAAA`) одного домена
    /// в одну строку «A · HTTPS · 3 мс».
    ///
    /// Жёсткие правила безопасности (чтобы ничего не потерять):
    /// - только один домен (без учёта регистра), одно устройство (`deviceID`),
    ///   один источник (`source`), одинаковый статус (`blocked`), одинаковый
    ///   маршрут (`routeKey`; route_map строится по домену, так что у одного
    ///   домена маршрут один — сравнение защищает от расхождений),
    /// - только записи `A` / `AAAA` / `HTTPS` без `connection` и с датой,
    /// - окно ≤ 3 с от основной (самой свежей) строки пачки,
    /// - не больше одной записи каждого типа в пачке (повторные запросы того
    ///   же типа остаются отдельными строками),
    /// - основная строка — самая свежая (первая в ленте), порядок остальных
    ///   строк не меняется;
    /// - пинг строки — максимальный среди склеенных записей;
    /// - все записи пачки сохраняются в `mergedDnsDetails` для карточки.
    static func mergeDnsRecords(_ rows: [V5MergedRow]) -> [V5MergedRow] {
        let dnsTypes: Set<String> = ["A", "AAAA", "HTTPS"]
        struct BucketKey: Hashable {
            let domain: String
            let device: String
            let source: String
            let blocked: Bool
            let route: String
        }
        // Кандидаты группируются по ключу — сравнение идёт только внутри
        // своей небольшой корзины, а не по всей ленте (16 000+ строк).
        var buckets: [BucketKey: [Int]] = [:]
        for (i, row) in rows.enumerated() {
            if i & 1023 == 0 && Task.isCancelled { return rows }
            guard row.connection == nil, row.date != nil,
                  let qt = row.qtype?.uppercased(), dnsTypes.contains(qt) else { continue }
            let key = BucketKey(domain: row.domain.lowercased(),
                                device: row.deviceID,
                                source: row.source,
                                blocked: row.blocked,
                                route: row.routeKey)
            buckets[key, default: []].append(i)
        }

        var consumed = Set<Int>()
        var mergedInto: [Int: [Int]] = [:]   // основная строка → поглощённые
        var bucketNo = 0
        for (_, indices) in buckets {
            bucketNo += 1
            if bucketNo & 255 == 0 && Task.isCancelled { return rows }
            // Лента отсортирована от свежих к старым: индекс меньше — новее,
            // поэтому внутри корзины даты идут не возрастая.
            for i in indices where !consumed.contains(i) {
                if i & 1023 == 0 && Task.isCancelled { return rows }
                let anchor = rows[i]
                guard let anchorDate = anchor.date,
                      let anchorType = anchor.qtype?.uppercased() else { continue }
                let anchorTs = anchorDate.timeIntervalSince1970
                // По одной ближайшей записи каждого другого типа.
                var best: [String: (idx: Int, delta: Double)] = [:]
                for j in indices where j > i && !consumed.contains(j) {
                    let other = rows[j]
                    guard let t = other.qtype?.uppercased(), t != anchorType,
                          let od = other.date else { continue }
                    let odTs = od.timeIntervalSince1970
                    // v6.28: ранний break — строки старше (в корзине тоже
                    // свежие→старые); дальше разница только растёт.
                    if anchorTs - odTs > 3.0 { break }
                    let delta = abs(odTs - anchorTs)
                    guard delta <= 3.0 else { continue }
                    if let cur = best[t], cur.delta <= delta { continue }
                    best[t] = (j, delta)
                }
                guard !best.isEmpty else { continue }
                let group = best.values.map { $0.idx }.sorted()
                for idx in group { consumed.insert(idx) }
                mergedInto[i] = group
            }
        }
        guard !mergedInto.isEmpty else { return rows }

        var out: [V5MergedRow] = []
        out.reserveCapacity(rows.count - consumed.count)
        for i in rows.indices {
            if consumed.contains(i) { continue }
            var row = rows[i]
            if let group = mergedInto[i] {
                let all = [i] + group
                var details: [V5LogMergedDnsRecord] = []
                details.reserveCapacity(all.count)
                var maxElapsed: Double? = nil
                var types = Set<String>()
                for idx in all {
                    let r = rows[idx]
                    let t = (r.qtype ?? "").uppercased()
                    types.insert(t)
                    if let v = r.elapsedValue {
                        maxElapsed = max(maxElapsed ?? v, v)
                    }
                    details.append(V5LogMergedDnsRecord(
                        id: r.id,
                        type: t,
                        elapsed: r.elapsed,
                        elapsedValue: r.elapsedValue,
                        answers: r.answers,
                        blocked: r.blocked,
                        rule: r.rule,
                        time: r.timeWithDate.isEmpty ? r.time : r.timeWithDate,
                        stamp: r.stamp ?? r.time))
                }
                // «A · AAAA · HTTPS» — всегда в одном каноническом порядке.
                let order = ["A", "AAAA", "HTTPS"]
                let label = order.filter { types.contains($0) }.joined(separator: " · ")
                row.mergedTypesLabel = label.isEmpty ? nil : label
                row.mergedDnsDetails = details
                // Пинг строки — максимальный: медленный запрос не спрятать
                // за быстрым кэш-ответом.
                if let maxElapsed {
                    row.elapsedValue = maxElapsed
                    row.elapsedText = V5MergedRow.formatElapsed(maxElapsed)
                }
            }
            out.append(row)
        }
        return out
    }

    /// v6.26: склейка DNS-записи (`A`/`AAAA`/`HTTPS`) и `TCP :443` одного
    /// домена и устройства, если они рядом по времени (0–3 с). Остаётся
    /// DNS-строка (у неё правило, ответ и задержка), а к ней приклеивается
    /// подпись `:443` и само соединение — для карточки подробностей.
    static func mergeDnsTCP(_ rows: [V5MergedRow]) -> [V5MergedRow] {
        let dnsTypes: Set<String> = ["A", "AAAA", "HTTPS"]
        struct BucketKey: Hashable {
            let domain: String
            let device: String
        }
        // v6.28: O(N) вместо O(N²) — DNS-строки и TCP :443 группируются в
        // корзины по (домен в нижнем регистре, deviceID), партнёр ищется
        // только внутри своей небольшой корзины (а не по всей ленте 16 000+).
        var dnsBuckets: [BucketKey: [Int]] = [:]
        var tcpBuckets: [BucketKey: [Int]] = [:]
        for (i, row) in rows.enumerated() {
            if i & 1023 == 0 && Task.isCancelled { return rows }
            let key = BucketKey(domain: row.domain.lowercased(), device: row.deviceID)
            if row.connection == nil {
                guard let qt = row.qtype?.uppercased(), dnsTypes.contains(qt),
                      row.date != nil else { continue }
                dnsBuckets[key, default: []].append(i)
            } else if let conn = row.connection, tcp443Port(conn) != nil, row.date != nil {
                tcpBuckets[key, default: []].append(i)
            }
        }
        // Второй проход: для каждой DNS-строки ищем ближайшее TCP :443
        // того же домена и устройства в окне 3 с (один к одному).
        var partner = [Int: Int]()      // индекс DNS-строки → индекс TCP-строки
        var used = Set<Int>()
        var bucketNo = 0
        for (key, dnsIndices) in dnsBuckets {
            guard let tcpIndices = tcpBuckets[key], !tcpIndices.isEmpty else { continue }
            bucketNo += 1
            if bucketNo & 255 == 0 && Task.isCancelled { return rows }
            // Оба массива отсортированы от свежих к старым (индекс меньше — новее).
            for i in dnsIndices {
                if i & 1023 == 0 && Task.isCancelled { return rows }
                guard let date = rows[i].date else { continue }
                let ts = date.timeIntervalSince1970
                var best: (idx: Int, delta: Double)? = nil
                for j in tcpIndices {
                    if used.contains(j) { continue }
                    guard let od = rows[j].date else { continue }
                    let odTs = od.timeIntervalSince1970
                    let delta = abs(odTs - ts)
                    if delta > 3.0 {
                        // Корзина отсортирована от свежих к старым: этот TCP
                        // уже старше окна 3 с — все следующие ещё старше.
                        if odTs < ts - 3.0 { break }
                        continue
                    }
                    if best == nil || delta < best!.delta { best = (j, delta) }
                }
                if let best {
                    partner[i] = best.idx
                    used.insert(best.idx)
                }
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
    /// v6.33: готовый снимок, пришедший во время прокрутки: применяем после
    /// её остановки (`applyDeferredIfNeeded()`), чтобы `@Published snapshot`
    /// не пересобирал `LogV5View.body` прямо под пальцем.
    private var deferredApply: (gen: Int, out: V5LogDerivedSnapshot, cache: V5JournalFeed.RowCache)?
    /// v6.30: ожидающие применения снимка (`performLoadMore` — «до/после»
    /// страницы). Продолжения возобновляются, когда приедет снимок с их
    /// ключом (или ключ устарел из-за нового запроса).
    private var applyWaiters: [(key: String, cont: CheckedContinuation<Void, Never>)] = []
    /// v6.30: ключ, запрошенный последним (ещё до дебаунса) — по нему видно,
    /// ждать ли пересчёт дальше или ключ ожидающего уже устарел.
    var pendingKeyHint = ""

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

    /// v6.30: дождаться снимка с конкретным ключом входа. Нужен, когда
    /// пересчёт отложен (прокрутка / коалессирующий дебаунс) — тогда
    /// `buildTask` ещё не создан, а `awaitApply()` вернулся бы раньше времени.
    func awaitApplied(key: String) async {
        if snapshot.signature == key { return }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            if snapshot.signature == key {
                cont.resume()
            } else {
                applyWaiters.append((key: key, cont: cont))
            }
        }
    }

    private func resumeWaiters(appliedKey: String) {
        guard !applyWaiters.isEmpty else { return }
        let current = requestedKey
        let hint = pendingKeyHint
        var ready: [CheckedContinuation<Void, Never>] = []
        var rest: [(key: String, cont: CheckedContinuation<Void, Never>)] = []
        for waiter in applyWaiters {
            // Точное совпадение — снимок для этого ожидающего применён.
            // Устарел — запрошен/применён уже другой ключ (а не тот, что
            // ещё ждёт своего дебаунса).
            let superseded = hint.isEmpty ? (waiter.key != current) : (waiter.key != hint)
            if waiter.key == appliedKey || superseded {
                ready.append(waiter.cont)
            } else {
                rest.append(waiter)
            }
        }
        applyWaiters = rest
        for cont in ready { cont.resume() }
    }

    /// Запустить фоновый пересчёт, если ключ входа изменился.
    func reload(input: V5LogDerivedInput) {
        pendingKeyHint = input.key
        guard input.key != requestedKey else { return }
        requestedKey = input.key
        generation += 1
        let gen = generation
        deferredApply = nil
        let cacheCopy = rowCache
        buildTask?.cancel()
        // v6.28: фоновая сборка — приоритет `.utility`, чтобы не конкурировать
        // с главным потоком и жестами прокрутки 120 Гц.
        buildTask = Task.detached(priority: .utility) { [weak self] in
            // v6.29: замер фоновой сборки — точные миллисекунды в отчёте монитора.
            let span = V5LogHitchMonitor.beginSpan("derive")
            var cache = cacheCopy
            let out = V5LogDeriver.derive(input: input, rowCache: &cache)
            // v6.30: фоновая сборка не блокирует main thread — помечаем
            // спан как фоновый, чтобы монитор фризов не считал её причиной
            // фриза кадра (отдельное поле `bgDerive`).
            V5LogHitchMonitor.endSpan("derive", start: span, background: true)
            if Task.isCancelled { return }
            let finalCache = cache
            await MainActor.run { [weak self] in
                guard let self, self.generation == gen else { return }
                // v6.34: подгрузка ленты (`loadMore`) не ждёт остановки
                // прокрутки — её снимок применяется сразу.
                if V5LogLiveGate.shared.isScrolling && !input.bypassScrollGate {
                    // v6.33: идёт прокрутка — одна публикация будет после неё.
                    self.deferredApply = (gen, out, finalCache)
                    return
                }
                self.apply(out: out, cache: finalCache, gen: gen)
            }
        }
    }

    private func apply(out: V5LogDerivedSnapshot, cache: V5JournalFeed.RowCache, gen: Int) {
        guard generation == gen else { return }
        V5LogHitchMonitor.shared.mark("derive")
        rowCache = cache
        snapshot = out
        resumeWaiters(appliedKey: out.signature)
    }

    /// v6.33: применить снимок, отложенный на время прокрутки.
    func applyDeferredIfNeeded() {
        guard !V5LogLiveGate.shared.isScrolling, let d = deferredApply else { return }
        deferredApply = nil
        apply(out: d.out, cache: d.cache, gen: d.gen)
    }
}

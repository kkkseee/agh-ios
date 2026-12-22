import SwiftUI

// MARK: - v5.2.2 (build 45): единый журнал всех устройств
//
// Одна лента на всё: запросы Flint 4, журнал NextDNS и соединения клиентов
// с улицы. У каждой строки есть ключ устройства (`deviceID`) — по нему
// фильтрует пикер «Все устройства», и по нему же карточка устройства собирает
// личный журнал.
//
// Запросы AdGuard Home с `127.0.0.1` — это вход с улицы: `xray_sr` спрашивает
// DNS на `127.0.0.1:3053`, поэтому AGH видит их как `localhost`. Такие строки
// привязываются к клиенту с улицы — сначала к тому, у кого есть сокет, иначе
// к тому, кого видели последним. В пикере и в ленте `localhost` больше не
// показывается, а запросы и блокировки попадают в нужное уличное устройство.
//
// Соединения xray_sr (`street_clients`) и DNS-запросы AGH об одном домене —
// это один и тот же запрос с разницей в секунды, поэтому они склеиваются:
// остаётся строка AGH (у неё есть правило, ответ и задержка), а соединение
// без пары добавляется своей строкой.

@MainActor
enum V5JournalFeed {
    struct Result {
        var rows: [V5MergedRow] = []
        var devices: [V5JournalDevice] = []
        /// Кому достались запросы AGH с `localhost`.
        var streetOwner: StreetClient? = nil
        /// Строк и блокировок у каждого устройства — для пикера.
        var counts: [String: (events: Int, blocked: Int)] = [:]
    }

    /// v6.17: кэш готовых строк ленты по ключу записи — AGH (`id`), NextDNS
    /// (`liveKey`) и «С улицы» (`id` + имя/блокировка). Живой тик по 2 с
    /// больше не пересобирает и не форматирует сотни старых строк.
    struct RowCache {
        var flint: [String: V5MergedRow] = [:]
        var nextdns: [String: V5MergedRow] = [:]
        var street: [String: V5MergedRow] = [:]
    }

    /// Устройство для запросов с `127.0.0.1`, когда уличного клиента ещё нет.
    static let localDeviceID = "local|flint4"

    static let localDeviceName = "Flint 4 · локальные"

    static func isLoopback(_ ip: String?) -> Bool {
        guard let raw = ip?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return false
        }
        let value = raw.lowercased()
        return value == "127.0.0.1" || value == "::1"
            || value == "0:0:0:0:0:0:0:1" || value == "localhost"
    }

    /// Имя устройства в журнале NextDNS: имя профиля → IP → заглушка.
    static func nextdnsDeviceName(_ item: NextDNSLogItem) -> String {
        if let name = item.displayDevice?.trimmingCharacters(in: .whitespacesAndNewlines),
           !name.isEmpty {
            return name
        }
        if let ip = item.clientIp, !ip.isEmpty { return ip }
        return "Неопознанное устройство"
    }

    /// Клиент с улицы, к которому относятся запросы AGH с `127.0.0.1`:
    /// сначала онлайн, иначе тот, кого видели последним.
    static func activeStreetClient(_ clients: [StreetClient]) -> StreetClient? {
        if let online = clients.first(where: { $0.isOnline }) { return online }
        return clients
            .filter { ($0.last_seen_ts ?? 0) > 0 }
            .max { ($0.last_seen_ts ?? 0) < ($1.last_seen_ts ?? 0) }
    }

    /// Устройство с улицы, которое открывало домен в те же пять секунд.
    static func nearestStreetID(domain: String, at date: Date?,
                                conns: [String: [(ts: Double, id: String)]]) -> String? {
        guard let date, let list = conns[domain] else { return nil }
        let ts = date.timeIntervalSince1970
        var best: (delta: Double, id: String)? = nil
        for item in list {
            let delta = abs(item.ts - ts)
            guard delta <= 5 else { continue }
            if best == nil || delta < best!.delta { best = (delta, item.id) }
        }
        return best?.id
    }

    /// v6.19: соединения xray_sr по домену — та же карта, что строит `build`,
    /// для привязки запросов AGH с localhost к клиенту с улицы (нужна и
    /// счётчику «↑ N новых» для новых записей).
    static func streetConnsByDomain(_ items: [StreetDomain]) -> [String: [(ts: Double, id: String)]] {
        var connsByDomain: [String: [(ts: Double, id: String)]] = [:]
        for item in items {
            guard let ts = item.ts else { continue }
            let rawEmail = (item.email ?? "").trimmingCharacters(in: .whitespaces)
            guard !rawEmail.isEmpty else { continue }
            connsByDomain[item.domain.lowercased(), default: []]
                .append((Double(ts), rawEmail))
        }
        return connsByDomain
    }

    /// v6.19: устройство для одной записи AGH с localhost — ровно та же
    /// привязка, что в `build`: клиент с улицы, открывавший этот домен в те же
    /// 5 секунд, иначе активный клиент с улицы, иначе «Flint 4 · локальные».
    static func streetDevice(for item: QueryLogItem, client: AGHClient,
                             connsByDomain: [String: [(ts: Double, id: String)]])
        -> (id: String, name: String, ip: String?) {
        let streetByID = Dictionary(client.streetClients.map { ($0.id, $0) },
                                    uniquingKeysWith: { first, _ in first })
        let owner = activeStreetClient(client.streetClients)
        let nearID = nearestStreetID(domain: item.question.name.lowercased(),
                                     at: item.queryDate, conns: connsByDomain)
        let near = nearID.flatMap { streetByID[$0] }
        if let street = near ?? owner {
            let ip = (street.source_ip ?? "").trimmingCharacters(in: .whitespaces)
            return ("street|\(street.id)", street.name, ip.isEmpty ? nil : ip)
        }
        return (localDeviceID, localDeviceName, nil)
    }

    static func build(client: AGHClient,
                      tools: ToolsClient,
                      nextdns: NextDNSClient,
                      flint: [QueryLogItem]? = nil,
                      nextdnsLogs: [NextDNSLogItem]? = nil) -> Result {
        var scratch = RowCache()
        return build(client: client, tools: tools, nextdns: nextdns,
                     flint: flint, nextdnsLogs: nextdnsLogs, rowCache: &scratch)
    }

    /// v6.14: тот же сбор ленты, но с кэшем уже собранных строк по ключу
    /// записи. На живом тике (каждые 2 с) новые записи добавляются в начало —
    /// без кэша приходилось бы заново разбирать ISO-дату и форматировать время
    /// у всех тысяч старых строк, и каждый тик подвешивал прокрутку.
    /// v6.17: кэш общий для AGH, NextDNS и «С улицы».
    static func build(client: AGHClient,
                      tools: ToolsClient,
                      nextdns: NextDNSClient,
                      flint: [QueryLogItem]? = nil,
                      nextdnsLogs: [NextDNSLogItem]? = nil,
                      rowCache: inout RowCache) -> Result {
        var result = Result()
        let owner = activeStreetClient(client.streetClients)
        result.streetOwner = owner

        // v5.2.3: для выбранного дня лента берёт догруженный журнал этого дня,
        // а не последние 500 записей живой ленты.
        let flintItems = flint ?? client.queryLog
        // v6.17: при заморозке Live-вставки (пользователь пролистан вниз)
        // NextDNS тоже берётся из снимка, а не из живого nextdns.logs.
        let ndItems = nextdnsLogs ?? nextdns.logs

        var streetByID: [String: StreetClient] = [:]
        for item in client.streetClients { streetByID[item.id] = item }

        // v5.2.5: соединения xray_sr по домену — чтобы запрос DNS с localhost
        // уходил тому устройству с улицы, которое в этот момент открывало
        // этот же домен, а не «первому попавшемуся» клиенту.
        let connsByDomain = streetConnsByDomain(client.streetDomains)

        // --- 1. Flint 4 (AdGuard Home) -------------------------------------
        // Домены строк, привязанных к улице: по ним склеиваем соединения xray_sr.
        var streetDNSIndex: [String: [Int]] = [:]

        if rowCache.flint.count >= 20000 { rowCache.flint.removeAll(keepingCapacity: true) }
        for item in flintItems {
            let itemKey = item.id
            var row: V5MergedRow
            if let cached = rowCache.flint[itemKey] {
                row = cached
            } else {
                row = V5MergedRow.flint(item, client: client)
                rowCache.flint[itemKey] = row
            }
            if isLoopback(item.client) {
                // Кому принадлежит запрос: устройству, которое открывало этот
                // домен в те же 5 секунд, иначе — активному клиенту с улицы.
                let nearID = nearestStreetID(domain: row.domain.lowercased(),
                                             at: row.date, conns: connsByDomain)
                let near = nearID.flatMap { streetByID[$0] }
                if let street = near ?? owner {
                    row.device = street.name
                    row.deviceID = "street|\(street.id)"
                    row.source = "С улицы"
                    let ip = (street.source_ip ?? "").trimmingCharacters(in: .whitespaces)
                    row.ip = ip.isEmpty ? nil : ip
                } else {
                    row.device = localDeviceName
                    row.deviceID = localDeviceID
                }
                streetDNSIndex[row.domain.lowercased(), default: []].append(result.rows.count)
            } else {
                row.deviceID = "home|\(item.client)"
            }
            result.rows.append(row)
        }

        // --- 2. NextDNS -----------------------------------------------------
        // v6.17: строки NextDNS кэшируются по `liveKey`, как и строки AGH.
        if rowCache.nextdns.count >= 20000 { rowCache.nextdns.removeAll(keepingCapacity: true) }
        for item in ndItems {
            let itemKey = item.liveKey
            var row: V5MergedRow
            if let cached = rowCache.nextdns[itemKey] {
                row = cached
            } else {
                row = V5MergedRow.nextdns(item)
                row.deviceID = "nextdns|\(nextdnsDeviceName(item))"
                rowCache.nextdns[itemKey] = row
            }
            result.rows.append(row)
        }

        // --- 3. Соединения с улицы -----------------------------------------
        let blockedSet = StreetBlockCheck.blockedSet(client: client)
        var usedDNS = Set<Int>()

        for item in client.streetDomains {
            let rawEmail = (item.email ?? "").trimmingCharacters(in: .whitespaces)
            let clientID = rawEmail.isEmpty ? (owner?.id ?? "") : rawEmail
            let info = streetByID[clientID]
            let name = (item.name?.isEmpty == false ? item.name! : info?.name) ?? "С улицы"
            let domainKey = item.domain.lowercased()

            // Тот же домен в пределах пяти секунд — это тот же запрос.
            // Берём ближайшую по времени строку AGH, а не первую попавшуюся.
            if let ts = item.ts, let candidates = streetDNSIndex[domainKey] {
                var best: (index: Int, delta: Double)? = nil
                for index in candidates where !usedDNS.contains(index) {
                    guard let date = result.rows[index].date else { continue }
                    let delta = abs(date.timeIntervalSince1970 - Double(ts))
                    guard delta <= 5 else { continue }
                    if best == nil || delta < best!.delta { best = (index, delta) }
                }
                if let best {
                    // Это тот же запрос, только если DNS-строка привязана
                    // к этому же устройству — иначе показываем оба.
                    if result.rows[best.index].deviceID == "street|\(clientID)" {
                        usedDNS.insert(best.index)
                        continue
                    }
                }
            }

            let blocked = StreetBlockCheck.isBlocked(item.domain, set: blockedSet)
            let proto = (item.proto ?? "tcp").uppercased()
            // v6.17: строка «С улицы» кэшируется по ключу записи и её состояния
            // (имя, блокировка, выходной IP) — как строки AGH и NextDNS.
            let rowID = "street|\(item.ts ?? 0)|\(item.domain)|\(item.port ?? "")|\(clientID)"
            let cacheKey = "\(rowID)|\(name)|\(blocked ? 1 : 0)|\(info?.source_ip ?? "")|\(item.proto ?? "")|\(item.proto_label ?? "")|\(item.name ?? "")"
            if rowCache.street.count >= 20000 { rowCache.street.removeAll(keepingCapacity: true) }
            var row: V5MergedRow
            if let cached = rowCache.street[cacheKey] {
                row = cached
            } else {
                row = V5MergedRow(id: rowID,
                                  date: item.localDate,
                                  domain: item.domain,
                                  device: name,
                                  ip: (info?.source_ip ?? "").isEmpty ? nil : info?.source_ip,
                                  blocked: blocked,
                                  source: "С улицы",
                                  time: item.localTime,
                                  rule: blocked ? "Правило AdGuard Home" : nil,
                                  proto: item.proto_label ?? proto,
                                  stamp: item.localStamp)
                row.deviceID = "street|\(clientID)"
                row.connection = "\(proto) :\(item.port ?? "—")"
                row.prepareDerived()
                rowCache.street[cacheKey] = row
            }
            result.rows.append(row)
        }

        // --- 4. Порядок и счётчики -----------------------------------------
        result.rows.sort { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }

        for row in result.rows {
            var count = result.counts[row.deviceID] ?? (events: 0, blocked: 0)
            count.events += 1
            if row.blocked { count.blocked += 1 }
            result.counts[row.deviceID] = count
        }

        // --- 5. Устройства для пикера --------------------------------------
        for var device in V5JournalDevices.homeDevices(client: client, tools: tools)
        where !isLoopback(device.ip) {
            let count = result.counts[device.id] ?? (events: 0, blocked: 0)
            device.events = count.events
            device.blocked = count.blocked
            result.devices.append(device)
        }

        // Устройства, которые есть только в загруженном журнале (ушли из сети
        // раньше, чем роутер отдал список): без этого пикер терял бы их,
        // а «Все абсолютно устройства» — прямое требование Fibeo.
        var known = Set(result.devices.map { $0.id })
        let homeCounts = result.counts
        for (id, count) in homeCounts where id.hasPrefix("home|") && !known.contains(id) {
            let ip = String(id.dropFirst("home|".count))
            let name = client.deviceName(for: ip) ?? ip
            result.devices.append(V5JournalDevice(id: id,
                                                  name: name,
                                                  kind: .home,
                                                  ip: ip,
                                                  mac: nil,
                                                  online: false,
                                                  paused: false,
                                                  events: count.events,
                                                  blocked: count.blocked))
            known.insert(id)
        }

        // Запросы с localhost без уличного клиента — отдельная строка,
        // чтобы они не пропали и не выдавали себя за домашнее устройство.
        if let count = result.counts[localDeviceID] {
            result.devices.append(V5JournalDevice(id: localDeviceID,
                                                  name: localDeviceName,
                                                  kind: .home,
                                                  ip: nil,
                                                  mac: nil,
                                                  online: true,
                                                  paused: false,
                                                  events: count.events,
                                                  blocked: count.blocked))
        }

        var nextdnsOrder: [String] = []
        var nextdnsSeen = Set<String>()
        var nextdnsIP: [String: String] = [:]
        for item in ndItems {
            let name = nextdnsDeviceName(item)
            if nextdnsSeen.insert(name).inserted {
                nextdnsOrder.append(name)
            }
            if nextdnsIP[name] == nil, let ip = item.clientIp, !ip.isEmpty {
                nextdnsIP[name] = ip
            }
        }
        for name in nextdnsOrder {
            let id = "nextdns|\(name)"
            let count = result.counts[id] ?? (events: 0, blocked: 0)
            result.devices.append(V5JournalDevice(id: id,
                                                  name: name,
                                                  kind: .nextdns,
                                                  ip: nextdnsIP[name],
                                                  mac: nil,
                                                  online: true,
                                                  paused: false,
                                                  events: count.events,
                                                  blocked: count.blocked))
        }

        for item in client.streetClients {
            let id = "street|\(item.id)"
            let count = result.counts[id] ?? (events: 0, blocked: 0)
            result.devices.append(V5JournalDevice(id: id,
                                                  name: item.name,
                                                  kind: .street,
                                                  ip: (item.source_ip ?? "").isEmpty ? nil : item.source_ip,
                                                  mac: nil,
                                                  online: item.isOnline,
                                                  paused: item.paused == true || client.streetPausedIDs.contains(item.id),
                                                  street: item,
                                                  events: count.events,
                                                  blocked: count.blocked))
        }

        result.devices.sort { lhs, rhs in
            if lhs.kind != rhs.kind { return kindOrder(lhs.kind) < kindOrder(rhs.kind) }
            if lhs.online != rhs.online { return lhs.online && !rhs.online }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        return result
    }

    private static func kindOrder(_ kind: V5JournalDevice.Kind) -> Int {
        switch kind {
        case .home: return 0
        case .nextdns: return 1
        case .street: return 2
        }
    }
}

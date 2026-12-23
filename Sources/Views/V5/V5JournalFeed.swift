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

// MARK: - v6.20: снимок данных для фоновой сборки ленты

/// Всё, что нужно `V5JournalFeed.build` — плоские значения, снятые с клиентов
/// на главном акторе (копии массивов — COW, бесплатно). Дальше сборка ленты
/// (16 000+ записей) идёт в фоне в `Task.detached`, не трогая `@MainActor`.
struct V5JournalFeedSnapshot: @unchecked Sendable {
    var flintItems: [QueryLogItem] = []
    var nextdnsItems: [NextDNSLogItem] = []
    /// Живой `queryLog` — по нему `StreetBlockCheck` сверяет блокировки «С улицы»
    /// (как и раньше, независимо от выбранного дня/заморозки).
    var liveQueryLog: [QueryLogItem] = []
    var streetClients: [StreetClient] = []
    var streetDomains: [StreetDomain] = []
    var streetPausedIDs: Set<String> = []
    var onlineDevices: [OnlineDevice] = []
    var routerDevices: [RouterDevice] = []
    var routerDeviceNames: [String: String] = [:]
    var cachedDeviceNames: [String: String] = [:]
    /// Ручные клиенты AdGuard Home: `id` клиента (IP) → имя.
    var manualClientNames: [String: String] = [:]
    /// Авто-клиенты AdGuard Home: IP → имя (первый в списке, как `first(where:)`).
    var autoClientNames: [String: String] = [:]
    /// Имена списков фильтров AGH: id → имя (0 — «Пользовательские правила»).
    var filterNames: [Int: String] = [:]
}

extension V5JournalFeedSnapshot {
    /// Имя устройства по IP — тот же порядок, что у `AGHClient.deviceName(for:)`:
    /// роутер → ручные клиенты AGH → кэш прошлой сессии → авто-клиенты AGH.
    func deviceName(for ip: String) -> String? {
        if let name = routerDeviceNames[ip], !name.isEmpty, name != ip { return name }
        if let name = manualClientNames[ip], !name.isEmpty, name != ip { return name }
        if let name = cachedDeviceNames[ip], !name.isEmpty, name != ip { return name }
        if let name = autoClientNames[ip], !name.isEmpty, name != ip { return name }
        return nil
    }

    func displayName(for item: QueryLogItem) -> String {
        if let name = deviceName(for: item.client), !name.isEmpty, name != item.client {
            return name
        }
        if let n = item.client_info?.name, !n.isEmpty { return n }
        return item.client
    }

    func onlineName(for dev: OnlineDevice) -> String {
        if let d = dev.display?.trimmingCharacters(in: .whitespacesAndNewlines),
           !d.isEmpty, d != dev.ip {
            return d
        }
        if let name = deviceName(for: dev.ip), !name.isEmpty, name != dev.ip {
            return name
        }
        if !dev.host.isEmpty { return dev.host }
        return dev.ip
    }

    /// «Имя списка · правило», которое закрыло домен (как `v5RuleLabel(for:)`).
    func ruleLabel(for item: QueryLogItem) -> String? {
        guard item.isBlocked else { return nil }
        guard let rule = item.rules?.first else {
            return item.reason == "FilteredBlackList" ? "Чёрный список" : nil
        }
        var parts: [String] = []
        if let id = rule.filter_list_id, let name = filterNames[id] { parts.append(name) }
        if let text = rule.text, !text.isEmpty { parts.append(text) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Домашние устройства: клиенты AdGuard Home и устройства роутера,
    /// объединённые по IP (у роутера имя точнее) — та же сборка, что
    /// `V5JournalDevices.homeDevices(client:tools:)`, но без актора.
    func homeDevices() -> [V5JournalDevice] {
        var routerByIP: [String: RouterDevice] = [:]
        for device in routerDevices where !device.ip.isEmpty {
            routerByIP[device.ip] = device
        }

        var out: [V5JournalDevice] = []
        var usedIP = Set<String>()

        for device in onlineDevices {
            let router = routerByIP[device.ip]
            let name = router?.shownName ?? onlineName(for: device)
            out.append(V5JournalDevice(id: "home|\(device.ip)",
                                       name: name,
                                       kind: .home,
                                       ip: device.ip,
                                       mac: device.mac.isEmpty ? router?.mac : device.mac,
                                       online: router?.online ?? true,
                                       paused: router?.paused ?? false,
                                       agh: device,
                                       router: router))
            usedIP.insert(device.ip)
        }

        for device in routerDevices where !device.ip.isEmpty && !usedIP.contains(device.ip) {
            out.append(V5JournalDevice(id: "home|\(device.ip)",
                                       name: device.shownName,
                                       kind: .home,
                                       ip: device.ip,
                                       mac: device.mac,
                                       online: device.online,
                                       paused: device.paused,
                                       router: device))
            usedIP.insert(device.ip)
        }

        out.sort { lhs, rhs in
            if lhs.online != rhs.online { return lhs.online && !rhs.online }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
        return out
    }
}

@MainActor
enum V5JournalFeed {
    struct Result: @unchecked Sendable {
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
    struct RowCache: @unchecked Sendable {
        var flint: [String: V5MergedRow] = [:]
        var nextdns: [String: V5MergedRow] = [:]
        var street: [String: V5MergedRow] = [:]
    }

    /// Устройство для запросов с `127.0.0.1`, когда уличного клиента ещё нет.
    nonisolated static var localDeviceID: String { "local|flint4" }

    nonisolated static var localDeviceName: String { "Flint 4 · локальные" }

    nonisolated static func isLoopback(_ ip: String?) -> Bool {
        guard let raw = ip?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return false
        }
        let value = raw.lowercased()
        return value == "127.0.0.1" || value == "::1"
            || value == "0:0:0:0:0:0:0:1" || value == "localhost"
    }

    /// Имя устройства в журнале NextDNS: имя профиля → IP → заглушка.
    nonisolated static func nextdnsDeviceName(_ item: NextDNSLogItem) -> String {
        if let name = item.displayDevice?.trimmingCharacters(in: .whitespacesAndNewlines),
           !name.isEmpty {
            return name
        }
        if let ip = item.clientIp, !ip.isEmpty { return ip }
        return "Неопознанное устройство"
    }

    /// Клиент с улицы, к которому относятся запросы AGH с `127.0.0.1`:
    /// сначала онлайн, иначе тот, кого видели последним.
    nonisolated static func activeStreetClient(_ clients: [StreetClient]) -> StreetClient? {
        if let online = clients.first(where: { $0.isOnline }) { return online }
        return clients
            .filter { ($0.last_seen_ts ?? 0) > 0 }
            .max { ($0.last_seen_ts ?? 0) < ($1.last_seen_ts ?? 0) }
    }

    /// Устройство с улицы, которое открывало домен в те же пять секунд.
    nonisolated static func nearestStreetID(domain: String, at date: Date?,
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
    nonisolated static func streetConnsByDomain(_ items: [StreetDomain]) -> [String: [(ts: Double, id: String)]] {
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

    // MARK: v6.20: снимок и фоновая сборка

    /// Снять `Sendable`-снимок данных с клиентов — вызывается на главном акторе
    /// (копии массивов COW, поэтому это дёшево).
    static func makeSnapshot(client: AGHClient,
                             tools: ToolsClient,
                             nextdns: NextDNSClient,
                             flint: [QueryLogItem],
                             nextdnsLogs: [NextDNSLogItem]) -> V5JournalFeedSnapshot {
        var manual: [String: String] = [:]
        for item in client.clients?.clients ?? [] {
            let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            for id in item.ids where !id.isEmpty {
                if name != id, manual[id] == nil { manual[id] = name }
            }
        }
        var auto: [String: String] = [:]
        var autoSeen = Set<String>()
        for item in client.clients?.auto_clients ?? [] {
            guard autoSeen.insert(item.ip).inserted else { continue }
            let raw = item.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !raw.isEmpty, raw != item.ip { auto[item.ip] = raw }
        }
        var filters: [Int: String] = [0: "Пользовательские правила"]
        for filter in client.filtering?.filters ?? [] {
            filters[filter.id] = filter.name
        }
        return V5JournalFeedSnapshot(flintItems: flint,
                                     nextdnsItems: nextdnsLogs,
                                     liveQueryLog: client.queryLog,
                                     streetClients: client.streetClients,
                                     streetDomains: client.streetDomains,
                                     streetPausedIDs: client.streetPausedIDs,
                                     onlineDevices: client.onlineDevices,
                                     routerDevices: tools.devices,
                                     routerDeviceNames: client.routerDeviceNames,
                                     cachedDeviceNames: client.cachedDeviceNames,
                                     manualClientNames: manual,
                                     autoClientNames: auto,
                                     filterNames: filters)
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
    /// записи. v6.17: кэш общий для AGH, NextDNS и «С улицы».
    /// v6.20: тонкая обёртка над фоновой сборкой по снимку — для экранов,
    /// которые собирают ленту прямо на главном акторе (карточка устройства).
    static func build(client: AGHClient,
                      tools: ToolsClient,
                      nextdns: NextDNSClient,
                      flint: [QueryLogItem]? = nil,
                      nextdnsLogs: [NextDNSLogItem]? = nil,
                      rowCache: inout RowCache) -> Result {
        let snapshot = makeSnapshot(client: client, tools: tools, nextdns: nextdns,
                                    flint: flint ?? client.queryLog,
                                    nextdnsLogs: nextdnsLogs ?? nextdns.logs)
        return build(snapshot: snapshot, rowCache: &rowCache)
    }

    /// v6.20: чистая сборка ленты по снимку — без `@MainActor`, её можно
    /// звать в `Task.detached` (16 000+ записей не блокируют прокрутку).
    nonisolated static func build(snapshot: V5JournalFeedSnapshot,
                                  rowCache: inout RowCache) -> Result {
        var result = Result()
        let owner = activeStreetClient(snapshot.streetClients)
        result.streetOwner = owner

        // v5.2.3: для выбранного дня лента берёт догруженный журнал этого дня,
        // а не последние 500 записей живой ленты.
        let flintItems = snapshot.flintItems
        // v6.17: при заморозке Live-вставки (пользователь пролистан вниз)
        // NextDNS тоже берётся из снимка, а не из живого nextdns.logs.
        let ndItems = snapshot.nextdnsItems

        var streetByID: [String: StreetClient] = [:]
        for item in snapshot.streetClients { streetByID[item.id] = item }

        // v5.2.5: соединения xray_sr по домену — чтобы запрос DNS с localhost
        // уходил тому устройству с улицы, которое в этот момент открывало
        // этот же домен, а не «первому попавшемуся» клиенту.
        let connsByDomain = streetConnsByDomain(snapshot.streetDomains)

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
                row = V5MergedRow.flint(item,
                                        displayName: snapshot.displayName(for: item),
                                        rule: snapshot.ruleLabel(for: item))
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
        let blockedSet = StreetBlockCheck.blockedSet(from: snapshot.liveQueryLog)
        var usedDNS = Set<Int>()

        for item in snapshot.streetDomains {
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
        for var device in snapshot.homeDevices()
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
            let name = snapshot.deviceName(for: ip) ?? ip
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

        for item in snapshot.streetClients {
            let id = "street|\(item.id)"
            let count = result.counts[id] ?? (events: 0, blocked: 0)
            result.devices.append(V5JournalDevice(id: id,
                                                  name: item.name,
                                                  kind: .street,
                                                  ip: (item.source_ip ?? "").isEmpty ? nil : item.source_ip,
                                                  mac: nil,
                                                  online: item.isOnline,
                                                  paused: item.paused == true || snapshot.streetPausedIDs.contains(item.id),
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

    private nonisolated static func kindOrder(_ kind: V5JournalDevice.Kind) -> Int {
        switch kind {
        case .home: return 0
        case .nextdns: return 1
        case .street: return 2
        }
    }
}

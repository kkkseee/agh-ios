import SwiftUI

// MARK: - v5.0.1: выбор устройства в общей ленте журнала
//
// В 5.0.0 «Все устройства ▾» было пунктом `Menu`, чья подпись — мелкий текст
// в строке счётчика. На экране это читалось как подпись, а не кнопка, и
// открыть список устройств пальцем было почти невозможно. Здесь полноценный
// лист: крупная кнопка-пилюля в ленте, поиск, количество событий и источник
// у каждого устройства. Выбор хранится в `@AppStorage` на стороне ленты.

/// Значок устройства по имени — только для узнаваемости в списке.
func v5DeviceSymbol(_ name: String) -> String {
    let n = name.lowercased()
    if n.contains("iphone") || n.contains("ipad") || n.contains("айфон") || n.contains("телефон") {
        return "iphone"
    }
    if n.contains("mac") || n.contains("book") || n.contains("windows") || n.contains("ноут")
        || n.contains("pc") || n.contains("laptop") || n.contains("desktop") {
        return "laptopcomputer"
    }
    if n.contains("tv") || n.contains("телевизор") || n.contains("приставка") {
        return "appletv"
    }
    if n.contains("watch") || n.contains("часы") {
        return "applewatch"
    }
    return "desktopcomputer"
}

/// v5.2.2 (build 45): пикер «Все устройства» — абсолютно все устройства сети:
/// домашние (Flint 4 и роутер), клиенты NextDNS и входы с улицы. Один список,
/// поиск по имени и IP, число событий и блокировок у каждого. Выбор хранится
/// по ключу устройства (`deviceID`), поэтому фильтр не сбивается, когда имя
/// устройства меняется.
struct V5LogDevicePickerSheet: View {
    /// Ключ выбранного устройства; пустая строка — «Все устройства».
    @Binding var deviceRaw: String
    let devices: [V5JournalDevice]
    let totalEvents: Int

    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    private var filtered: [V5JournalDevice] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return devices }
        return devices.filter { device in
            if device.name.lowercased().contains(q) { return true }
            if let ip = device.ip, ip.contains(q) { return true }
            return device.subtitle.lowercased().contains(q)
        }
    }

    private var homeDevices: [V5JournalDevice] { filtered.filter { $0.kind == .home } }
    private var nextdnsDevices: [V5JournalDevice] { filtered.filter { $0.kind == .nextdns } }
    private var streetDevices: [V5JournalDevice] { filtered.filter { $0.kind == .street } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    allRow
                }

                if filtered.isEmpty {
                    Section {
                        Text(devices.isEmpty
                             ? "Журналы ещё не загрузились — устройств пока нет."
                             : "Среди устройств нет совпадений с «\(query)».")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }

                if !homeDevices.isEmpty {
                    section("Домашние устройства", devices: homeDevices)
                }
                if !nextdnsDevices.isEmpty {
                    section("NextDNS", devices: nextdnsDevices)
                }
                if !streetDevices.isEmpty {
                    section("С улицы (xray_sr)", devices: streetDevices)
                }

                Section {
                    Text("Здесь все устройства сразу: домашние (Flint 4 и роутер), клиенты NextDNS и входы с улицы. Запросы с localhost AdGuard Home уже привязаны к уличному устройству. Выбор сохраняется после перезапуска; «Все устройства» сбрасывает фильтр.")
                        .font(.caption2)
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $query, prompt: "Устройство или IP")
            .navigationTitle("Устройство")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var allRow: some View {
        Button {
            pick("")
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "square.stack.3d.up")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Все устройства")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("\(totalEvents) событий · Flint 4 + NextDNS + С улицы")
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if deviceRaw.isEmpty {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(accent)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func section(_ title: String, devices: [V5JournalDevice]) -> some View {
        Section {
            ForEach(devices) { device in
                Button {
                    pick(device.id)
                } label: {
                    row(device)
                }
                .buttonStyle(.plain)
            }
        } header: {
            HStack {
                Text(title)
                Spacer()
                Text("\(devices.count)")
                    .monospacedDigit()
            }
        }
    }

    private func row(_ device: V5JournalDevice) -> some View {
        HStack(spacing: 10) {
            Image(systemName: device.symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(device.kind.tint)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 3) {
                Text(device.name)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                HStack(spacing: 5) {
                    Text(device.kind.badge)
                        .font(.system(size: 8.5, weight: .bold))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .foregroundStyle(device.kind.tint)
                        .background(device.kind.tint.opacity(0.14), in: Capsule())
                    Text(device.countLabel)
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.secondary)
                    if device.blocked > 0 {
                        Text("· \(device.blocked) блок")
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(.red.opacity(0.85))
                    }
                }
                .lineLimit(1)
            }

            Spacer(minLength: 4)

            VStack(alignment: .trailing, spacing: 3) {
                Text(device.statusText)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(device.tint)
                    .lineLimit(1)
                if deviceRaw == device.id {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(accent)
                }
            }
        }
        .contentShape(Rectangle())
    }

    private func pick(_ id: String) {
        Haptics.select()
        deviceRaw = id
        dismiss()
    }
}

// MARK: - v5.2.1 (build 44): «Устройства» в журнале
//
// Отдельный источник ленты и один подробный экран на все виды устройств:
// клиенты AdGuard Home, устройства роутера и клиенты «с улицы». Данные — уже
// загруженные экранами приложения: `client.onlineDevices`, `tools.devices`,
// `client.streetClients`, `client.queryLog` и `client.streetDomains`.
// Новых серверных вызовов нет.

/// Одно устройство в журнале: домашнее (AGH и/или роутер) или клиент с улицы.
struct V5JournalDevice: Identifiable {
    enum Kind {
        case home
        case nextdns
        case street

        var title: String {
            switch self {
            case .home: return "Дом"
            case .nextdns: return "NextDNS"
            case .street: return "С улицы"
            }
        }

        /// Короткий бейдж в списке устройств.
        var badge: String {
            switch self {
            case .home: return "Flint 4"
            case .nextdns: return "NextDNS"
            case .street: return "С улицы"
            }
        }

        var icon: String {
            switch self {
            case .home: return "house.fill"
            case .nextdns: return "globe"
            case .street: return "antenna.radiowaves.left.and.right"
            }
        }

        var tint: Color {
            switch self {
            case .home: return .green
            case .nextdns: return .blue
            case .street: return .teal
            }
        }
    }

    let id: String
    let name: String
    let kind: Kind
    let ip: String?
    let mac: String?
    let online: Bool
    let paused: Bool
    var agh: OnlineDevice? = nil
    var router: RouterDevice? = nil
    var street: StreetClient? = nil
    /// Сколько событий устройства в единой ленте и сколько из них блокировано.
    var events: Int = 0
    var blocked: Int = 0

    var symbol: String {
        if let router { return router.wired ? "cable.connector" : v5DeviceSymbol(router.shownName) }
        if kind == .street { return "antenna.radiowaves.left.and.right" }
        if kind == .nextdns { return "globe" }
        return v5DeviceSymbol(name)
    }

    var tint: Color {
        if paused { return .orange }
        if kind == .nextdns { return kind.tint }
        return online ? kind.tint : .secondary
    }

    /// «12 событий» или «12 событий · 3 блок» — для пикера.
    var countLabel: String {
        events == 1 ? "1 событие" : "\(events) событий"
    }

    /// Вторая строка списка: адрес, протокол и порт или Wi-Fi — без лишнего шума.
    var subtitle: String {
        if let street {
            var parts = [street.protocolLabel]
            if let port = street.port, port > 0 { parts.append("порт \(port)") }
            parts.append("\(street.requests_count ?? 0) запр. · \(street.domains_count ?? 0) дом.")
            return parts.joined(separator: " · ")
        }
        if kind == .nextdns {
            var parts: [String] = []
            if let ip, !ip.isEmpty { parts.append(ip) }
            parts.append("журнал NextDNS")
            return parts.joined(separator: " · ")
        }
        var parts: [String] = []
        if let ip, !ip.isEmpty { parts.append(ip) }
        if let router {
            parts.append(router.wired ? "кабель" : (router.band.isEmpty ? "Wi-Fi" : "Wi-Fi \(router.band)"))
        }
        if let mac, !mac.isEmpty, mac != "—" { parts.append(mac) }
        return parts.joined(separator: " · ")
    }

    var statusText: String {
        if paused { return "пауза" }
        if let street {
            return street.isOnline ? "онлайн" : "не в сети"
        }
        if kind == .nextdns { return "NextDNS" }
        return online ? "онлайн" : "офлайн"
    }
}

/// Сборка списка устройств и статистики по ним.
@MainActor
enum V5JournalDevices {
    /// Домашние устройства: клиенты AdGuard Home и устройства роутера,
    /// объединённые по IP (у роутера имя точнее).
    static func homeDevices(client: AGHClient, tools: ToolsClient) -> [V5JournalDevice] {
        var routerByIP: [String: RouterDevice] = [:]
        for device in tools.devices where !device.ip.isEmpty {
            routerByIP[device.ip] = device
        }

        var out: [V5JournalDevice] = []
        var usedIP = Set<String>()

        for device in client.onlineDevices {
            let router = routerByIP[device.ip]
            let name = router?.shownName ?? client.onlineName(for: device)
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

        for device in tools.devices where !device.ip.isEmpty && !usedIP.contains(device.ip) {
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

    /// Устройство по IP и имени из строки журнала Flint 4 / «Все».
    static func home(ip: String, name: String?, client: AGHClient, tools: ToolsClient) -> V5JournalDevice {
        let router = tools.devices.first { $0.ip == ip }
        let agh = client.onlineDevices.first { $0.ip == ip }
        let shown = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let finalName: String = {
            if router != nil { return router?.shownName ?? ip }
            if !shown.isEmpty { return shown }
            if let agh { return client.onlineName(for: agh) }
            return client.deviceName(for: ip) ?? ip
        }()
        return V5JournalDevice(id: "home|\(ip)",
                               name: finalName,
                               kind: .home,
                               ip: ip,
                               mac: agh?.mac ?? router?.mac,
                               online: router?.online ?? (agh != nil),
                               paused: router?.paused ?? false,
                               agh: agh,
                               router: router)
    }

    /// Устройство по клиенту с улицы.
    static func street(_ info: StreetClient) -> V5JournalDevice {
        let ip = (info.source_ip ?? "").isEmpty ? nil : info.source_ip
        return V5JournalDevice(id: "street|\(info.id)",
                               name: info.name,
                               kind: .street,
                               ip: ip,
                               mac: nil,
                               online: info.isOnline,
                               paused: info.paused == true,
                               street: info)
    }

    /// Запросы этого домашнего устройства из загруженного журнала Flint 4.
    static func queries(for device: V5JournalDevice, client: AGHClient) -> [QueryLogItem] {
        guard device.kind == .home else { return [] }
        let ip = device.ip ?? ""
        let name = device.name
        return client.queryLog.filter { item in
            if !ip.isEmpty, item.client == ip { return true }
            if !name.isEmpty, client.displayName(for: item) == name { return true }
            return false
        }
    }

    /// Домены этого клиента с улицы (по email клиента).
    static func streetDomains(for device: V5JournalDevice, client: AGHClient) -> [StreetDomain] {
        guard let street = device.street else { return [] }
        return client.streetDomains.filter { item in
            guard let email = item.email, !email.isEmpty else { return false }
            return email == street.id
        }
    }

    static func domainTops(_ rows: [QueryLogItem], limit: Int = 5) -> [(String, Int)] {
        var counts: [String: Int] = [:]
        for item in rows { counts[item.question.name, default: 0] += 1 }
        return counts.sorted { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            return lhs.key < rhs.key
        }
        .prefix(limit)
        .map { ($0.key, $0.value) }
    }

    static func domainTops(_ rows: [StreetDomain], limit: Int = 5) -> [(String, Int)] {
        var counts: [String: Int] = [:]
        for item in rows { counts[item.domain, default: 0] += 1 }
        return counts.sorted { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            return lhs.key < rhs.key
        }
        .prefix(limit)
        .map { ($0.key, $0.value) }
    }
}

// MARK: - Подробный экран устройства

/// Единая карточка устройства в стиле Flint 4: состояние, адреса и протокол,
/// запросы и блокировки, топ-домены и личный журнал с поиском и фильтром.
///
/// v5.2.2 (build 45): личный журнал собирается из той же единой ленты
/// (`V5JournalFeed`) по ключу устройства, поэтому у клиента с улицы здесь
/// и его соединения xray_sr, и запросы AGH, привязанные с localhost, — без
/// дублей и в одном стиле с Flint 4. Карточка есть и у клиента NextDNS.
struct V5LogDeviceSheet: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var nextdns: NextDNSClient
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    let device: V5JournalDevice

    @AppStorage("v5_log_device_id") private var logDeviceRaw = ""
    @State private var search = ""
    @State private var onlyBlocked = false
    @State private var sheet: V5DeviceSheet?
    @State private var busy = false
    @State private var note: String?
    @State private var cache = V5JournalDeviceCache()

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    /// Свежая лента: пока лист открыт, журнал мог обновиться.
    private var feed: V5JournalFeed.Result {
        let key = feedKey
        if cache.key == key, let result = cache.result { return result }
        let built = V5JournalFeed.build(client: client, tools: tools, nextdns: nextdns)
        cache.key = key
        cache.result = built
        return built
    }

    private var feedKey: String {
        let flint = client.queryLog.first?.id ?? ""
        let nd = nextdns.logs.first?.liveKey ?? ""
        let street = client.streetDomains.first.map { "\($0.ts ?? 0)|\($0.domain)" } ?? ""
        return "\(client.queryLog.count)|\(flint)|\(nextdns.logs.count)|\(nd)|\(client.streetDomains.count)|\(street)|\(client.streetClients.count)|\(tools.devices.count)"
    }

    /// Живая версия: в ленте уже новые имена, адреса и статусы.
    private var live: V5JournalDevice {
        feed.devices.first { $0.id == device.id } ?? device
    }

    private var deviceRows: [V5MergedRow] {
        feed.rows.filter { $0.deviceID == device.id }
    }

    private var filteredRows: [V5MergedRow] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return deviceRows.filter { row in
            if onlyBlocked && !row.blocked { return false }
            guard !q.isEmpty else { return true }
            return row.domain.lowercased().contains(q)
        }
    }

    private var totalRequests: Int { deviceRows.count }
    private var blockedRequests: Int { deviceRows.filter { $0.blocked }.count }
    private var domainCount: Int { Set(deviceRows.map { $0.domain }).count }

    private var blockedPercent: Int {
        guard totalRequests > 0 else { return 0 }
        return Int((Double(blockedRequests) / Double(totalRequests) * 100).rounded())
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    headCard
                    detailsCard
                    countsCard
                    if !tops.isEmpty { topsCard }
                    actionsCard
                    journalCard
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, 24)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Устройство")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Haptics.tap()
                        Task { await reload() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("Обновить устройство")
                }
            }
            .refreshable { await reload() }
            .task {
                if client.queryLog.isEmpty { await client.refreshQueryLogOnly() }
                if live.kind == .nextdns, nextdns.logs.isEmpty { await nextdns.refreshLogsLive() }
                if live.kind == .street, client.streetDomains.isEmpty { await client.loadStreetClients() }
            }
            .sheet(item: $sheet) { item in
                switch item {
                case .request(let row):
                    V5LogDetailSheet(row: row)
                        .environmentObject(client)
                        .environmentObject(tools)
                        .environmentObject(theme)
                case .rules:
                    V5FiltersView()
                        .environmentObject(client)
                        .environmentObject(theme)
                }
            }
        }
    }

    // MARK: - Шапка

    private var headCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(live.tint.opacity(0.14)).frame(width: 36, height: 36)
                    Image(systemName: live.symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(live.tint)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(live.name)
                        .font(.system(size: 14, weight: .bold))
                        .lineLimit(2)
                    Text(headLine)
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(live.statusText)
                    .font(.system(size: 9.5, weight: .bold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .foregroundStyle(live.tint)
                    .background(live.tint.opacity(0.14), in: Capsule())
            }
            if let note {
                Text(note)
                    .font(.system(size: 9.5))
                    .foregroundStyle(accent)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: live.tint, padding: 0)
    }

    private var sourceLine: String {
        switch live.kind {
        case .street: return "С улицы (xray_sr)"
        case .nextdns: return "NextDNS"
        case .home: return "Flint 4"
        }
    }

    private var headLine: String {
        var parts = [sourceLine]
        if let ip = live.ip, !ip.isEmpty { parts.append(ip) }
        if let street = live.street { parts.append(street.lastSeenLabel) }
        return parts.joined(separator: " · ")
    }

    // MARK: - Детали

    private var detailsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "Детали устройства", icon: "doc.text.magnifyingglass", tint: accent)
            InfoRow(name: "Состояние", value: live.statusText, tint: live.tint)
            if let ip = live.ip, !ip.isEmpty {
                InfoRow(name: "IP", value: ip, mono: true)
            }
            if let mac = live.mac, !mac.isEmpty, mac != "—" {
                InfoRow(name: "MAC", value: mac, mono: true)
            }
            if let street = live.street {
                InfoRow(name: "Источник", value: "С улицы (xray_sr)")
                InfoRow(name: "Протокол", value: "\(street.protocolLabel) · порт \(street.port ?? 0)", mono: true)
                if let inbound = street.inbound, !inbound.isEmpty {
                    InfoRow(name: "Вход", value: inbound, mono: true)
                }
                InfoRow(name: "Последний раз", value: street.lastSeenLabel)
                if live.ip != nil {
                    InfoRow(name: "В AdGuard Home", value: "запросы с localhost привязаны сюда",
                            tint: .green)
                }
            } else if live.kind == .nextdns {
                InfoRow(name: "Источник", value: "NextDNS · журнал профиля")
            } else if let router = live.router {
                InfoRow(name: "Подключение", value: router.wired ? "кабель" : (router.band.isEmpty ? "Wi-Fi" : "Wi-Fi \(router.band)"))
                if let signal = router.signalDbm {
                    InfoRow(name: "Сигнал", value: String(format: "%.0f dBm", signal),
                            tint: signal > -67 ? .green : .orange, mono: true)
                }
                if let qos = router.qos?.down, qos > 0 {
                    InfoRow(name: "Лимит", value: "\(qos) Мбит/с", mono: true)
                }
                if let route = router.route?.target, !route.isEmpty {
                    InfoRow(name: "Маршрут", value: route, mono: true)
                }
            } else {
                InfoRow(name: "Источник", value: "AdGuard Home")
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    // MARK: - Счётчики

    private var countsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "Запросы", icon: "chart.bar.xaxis", tint: .blue)
            HStack(spacing: 6) {
                StatTile(title: "Всего", value: "\(totalRequests)",
                         caption: "в загруженном журнале",
                         tint: .blue, icon: "arrow.up.arrow.down")
                StatTile(title: "Заблокировано", value: "\(blockedRequests)",
                         caption: "\(blockedPercent)% от всех",
                         tint: blockedRequests > 0 ? .red : .secondary, icon: "hand.raised.fill")
                StatTile(title: "Доменов", value: "\(domainCount)",
                         caption: "уникальных",
                         tint: .green, icon: "globe")
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: .blue, padding: 0)
    }

    private var tops: [(String, Int)] {
        var counts: [String: Int] = [:]
        for row in deviceRows { counts[row.domain, default: 0] += 1 }
        return counts.sorted { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            return lhs.key < rhs.key
        }
        .prefix(5)
        .map { ($0.key, $0.value) }
    }

    private var topsCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            ToolSectionHeader(title: "Топ-домены", icon: "flame", tint: .orange)
            ForEach(Array(tops.enumerated()), id: \.offset) { _, item in
                HStack(spacing: 8) {
                    DomainIconView(domain: item.0, size: 18)
                    Text(item.0)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Text("\(item.1)")
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 1)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: .orange, padding: 0)
    }

    // MARK: - Действия

    private var actionsCard: some View {
        VStack(spacing: 0) {
            if live.router != nil {
                V5RequestActionRow(icon: live.paused ? "play.fill" : "pause.fill", tint: .orange,
                                   title: live.paused ? "Снять паузу" : "Пауза на 30 минут",
                                   subtitle: live.paused ? "Устройство снова в сети" : "Интернет вернётся сам",
                                   trailing: busy ? "…" : nil) {
                    guard !busy else { return }
                    busy = true
                    Haptics.warning()
                    Task {
                        guard let router = live.router else {
                            busy = false
                            return
                        }
                        let wasPaused = live.paused
                        let ok = await tools.pause(router, minutes: 30)
                        note = ok ? (wasPaused ? "Пауза снята" : "Интернет вернётся через 30 минут")
                                  : "Роутер не подтвердил паузу"
                        busy = false
                    }
                }
                .disabled(busy)
                Divider().opacity(0.28).padding(.leading, 40)
            }
            V5RequestActionRow(icon: "list.bullet.rectangle", tint: accent,
                               title: "Показать в журнале",
                               subtitle: "Все запросы только этого устройства",
                               trailing: nil) {
                Haptics.select()
                logDeviceRaw = live.id
                dismiss()
            }
            Divider().opacity(0.28).padding(.leading, 40)
            V5RequestActionRow(icon: "slider.horizontal.3", tint: .green,
                               title: "Правила и блоклисты",
                               subtitle: "Белый и чёрный список дома",
                               trailing: nil) {
                Haptics.tap()
                sheet = .rules
            }
            if let ip = live.ip, !ip.isEmpty {
                Divider().opacity(0.28).padding(.leading, 40)
                V5RequestActionRow(icon: "doc.on.doc", tint: .blue,
                                   title: "Скопировать IP",
                                   subtitle: ip,
                                   trailing: nil) {
                    UIPasteboard.general.string = ip
                    Haptics.success()
                    note = "IP скопирован"
                }
            }
        }
        .glassCard(corner: 18, tint: accent, padding: 4)
    }

    // MARK: - Личный журнал

    private var journalCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                ToolSectionHeader(title: "Журнал устройства",
                                  icon: "list.bullet.rectangle", tint: accent)
                Spacer(minLength: 4)
                Text("\(filteredRows.count)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            V5SearchField(placeholder: "Поиск по домену", text: $search, tint: accent)

            HStack(spacing: 6) {
                V5Chip(title: "Все", icon: "square.stack.3d.up", tint: accent, active: !onlyBlocked) {
                    onlyBlocked = false
                }
                V5Chip(title: "Заблокированные", icon: "hand.raised.fill", tint: .red, active: onlyBlocked) {
                    onlyBlocked = true
                }
            }

            if filteredRows.isEmpty {
                Text(deviceRows.isEmpty
                     ? "В загруженном журнале запросов этого устройства нет."
                     : "По запросу «\(search)» ничего нет.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 3)
            } else {
                ForEach(filteredRows.prefix(150)) { row in
                    Button {
                        Haptics.tap()
                        sheet = .request(row)
                    } label: {
                        queryRow(row)
                    }
                    .buttonStyle(.plain)
                }
                if filteredRows.count > 150 {
                    Text("Показаны первые 150 из \(filteredRows.count).")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    /// Строка личного журнала — та же, что в единой ленте.
    private func queryRow(_ row: V5MergedRow) -> some View {
        HStack(spacing: 9) {
            DomainIconView(domain: row.domain, size: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.domain)
                    .font(.system(size: 12.5, weight: row.blocked ? .semibold : .regular))
                    .foregroundStyle(row.blocked ? Color.red : Color.primary)
                    .lineLimit(1)
                Text(row.stamp ?? row.time)
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if row.blocked {
                Text("БЛОК")
                    .font(.system(size: 8.5, weight: .bold))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .foregroundStyle(.red)
                    .background(Color.red.opacity(0.15), in: Capsule())
            }
            Text(row.qtype ?? (row.connection ?? "A"))
                .font(.system(size: 9, weight: .semibold))
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(Color.secondary.opacity(0.16), in: Capsule())
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    private func reload() async {
        await client.refreshOnlineDevices()
        await client.loadStreetClients()
        if tools.devices.isEmpty { await tools.loadDevices() }
        await client.refreshQueryLogOnly()
        if live.kind == .nextdns { await nextdns.refreshLogsLive() }
    }
}

/// Кэш собранной ленты внутри карточки устройства: без него лента строится
/// несколько раз за кадр.
final class V5JournalDeviceCache {
    var key = ""
    var result: V5JournalFeed.Result?
}

/// Что открывается из карточки устройства: один лист на всё окно, чтобы
/// iOS 27 не путал несколько `.sheet(item:)` сразу.
enum V5DeviceSheet: Identifiable {
    case request(V5MergedRow)
    case rules

    var id: String {
        switch self {
        case .request(let row): return "request|\(row.id)"
        case .rules: return "rules"
        }
    }
}

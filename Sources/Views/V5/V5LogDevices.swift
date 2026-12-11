import SwiftUI

// MARK: - v5.0.1: выбор устройства в общей ленте журнала
//
// В 5.0.0 «Все устройства ▾» было пунктом `Menu`, чья подпись — мелкий текст
// в строке счётчика. На экране это читалось как подпись, а не кнопка, и
// открыть список устройств пальцем было почти невозможно. Здесь полноценный
// лист: крупная кнопка-пилюля в ленте, поиск, количество событий и источник
// у каждого устройства. Выбор хранится в `@AppStorage` на стороне ленты.

/// Сводка по одному устройству из загруженных записей обоих источников.
struct V5DeviceStat: Identifiable, Hashable {
    let name: String
    var total: Int = 0
    var blocked: Int = 0
    var flint: Int = 0
    var nextdns: Int = 0
    /// IP, которые встречались у устройства: по ним строка второго источника
    /// (там иногда только IP) тоже попадает в фильтр.
    var ips: Set<String> = []

    var id: String { name }

    var sources: [String] {
        var out: [String] = []
        if flint > 0 { out.append("Flint 4") }
        if nextdns > 0 { out.append("NextDNS") }
        return out
    }
}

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

struct V5LogDevicePickerSheet: View {
    /// Имя выбранного устройства; пустая строка — «Все устройства».
    @Binding var deviceRaw: String
    let stats: [V5DeviceStat]
    let totalEvents: Int

    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    private var selected: String? {
        deviceRaw.isEmpty ? nil : deviceRaw
    }

    private var filtered: [V5DeviceStat] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return stats }
        return stats.filter { stat in
            if stat.name.lowercased().contains(q) { return true }
            return stat.ips.contains(where: { ip in ip.contains(q) })
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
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
                                Text("\(totalEvents) событий · Flint 4 + NextDNS")
                                    .font(.system(size: 10).monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            if selected == nil {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(accent)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Section {
                    if filtered.isEmpty {
                        Text(stats.isEmpty
                             ? "Журналы ещё не загрузились — устройств пока нет."
                             : "Среди устройств нет совпадений с «\(query)».")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    ForEach(filtered) { stat in
                        Button {
                            pick(stat.name)
                        } label: {
                            row(stat)
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    HStack {
                        Text("Устройства")
                        Spacer()
                        Text("\(stats.count)")
                            .monospacedDigit()
                    }
                } footer: {
                    Text("Устройства собраны из загруженных записей Flint 4 и NextDNS. Выбор сохраняется и остаётся после перезапуска; «Все устройства» сбрасывает фильтр.")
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

    private func row(_ stat: V5DeviceStat) -> some View {
        HStack(spacing: 10) {
            Image(systemName: v5DeviceSymbol(stat.name))
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 3) {
                Text(stat.name)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                HStack(spacing: 5) {
                    ForEach(stat.sources, id: \.self) { source in
                        Text(source)
                            .font(.system(size: 8.5, weight: .bold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .foregroundStyle(source == "NextDNS" ? Color.blue : accent)
                            .background((source == "NextDNS" ? Color.blue : accent).opacity(0.14),
                                        in: Capsule())
                    }
                    Text("\(stat.total) событий")
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.secondary)
                    if stat.blocked > 0 {
                        Text("· \(stat.blocked) блок")
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(.red.opacity(0.85))
                    }
                }
                .lineLimit(1)
            }

            Spacer(minLength: 4)

            if selected == stat.name {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(accent)
            }
        }
        .contentShape(Rectangle())
    }

    private func pick(_ name: String) {
        Haptics.select()
        deviceRaw = name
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
        case street

        var title: String {
            switch self {
            case .home: return "Дом"
            case .street: return "С улицы"
            }
        }

        var icon: String {
            switch self {
            case .home: return "house.fill"
            case .street: return "antenna.radiowaves.left.and.right"
            }
        }

        var tint: Color {
            switch self {
            case .home: return .green
            case .street: return .blue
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

    var symbol: String {
        if let router { return router.wired ? "cable.connector" : v5DeviceSymbol(router.shownName) }
        return v5DeviceSymbol(name)
    }

    var tint: Color {
        if paused { return .orange }
        return online ? kind.tint : .secondary
    }

    /// Вторая строка списка: адрес, протокол и порт или Wi-Fi — без лишнего шума.
    var subtitle: String {
        if let street {
            var parts = [street.protocolLabel]
            if let port = street.port, port > 0 { parts.append("порт \(port)") }
            parts.append("\(street.requests_count ?? 0) запр. · \(street.domains_count ?? 0) дом.")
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
        return online ? "онлайн" : "офлайн"
    }
}

/// Сборка списка устройств и статистики по ним.
@MainActor
enum V5JournalDevices {
    /// Все устройства: домашние (AGH + роутер, объединённые по IP) и с улицы.
    static func all(client: AGHClient, tools: ToolsClient) -> [V5JournalDevice] {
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

        for item in client.streetClients {
            let ip = (item.source_ip ?? "").isEmpty ? nil : item.source_ip
            out.append(V5JournalDevice(id: "street|\(item.id)",
                                       name: item.name,
                                       kind: .street,
                                       ip: ip,
                                       mac: nil,
                                       online: item.isOnline,
                                       paused: false,
                                       street: item))
        }

        out.sort { lhs, rhs in
            if lhs.online != rhs.online { return lhs.online && !rhs.online }
            if lhs.kind != rhs.kind { return lhs.kind == .home }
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
                               paused: false,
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

// MARK: - Лента «Устройства»

struct DevicesJournalV5View: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings

    @State private var search = ""
    @State private var onlyOnline = false
    @State private var kindFilter: V5JournalDevice.Kind? = nil
    @State private var selected: V5JournalDevice?

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    private var all: [V5JournalDevice] {
        V5JournalDevices.all(client: client, tools: tools)
    }

    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    private var shown: [V5JournalDevice] {
        all.filter { device in
            if onlyOnline && !device.online { return false }
            if let kindFilter, device.kind != kindFilter { return false }
            guard !query.isEmpty else { return true }
            return device.name.lowercased().contains(query)
                || (device.ip ?? "").contains(query)
                || (device.mac ?? "").lowercased().contains(query)
                || device.subtitle.lowercased().contains(query)
        }
    }

    private var homeDevices: [V5JournalDevice] { shown.filter { $0.kind == .home } }
    private var streetDevices: [V5JournalDevice] { shown.filter { $0.kind == .street } }
    private var onlineCount: Int { all.filter { $0.online }.count }

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                HStack(spacing: 5) {
                    StatTile(title: "Устройств", value: "\(all.count)",
                             caption: "дом + улица", tint: accent, icon: "square.grid.2x2")
                    StatTile(title: "Онлайн", value: "\(onlineCount)",
                             caption: "прямо сейчас", tint: .green, icon: "dot.radiowaves.left.and.right")
                    StatTile(title: "С улицы", value: "\(all.filter { $0.kind == .street }.count)",
                             caption: "вход xray_sr", tint: .blue, icon: "antenna.radiowaves.left.and.right")
                }

                V5SearchField(placeholder: "Имя, IP или MAC", text: $search, tint: accent)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        V5Chip(title: "Все", icon: "square.grid.2x2", tint: accent,
                               active: !onlyOnline && kindFilter == nil,
                               count: all.count) {
                            onlyOnline = false
                            kindFilter = nil
                        }
                        V5Chip(title: "Онлайн", icon: "dot.radiowaves.left.and.right", tint: .green,
                               active: onlyOnline, count: onlineCount) {
                            onlyOnline.toggle()
                        }
                        V5Chip(title: "Дома", icon: "house.fill", tint: .green,
                               active: kindFilter == .home,
                               count: all.filter { $0.kind == .home }.count) {
                            kindFilter = kindFilter == .home ? nil : .home
                        }
                        V5Chip(title: "С улицы", icon: "antenna.radiowaves.left.and.right", tint: .blue,
                               active: kindFilter == .street,
                               count: all.filter { $0.kind == .street }.count) {
                            kindFilter = kindFilter == .street ? nil : .street
                        }
                    }
                    .padding(.vertical, 1)
                }

                if all.isEmpty {
                    Text("Список устройств пуст: AdGuard Home и роутер ещё не ответили. Потяните вниз, чтобы обновить.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                } else if shown.isEmpty {
                    Text("По запросу «\(search)» никого нет.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                } else {
                    if !homeDevices.isEmpty {
                        group("Домашние устройства") {
                            ForEach(homeDevices) { device in
                                Button {
                                    Haptics.tap()
                                    selected = device
                                } label: {
                                    deviceRow(device)
                                }
                                .buttonStyle(.plain)
                                if device.id != homeDevices.last?.id { divider }
                            }
                        }
                    }
                    if !streetDevices.isEmpty {
                        group("С улицы (xray_sr)") {
                            ForEach(streetDevices) { device in
                                Button {
                                    Haptics.tap()
                                    selected = device
                                } label: {
                                    deviceRow(device)
                                }
                                .buttonStyle(.plain)
                                if device.id != streetDevices.last?.id { divider }
                            }
                        }
                    }
                }

                Text("Тап по устройству открывает его карточку: состояние, IP и MAC, протокол и порт, запросы и блокировки, топ-домены и личный журнал с поиском. Клиенты с улицы приходят из журнала xray_sr — у них вместо MAC протокол и порт входа.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                    .padding(.top, 2)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 24)
            .padding(.top, 2)
        }
        .refreshable { await reload() }
        .task { await reload() }
        .sheet(item: $selected) { device in
            V5LogDeviceSheet(device: device)
                .environmentObject(client)
                .environmentObject(tools)
                .environmentObject(theme)
        }
    }

    private func reload() async {
        await client.refreshOnlineDevices()
        await client.loadStreetClients()
        if tools.devices.isEmpty { await tools.loadDevices() }
        if client.queryLog.isEmpty { await client.refreshQueryLogOnly() }
        if client.routerDeviceNames.isEmpty { await client.loadRouterDeviceNames() }
    }

    private func group<Content: View>(_ title: String,
                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            V5GroupHeader(title: title, tint: accent)
            VStack(spacing: 0) { content() }
                .glassCard(corner: 18, padding: 4)
        }
    }

    private var divider: some View {
        Divider().opacity(0.28).padding(.leading, 40)
    }

    private func deviceRow(_ device: V5JournalDevice) -> some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(device.tint.opacity(0.14))
                Image(systemName: device.symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(device.tint)
            }
            .frame(width: 29, height: 29)

            VStack(alignment: .leading, spacing: 1) {
                Text(device.name)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(device.subtitle.isEmpty ? device.kind.title : device.subtitle)
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Text(device.statusText)
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .foregroundStyle(device.tint)
                .lineLimit(1)

            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }
}

// MARK: - Подробный экран устройства

/// Единая карточка устройства в стиле Flint 4: состояние, адреса и протокол,
/// запросы и блокировки, топ-домены и личный журнал с поиском и фильтром.
struct V5LogDeviceSheet: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    let device: V5JournalDevice

    @AppStorage("v5_log_source") private var logSourceRaw = V5LogSource.flint.rawValue
    @State private var search = ""
    @State private var onlyBlocked = false
    @State private var sheet: V5DeviceSheet?
    @State private var busy = false
    @State private var note: String?

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    /// Живая версия: пока лист открыт, список устройств мог обновиться.
    private var live: V5JournalDevice {
        if device.kind == .street, let street = device.street {
            if let fresh = client.streetClients.first(where: { $0.id == street.id }) {
                return V5JournalDevices.street(fresh)
            }
            return device
        }
        if let ip = device.ip, let fresh = tools.devices.first(where: { $0.ip == ip }) {
            return V5JournalDevice(id: device.id, name: fresh.shownName, kind: device.kind,
                                   ip: device.ip, mac: device.mac,
                                   online: fresh.online, paused: fresh.paused,
                                   agh: device.agh, router: fresh)
        }
        return device
    }

    private var queries: [QueryLogItem] { V5JournalDevices.queries(for: live, client: client) }
    private var streetDomains: [StreetDomain] { V5JournalDevices.streetDomains(for: live, client: client) }
    private var blockedSet: Set<String> { StreetBlockCheck.blockedSet(client: client) }

    private var filteredQueries: [QueryLogItem] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return queries.filter { item in
            if onlyBlocked && !item.isBlocked { return false }
            guard !q.isEmpty else { return true }
            return item.question.name.lowercased().contains(q)
        }
    }

    private var filteredStreet: [StreetDomain] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return streetDomains.filter { item in
            if onlyBlocked && !StreetBlockCheck.isBlocked(item.domain, set: blockedSet) { return false }
            guard !q.isEmpty else { return true }
            return item.domain.lowercased().contains(q)
        }
    }

    private var totalRequests: Int {
        if let street = live.street { return street.requests_count ?? 0 }
        return queries.count
    }

    /// У клиента с улицы своего счётчика блокировок нет: считаем домены,
    /// которые AdGuard Home сейчас держит в блоке — та же сверка, что
    /// в фильтре «Блок» ленты.
    private var blockedRequests: Int {
        if live.street != nil {
            return streetDomains.filter { StreetBlockCheck.isBlocked($0.domain, set: blockedSet) }.count
        }
        return queries.filter { $0.isBlocked }.count
    }

    private var blockedPercent: Int {
        if live.street != nil {
            guard !streetDomains.isEmpty else { return 0 }
            return Int((Double(blockedRequests) / Double(streetDomains.count) * 100).rounded())
        }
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
                if live.kind == .home && client.queryLog.isEmpty { await client.refreshQueryLogOnly() }
                if live.kind == .street && client.streetDomains.isEmpty { await client.loadStreetClients() }
            }
            .sheet(item: $sheet) { item in
                switch item {
                case .request(let row):
                    V5LogDetailSheet(row: row)
                        .environmentObject(client)
                        .environmentObject(tools)
                        .environmentObject(theme)
                case .streetRequest(let row):
                    StreetRequestSheet(row: row)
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

    private var headLine: String {
        var parts = [live.kind == .street ? "С улицы (xray_sr)" : "Flint 4"]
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
                         caption: live.street == nil ? "в загруженном журнале" : "по xray_sr",
                         tint: .blue, icon: "arrow.up.arrow.down")
                StatTile(title: "Заблокировано", value: "\(blockedRequests)",
                         caption: live.street == nil
                             ? "\(blockedPercent)% от всех"
                             : "\(blockedPercent)% из \(streetDomains.count) дом.",
                         tint: blockedRequests > 0 ? .red : .secondary, icon: "hand.raised.fill")
                StatTile(title: "Доменов", value: "\(domainCount)",
                         caption: live.street == nil ? "уникальных" : "за всё время",
                         tint: .green, icon: "globe")
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: .blue, padding: 0)
    }

    private var domainCount: Int {
        if let street = live.street { return street.domains_count ?? 0 }
        return Set(queries.map { $0.question.name }).count
    }

    private var tops: [(String, Int)] {
        if live.street != nil { return V5JournalDevices.domainTops(streetDomains) }
        return V5JournalDevices.domainTops(queries)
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
            if live.kind == .home, let ip = live.ip, !ip.isEmpty {
                V5RequestActionRow(icon: "list.bullet.rectangle", tint: accent,
                                   title: "Показать в журнале Flint 4",
                                   subtitle: "Только запросы этого устройства",
                                   trailing: nil) {
                    Haptics.select()
                    client.openLiveLog(forIP: ip, name: live.name)
                    logSourceRaw = V5LogSource.flint.rawValue
                    dismiss()
                }
                Divider().opacity(0.28).padding(.leading, 40)
            }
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
                ToolSectionHeader(title: live.street == nil ? "Журнал устройства" : "Домены устройства",
                                  icon: "list.bullet.rectangle", tint: accent)
                Spacer(minLength: 4)
                Text("\(live.street == nil ? filteredQueries.count : filteredStreet.count)")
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

            if live.street == nil {
                if filteredQueries.isEmpty {
                    Text(queries.isEmpty
                         ? "В загруженном журнале Flint 4 запросов этого устройства нет."
                         : "По запросу «\(search)» ничего нет.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 3)
                } else {
                    ForEach(filteredQueries.prefix(150)) { item in
                        Button {
                            Haptics.tap()
                            sheet = .request(V5MergedRow.flint(item, client: client))
                        } label: {
                            queryRow(item)
                        }
                        .buttonStyle(.plain)
                    }
                    if filteredQueries.count > 150 {
                        Text("Показаны первые 150 из \(filteredQueries.count).")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                    }
                }
            } else {
                if filteredStreet.isEmpty {
                    Text(streetDomains.isEmpty
                         ? "Роутер ещё не отдал домены этого клиента."
                         : "По запросу «\(search)» ничего нет.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 3)
                } else {
                    ForEach(filteredStreet.prefix(150)) { item in
                        Button {
                            Haptics.tap()
                            sheet = .streetRequest(StreetRow(item: item,
                                                             blocked: StreetBlockCheck.isBlocked(item.domain, set: blockedSet)))
                        } label: {
                            streetRow(item)
                        }
                        .buttonStyle(.plain)
                    }
                    if filteredStreet.count > 150 {
                        Text("Показаны первые 150 из \(filteredStreet.count).")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private func queryRow(_ item: QueryLogItem) -> some View {
        HStack(spacing: 9) {
            DomainIconView(domain: item.question.name, size: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.question.name)
                    .font(.system(size: 12.5, weight: item.isBlocked ? .semibold : .regular))
                    .foregroundStyle(item.isBlocked ? Color.red : Color.primary)
                    .lineLimit(1)
                Text("\(item.formattedStamp) · \(item.protocolLabel)")
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(item.question.type ?? "A")
                .font(.system(size: 9, weight: .semibold))
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(Color.secondary.opacity(0.16), in: Capsule())
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    private func streetRow(_ item: StreetDomain) -> some View {
        HStack(spacing: 9) {
            DomainIconView(domain: item.domain, size: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.domain)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                Text("\(item.localStamp) · \(item.port ?? "—")")
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Text((item.proto ?? "tcp").uppercased())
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
        if live.kind == .home { await client.refreshQueryLogOnly() }
    }
}

/// Что открывается из карточки устройства: один лист на всё окно, чтобы
/// iOS 27 не путал несколько `.sheet(item:)` сразу.
enum V5DeviceSheet: Identifiable {
    case request(V5MergedRow)
    case streetRequest(StreetRow)
    case rules

    var id: String {
        switch self {
        case .request(let row): return "request|\(row.id)"
        case .streetRequest(let row): return "street|\(row.id)"
        case .rules: return "rules"
        }
    }
}

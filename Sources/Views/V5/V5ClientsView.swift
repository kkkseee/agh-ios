import SwiftUI
import UIKit

// MARK: - v5.2 (build 43): «Устройства» в едином стиле V5
//
// В v5.0–5.1 экран «Устройства» открывался шторкой и был обычным `List` из
// `ClientsView`: заголовки секций, шевроны, «cheap» строки — в новом каркасе он
// читался как чужое окно. Здесь тот же набор данных, но в стиле V5: стеклянные
// карточки, свои строки, поиск по имени, IP и MAC, сводка сверху.
//
// Ничего не потеряно: клиенты AdGuard Home, клиенты «с улицы» с их доменами,
// проверка Cloudflare IP и полный экран «Устройства роутера» — всё на месте.
// Тап по устройству, как и раньше, закрывает экран и уводит в «Журнал → Flint 4»
// с фильтром по этому устройству.

struct V5ClientsView: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @AppStorage("v5_tab") private var v5TabRaw = V5Tab.home.rawValue
    @AppStorage("v5_log_device_id") private var v5LogDeviceRaw = ""

    @State private var search = ""
    @State private var sheet: V5ClientsSheet?

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }
    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    // MARK: - Данные

    private var onlineDevices: [OnlineDevice] {
        client.onlineDevices.filter { dev in
            guard !query.isEmpty else { return true }
            let name = client.onlineName(for: dev)
            return name.lowercased().contains(query)
                || dev.ip.contains(query)
                || dev.mac.lowercased().contains(query)
        }
    }

    private var streetClients: [StreetClient] {
        client.streetClients.filter { item in
            guard !query.isEmpty else { return true }
            return item.name.lowercased().contains(query)
                || item.id.lowercased().contains(query)
                || (item.source_ip ?? "").contains(query)
        }
    }

    private var routerDevices: [RouterDevice] {
        let filtered = tools.devices.filter { dev in
            guard !query.isEmpty else { return true }
            return dev.shownName.lowercased().contains(query)
                || dev.ip.contains(query)
                || dev.mac.lowercased().contains(query)
        }
        return filtered.sorted { lhs, rhs in
            if lhs.online != rhs.online { return lhs.online && !rhs.online }
            return lhs.shownName.localizedCaseInsensitiveCompare(rhs.shownName) == .orderedAscending
        }
    }

    private var streetOnlineCount: Int {
        client.streetClients.filter { $0.isOnline }.count
    }

    private var routerOnlineCount: Int {
        tools.devices.filter { $0.online }.count
    }

    var body: some View {
        NavigationStack {
            SmoothListHost(groups: clientGroups)
            .auroraNavigationBackground(accent: accent)
            .navigationTitle("Устройства")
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
                    .accessibilityLabel("Обновить устройства")
                }
            }
            .refreshable { await reload() }
            .task { await reload() }
            .sheet(item: $sheet) { item in
                switch item {
                case .agh(let dev):
                    V5ClientDetailSheet(device: dev,
                                        name: client.onlineName(for: dev),
                                        onJournal: openJournal)
                        .environmentObject(client)
                        .environmentObject(theme)
                case .router(let dev):
                    V5RouterDeviceSheet(device: dev, onJournal: openJournal)
                        .environmentObject(tools)
                        .environmentObject(theme)
                case .street(let info):
                    V5StreetClientSheet(info: info)
                        .environmentObject(client)
                        .environmentObject(tools)
                        .environmentObject(theme)
                case .cfIP:
                    CloudflareIPView()
                        .environmentObject(tools)
                        .environmentObject(theme)
                case .allRouter:
                    DeviceManagerView()
                        .environmentObject(tools)
                        .environmentObject(theme)
                }
            }
        }
    }

    // MARK: - v6.39: «Устройства» на нативном UIKit-списке (как «Журнал»)

    /// Сводка, поиск (строка с постоянной версией — не теряет клавиатуру) и
    /// три карточки со списками — строки-ячейки `UITableView` (`SmoothListHost`).
    private var clientGroups: [SmoothGroup] {
        var groups: [SmoothGroup] = []

        var top: [SmoothRow] = []
        top.append(padClientRow(id: "summary", version: "sum|\(client.onlineDevices.count)|\(streetOnlineCount)|\(client.streetClients.count)|\(routerOnlineCount)|\(tools.devices.count)") { summary })
        top.append(SmoothRow(id: "search", version: "clients-search") {
            V5SearchField(placeholder: "Имя, IP или MAC", text: $search, tint: accent)
                .padding(.horizontal, 14)
        })
        groups.append(SmoothGroup(id: "cl.top", rows: top, spacing: 10, bottomSpacing: 10))

        let card = SmoothCardStyle(corner: 18, padding: 4, tint: nil, horizontalInset: 14,
                                   topSpacing: 0, bottomSpacing: 10, dividerLeading: 40,
                                   showsDividers: true, rowSpacing: 0)

        // Клиенты AdGuard Home — v6.40: чистые UIKit-ячейки (`NativeRowCell`)
        var onlineRows: [SmoothRow] = []
        if client.onlineDevices.isEmpty {
            onlineRows.append(SmoothRow(id: "empty", version: "cl-empty-online") { self.emptyRow("Список пуст: AdGuard Home не отдал клиентов или ещё грузит.") })
        } else if onlineDevices.isEmpty {
            onlineRows.append(SmoothRow(id: "none", version: "q|\(search)") { self.emptyRow("По запросу «\(self.search)» никого нет.") })
        } else {
            for dev in onlineDevices {
                let name = client.onlineName(for: dev)
                onlineRows.append(nativeClientRow(
                    id: "agh.\(dev.id)",
                    version: "agh|\(name)|\(dev.ip)|\(dev.mac)|\(dev.state)",
                    icon: "desktopcomputer", tint: .green,
                    title: name,
                    subtitle: "\(dev.ip) · \(dev.mac)",
                    value: dev.state.isEmpty ? "онлайн" : dev.state,
                    valueTint: .green
                ) {
                    Haptics.tap()
                    sheet = .agh(dev)
                })
            }
        }
        groups.append(SmoothGroup(id: "cl.online.head",
                                  rows: [padClientRow(id: "header", version: "hdr|clients-agh|\(accent)") { V5GroupHeader(title: "Клиенты AdGuard Home", tint: accent) }],
                                  spacing: 0, bottomSpacing: 6))
        groups.append(SmoothGroup(id: "cl.online.card", rows: onlineRows, card: card))

        // С улицы (XHTTP / WS)
        var streetRows: [SmoothRow] = []
        streetRows.append(nativeClientRow(
            id: "cfip",
            version: "cfip|\(accent)",
            icon: "speedometer",
            tint: Color(red: 0.16, green: 0.60, blue: 0.96),
            title: "Проверка Cloudflare IP",
            subtitle: "Пинг с iPhone до четырёх адресов и копия vless://",
            value: nil,
            valueTint: .secondary
        ) {
            Haptics.tap()
            sheet = .cfIP
        })
        if client.streetClients.isEmpty {
            streetRows.append(SmoothRow(id: "empty", version: "cl-empty-street") { self.emptyRow("Роутер не отдал список клиентов с улицы.") })
        } else if streetClients.isEmpty {
            streetRows.append(SmoothRow(id: "none", version: "q|\(search)") { self.emptyRow("По запросу «\(self.search)» никого нет.") })
        } else {
            for item in streetClients {
                streetRows.append(nativeClientRow(
                    id: "street.\(item.id)",
                    version: "street|\(item.isOnline)|\(item.name)|\(item.protocolLabel)|\(item.port ?? 0)|\(item.lastSeenLabel)|\(item.domains_count ?? 0)",
                    icon: "antenna.radiowaves.left.and.right",
                    tint: item.isOnline ? .green : .secondary,
                    title: item.name,
                    subtitle: "\(item.protocolLabel) · порт \(item.port ?? 0) · \(item.lastSeenLabel)",
                    value: "\(item.domains_count ?? 0) дом.",
                    valueTint: .blue
                ) {
                    Haptics.tap()
                    sheet = .street(item)
                })
            }
        }
        groups.append(SmoothGroup(id: "cl.street.head",
                                  rows: [padClientRow(id: "header", version: "hdr|clients-street|\(accent)") { V5GroupHeader(title: "С улицы (XHTTP / WS)", tint: accent) }],
                                  spacing: 0, bottomSpacing: 6))
        groups.append(SmoothGroup(id: "cl.street.card", rows: streetRows, card: card))

        // Устройства сети
        var routerRows: [SmoothRow] = []
        if tools.devices.isEmpty {
            routerRows.append(SmoothRow(id: "empty", version: "cl-empty-router") { self.emptyRow("Роутер не отдал устройства (или список ещё грузится).") })
        } else if routerDevices.isEmpty {
            routerRows.append(SmoothRow(id: "none", version: "q|\(search)") { self.emptyRow("По запросу «\(self.search)» никого нет.") })
        } else {
            for dev in Array(routerDevices.prefix(8)) {
                routerRows.append(nativeClientRow(
                    id: "router.\(dev.id)",
                    version: "router|\(dev.online)|\(dev.paused)|\(dev.shownName)|\(dev.ip)|\(dev.band)|\(dev.wired)",
                    icon: dev.wired ? "cable.connector" : "wifi",
                    tint: dev.online ? .teal : .secondary,
                    title: dev.shownName,
                    subtitle: "\(dev.ip) · \(dev.band.isEmpty ? (dev.wired ? "кабель" : "Wi-Fi") : dev.band)",
                    value: dev.paused ? "пауза" : (dev.online ? "онлайн" : "офлайн"),
                    valueTint: dev.paused ? .orange : (dev.online ? .green : .secondary)
                ) {
                    Haptics.tap()
                    sheet = .router(dev)
                })
            }
            routerRows.append(allRouterSmoothRow)
        }
        groups.append(SmoothGroup(id: "cl.router.head",
                                  rows: [padClientRow(id: "header", version: "hdr|clients-router|\(accent)") { V5GroupHeader(title: "Устройства сети", tint: accent) }],
                                  spacing: 0, bottomSpacing: 6))
        groups.append(SmoothGroup(id: "cl.router.card", rows: routerRows, card: card))

        groups.append(SmoothGroup(id: "cl.footer", rows: [
            padClientRow(id: "footer", version: "cl-footer") {
                Text("Тап по устройству AdGuard Home открывает журнал этого устройства. Клиенты «с улицы» — это вход через Cloudflare-туннель (XHTTP / WS).")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 2)
            }
        ], spacing: 0, bottomSpacing: 26))

        return groups
    }

    // MARK: - v6.40: строки «Устройств» — чистые UIKit-ячейки (`NativeRowCell`)

    private func nativeClientRow(id: String, version: String, icon: String, tint: Color,
                                 title: String, subtitle: String, value: String?, valueTint: Color,
                                 onTap: @escaping () -> Void) -> SmoothRow {
        var cfg = NativeRowConfig(icon: icon, iconTint: nativeColor(tint), title: title)
        cfg.titleSize = 13.5
        cfg.titleWeight = .semibold
        cfg.titleLines = 1
        cfg.subtitle = subtitle.isEmpty ? nil : subtitle
        cfg.subtitleSize = 10
        cfg.subtitleMonoDigits = true
        if let value, !value.isEmpty {
            cfg.value = value
            cfg.valueTint = nativeColor(valueTint)
            cfg.valueSize = 10.5
        }
        cfg.chevron = true
        cfg.onTap = onTap
        return SmoothRow(id: id, version: version, native: cfg)
    }

    private var allRouterSmoothRow: SmoothRow {
        var cfg = NativeRowConfig(icon: "square.grid.2x2", iconTint: nativeColor(accent), title: "Все устройства роутера")
        cfg.iconSize = 11
        cfg.titleSize = 12
        cfg.titleWeight = .semibold
        cfg.titleColor = nativeColor(accent)
        cfg.value = "\(tools.devices.count)"
        cfg.valueTint = .secondaryLabel
        cfg.valueSize = 10.5
        cfg.chevron = true
        cfg.vPad = 10
        cfg.onTap = {
            Haptics.tap()
            sheet = .allRouter
        }
        return SmoothRow(id: "allRouter", version: "allRouter|\(tools.devices.count)|\(accent)", native: cfg)
    }

    private func padClientRow<Content: View>(id: String, version: String, @ViewBuilder content: @escaping () -> Content) -> SmoothRow {
        SmoothRow(id: id, version: version) {
            content().padding(.horizontal, 14)
        }
    }

    private func onlineClientRow(_ dev: OnlineDevice) -> some View {
        Button {
            Haptics.tap()
            sheet = .agh(dev)
        } label: {
            row(icon: "desktopcomputer",
                tint: .green,
                title: client.onlineName(for: dev),
                subtitle: "\(dev.ip) · \(dev.mac)",
                value: dev.state.isEmpty ? "онлайн" : dev.state,
                valueTint: .green)
        }
        .buttonStyle(.plain)
    }

    private var streetCFIPRow: some View {
        Button {
            Haptics.tap()
            sheet = .cfIP
        } label: {
            row(icon: "speedometer",
                tint: Color(red: 0.16, green: 0.60, blue: 0.96),
                title: "Проверка Cloudflare IP",
                subtitle: "Пинг с iPhone до четырёх адресов и копия vless://",
                value: nil,
                valueTint: .secondary)
        }
        .buttonStyle(.plain)
    }

    private func streetClientRow(_ item: StreetClient) -> some View {
        Button {
            Haptics.tap()
            sheet = .street(item)
        } label: {
            row(icon: "antenna.radiowaves.left.and.right",
                tint: item.isOnline ? .green : .secondary,
                title: item.name,
                subtitle: "\(item.protocolLabel) · порт \(item.port ?? 0) · \(item.lastSeenLabel)",
                value: "\(item.domains_count ?? 0) дом.",
                valueTint: .blue)
        }
        .buttonStyle(.plain)
    }

    private func routerDeviceRow(_ dev: RouterDevice) -> some View {
        Button {
            Haptics.tap()
            sheet = .router(dev)
        } label: {
            row(icon: dev.wired ? "cable.connector" : "wifi",
                tint: dev.online ? .teal : .secondary,
                title: dev.shownName,
                subtitle: "\(dev.ip) · \(dev.band.isEmpty ? (dev.wired ? "кабель" : "Wi-Fi") : dev.band)",
                value: dev.paused ? "пауза" : (dev.online ? "онлайн" : "офлайн"),
                valueTint: dev.paused ? .orange : (dev.online ? .green : .secondary))
        }
        .buttonStyle(.plain)
    }

    private var allRouterRow: some View {
        Button {
            Haptics.tap()
            sheet = .allRouter
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 11, weight: .semibold))
                Text("Все устройства роутера")
                    .font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 4)
                Text("\(tools.devices.count)")
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .foregroundStyle(accent)
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Сводка

    private var summary: some View {
        HStack(spacing: 6) {
            StatTile(title: "Онлайн", value: "\(client.onlineDevices.count)",
                     caption: "клиенты AGH", tint: .green, icon: "desktopcomputer")
            StatTile(title: "С улицы", value: "\(streetOnlineCount)",
                     caption: "из \(client.streetClients.count)", tint: .blue, icon: "antenna.radiowaves.left.and.right")
            StatTile(title: "В сети", value: "\(routerOnlineCount)",
                     caption: "из \(tools.devices.count)", tint: .teal, icon: "wifi")
        }
    }

    // MARK: - Клиенты AdGuard Home

    private var onlineGroup: some View {
        group("Клиенты AdGuard Home") {
            if client.onlineDevices.isEmpty {
                emptyRow("Список пуст: AdGuard Home не отдал клиентов или ещё грузит.")
            } else if onlineDevices.isEmpty {
                emptyRow("По запросу «\(search)» никого нет.")
            } else {
                ForEach(onlineDevices) { dev in
                    Button {
                        Haptics.tap()
                        sheet = .agh(dev)
                    } label: {
                        row(icon: "desktopcomputer",
                            tint: .green,
                            title: client.onlineName(for: dev),
                            subtitle: "\(dev.ip) · \(dev.mac)",
                            value: dev.state.isEmpty ? "онлайн" : dev.state,
                            valueTint: .green)
                    }
                    .buttonStyle(.plain)
                    if dev.id != onlineDevices.last?.id { divider }
                }
            }
        }
    }

    // MARK: - С улицы

    private var streetGroup: some View {
        group("С улицы (XHTTP / WS)") {
            Button {
                Haptics.tap()
                sheet = .cfIP
            } label: {
                row(icon: "speedometer",
                    tint: Color(red: 0.16, green: 0.60, blue: 0.96),
                    title: "Проверка Cloudflare IP",
                    subtitle: "Пинг с iPhone до четырёх адресов и копия vless://",
                    value: nil,
                    valueTint: .secondary)
            }
            .buttonStyle(.plain)

            if !client.streetClients.isEmpty {
                divider
            }

            if client.streetClients.isEmpty {
                emptyRow("Роутер не отдал список клиентов с улицы.")
            } else if streetClients.isEmpty {
                emptyRow("По запросу «\(search)» никого нет.")
            } else {
                ForEach(streetClients) { item in
                    Button {
                        Haptics.tap()
                        sheet = .street(item)
                    } label: {
                        row(icon: "antenna.radiowaves.left.and.right",
                            tint: item.isOnline ? .green : .secondary,
                            title: item.name,
                            subtitle: "\(item.protocolLabel) · порт \(item.port ?? 0) · \(item.lastSeenLabel)",
                            value: "\(item.domains_count ?? 0) дом.",
                            valueTint: .blue)
                    }
                    .buttonStyle(.plain)
                    if item.id != streetClients.last?.id { divider }
                }
            }
        }
    }

    // MARK: - Устройства роутера

    private var routerGroup: some View {
        group("Устройства сети") {
            if tools.devices.isEmpty {
                emptyRow("Роутер не отдал устройства (или список ещё грузится).")
            } else if routerDevices.isEmpty {
                emptyRow("По запросу «\(search)» никого нет.")
            } else {
                ForEach(Array(routerDevices.prefix(8))) { dev in
                    Button {
                        Haptics.tap()
                        sheet = .router(dev)
                    } label: {
                        row(icon: dev.wired ? "cable.connector" : "wifi",
                            tint: dev.online ? .teal : .secondary,
                            title: dev.shownName,
                            subtitle: "\(dev.ip) · \(dev.band.isEmpty ? (dev.wired ? "кабель" : "Wi-Fi") : dev.band)",
                            value: dev.paused ? "пауза" : (dev.online ? "онлайн" : "офлайн"),
                            valueTint: dev.paused ? .orange : (dev.online ? .green : .secondary))
                    }
                    .buttonStyle(.plain)
                    divider
                }
                Button {
                    Haptics.tap()
                    sheet = .allRouter
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "square.grid.2x2")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Все устройства роутера")
                            .font(.system(size: 12, weight: .semibold))
                        Spacer(minLength: 4)
                        Text("\(tools.devices.count)")
                            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .foregroundStyle(accent)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Мелочи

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

    private func emptyRow(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
    }

    private func row(icon: String, tint: Color, title: String, subtitle: String,
                     value: String?, valueTint: Color) -> some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(tint.opacity(0.14))
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 29, height: 29)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            if let value, !value.isEmpty {
                Text(value)
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(valueTint)
                    .lineLimit(1)
            }

            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }

    // MARK: - Действия

    private func reload() async {
        // v6.17: четыре независимые загрузки — параллельно.
        let client = self.client
        let tools = self.tools
        let needDevices = tools.devices.isEmpty
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await client.refreshOnlineDevices() }
            group.addTask { await client.loadStreetClients() }
            if needDevices { group.addTask { await tools.loadDevices(silent: true) } }
            group.addTask { await client.loadRouterDeviceNames() }
        }
    }

    /// Тап «в журнал»: закрываем обе шторки и открываем «Журнал → Flint 4»
    /// с фильтром по устройству — так же, как это делал прежний `ClientsView`.
    private func openJournal(ip: String, name: String) {
        client.openLiveLog(forIP: ip, name: name)
        v5LogDeviceRaw = "home|\(ip)"
        v5TabRaw = V5Tab.log.rawValue
        sheet = nil
        Task {
            try? await Task.sleep(nanoseconds: 220_000_000)
            dismiss()
        }
    }
}

// MARK: - Что открывается из «Устройств»

private enum V5ClientsSheet: Identifiable {
    case agh(OnlineDevice)
    case router(RouterDevice)
    case street(StreetClient)
    case cfIP
    case allRouter

    var id: String {
        switch self {
        case .agh(let dev): return "agh-\(dev.ip)"
        case .router(let dev): return "router-\(dev.id)"
        case .street(let info): return "street-\(info.id)"
        case .cfIP: return "cf-ip"
        case .allRouter: return "all-router"
        }
    }
}

// MARK: - Карточка клиента AdGuard Home

struct V5ClientDetailSheet: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    let device: OnlineDevice
    let name: String
    let onJournal: (String, String) -> Void

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    var body: some View {
        NavigationStack {
            NativeScrollView {
                VStack(spacing: 12) {
                    headerCard
                    infoCard
                    Button {
                        Haptics.select()
                        onJournal(device.ip, name)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "list.bullet.rectangle")
                                .font(.system(size: 12, weight: .semibold))
                            Text("Открыть журнал устройства")
                                .font(.system(size: 12.5, weight: .semibold))
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 11)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .glassCard(corner: 16, tint: accent, padding: 0)

                    Text("Журнал откроется с фильтром по этому устройству: его запросы, блокировки и причина.")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, 24)
            }
            .auroraNavigationBackground(accent: accent)
            .navigationTitle("Устройство")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }
    }

    private var headerCard: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(Color.green.opacity(0.14)).frame(width: 38, height: 38)
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.green)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.system(size: 14, weight: .bold))
                    .lineLimit(2)
                Text(hostLine)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(device.state.isEmpty ? "онлайн" : device.state)
                .font(.system(size: 9.5, weight: .bold))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .foregroundStyle(.green)
                .background(Color.green.opacity(0.14), in: Capsule())
        }
        .padding(12)
        .glassCard(corner: 18, tint: .green, padding: 0)
    }

    private var hostLine: String {
        if device.host.isEmpty { return device.ip }
        return "\(device.host) · \(device.ip)"
    }

    private var infoCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "Адреса", icon: "network", tint: accent)
            InfoRow(name: "IP", value: device.ip, mono: true)
            InfoRow(name: "MAC", value: device.mac, mono: true)
            if !device.host.isEmpty {
                InfoRow(name: "Имя в сети", value: device.host)
            }
            InfoRow(name: "Состояние", value: device.state.isEmpty ? "онлайн" : device.state,
                    tint: .green)
            Button {
                UIPasteboard.general.string = device.ip
                Haptics.success()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 10, weight: .semibold))
                    Text("Скопировать IP")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(accent)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .glassPill(tint: accent, active: false)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }
}

// MARK: - Карточка устройства роутера

struct V5RouterDeviceSheet: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    let device: RouterDevice
    let onJournal: (String, String) -> Void

    @State private var busy = false

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    private var fresh: RouterDevice {
        tools.devices.first { $0.id == device.id } ?? device
    }

    var body: some View {
        NavigationStack {
            NativeScrollView {
                VStack(spacing: 12) {
                    headerCard
                    infoCard
                    actionsCard
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, 24)
            }
            .auroraNavigationBackground(accent: accent)
            .navigationTitle("Устройство сети")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }
    }

    private var headerCard: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(tint.opacity(0.14)).frame(width: 38, height: 38)
                Image(systemName: fresh.wired ? "cable.connector" : "wifi")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(tint)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(fresh.shownName)
                    .font(.system(size: 14, weight: .bold))
                    .lineLimit(2)
                Text("\(fresh.ip) · \(fresh.nameSource)")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(fresh.paused ? "пауза" : (fresh.online ? "онлайн" : "офлайн"))
                .font(.system(size: 9.5, weight: .bold))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .foregroundStyle(tint)
                .background(tint.opacity(0.14), in: Capsule())
        }
        .padding(12)
        .glassCard(corner: 18, tint: tint, padding: 0)
    }

    private var tint: Color {
        if fresh.paused { return .orange }
        return fresh.online ? .green : .secondary
    }

    private var infoCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "Сеть", icon: "wifi", tint: accent)
            InfoRow(name: "IP", value: fresh.ip, mono: true)
            InfoRow(name: "MAC", value: fresh.mac, mono: true)
            InfoRow(name: "Подключение", value: fresh.wired ? "кабель" : (fresh.band.isEmpty ? "Wi-Fi" : fresh.band))
            if let signal = fresh.signalDbm {
                InfoRow(name: "Сигнал", value: String(format: "%.0f dBm", signal),
                        tint: signal > -67 ? .green : .orange, mono: true)
            }
            if let qos = fresh.qos?.down, qos > 0 {
                InfoRow(name: "Лимит", value: "\(qos) Мбит/с", mono: true)
            }
            if let route = fresh.route?.target, !route.isEmpty {
                InfoRow(name: "Маршрут", value: route, mono: true)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private var actionsCard: some View {
        VStack(spacing: 0) {
            Button {
                Haptics.select()
                onJournal(fresh.ip, fresh.shownName)
            } label: {
                actionRow(icon: "list.bullet.rectangle", tint: accent,
                          title: "Открыть журнал устройства",
                          subtitle: "Запросы, блокировки и причина")
            }
            .buttonStyle(.plain)

            Divider().opacity(0.28).padding(.leading, 40)

            Button {
                guard !busy else { return }
                busy = true
                Haptics.warning()
                Task {
                    _ = await tools.pause(fresh, minutes: 30)
                    busy = false
                }
            } label: {
                HStack(spacing: 11) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color.orange.opacity(0.14))
                        Image(systemName: fresh.paused ? "play.fill" : "pause.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.orange)
                    }
                    .frame(width: 29, height: 29)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(fresh.paused ? "Снять паузу" : "Пауза на 30 минут")
                            .font(.system(size: 13.5, weight: .semibold))
                        Text(fresh.paused ? "Устройство снова в сети" : "Интернет вернётся сам")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    if busy {
                        ProgressView().scaleEffect(0.7)
                    }
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .glassCard(corner: 18, tint: .orange, padding: 4)
    }

    private func actionRow(icon: String, tint: Color, title: String, subtitle: String) -> some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(tint.opacity(0.14))
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 29, height: 29)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }
}

// MARK: - Клиент «с улицы» и его домены

struct V5StreetClientSheet: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    let info: StreetClient

    @State private var search = ""
    @State private var routeTarget: RouteDomainTarget?

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    private var live: StreetClient {
        client.streetClients.first(where: { $0.id == info.id }) ?? info
    }

    private var rows: [StreetDomain] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return client.streetDomains.filter { item in
            if let email = item.email, !email.isEmpty, email != info.id { return false }
            if q.isEmpty { return true }
            return item.domain.lowercased().contains(q)
        }
    }

    var body: some View {
        NavigationStack {
            NativeScrollView {
                VStack(spacing: 12) {
                    headerCard
                    domainsCard
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, 24)
            }
            .auroraNavigationBackground(accent: accent)
            .navigationTitle("С улицы")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Haptics.tap()
                        Task { await client.loadStreetClients() }
                    } label: {
                        if client.isLoadingStreet {
                            ProgressView().scaleEffect(0.7)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(client.isLoadingStreet)
                }
            }
            .refreshable { await client.loadStreetClients() }
            .task {
                if client.streetDomains.isEmpty { await client.loadStreetClients() }
            }
            .sheet(item: $routeTarget) { target in
                V5DomainRouteSheet(domain: target.domain)
                    .environmentObject(tools)
                    .environmentObject(theme)
            }
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(headerTint.opacity(0.14)).frame(width: 36, height: 36)
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(headerTint)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(info.name)
                        .font(.system(size: 14, weight: .bold))
                        .lineLimit(2)
                    Text(live.isOnline ? "Онлайн · \(live.lastSeenLabel)" : "Не в сети · \(live.lastSeenLabel)")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(live.protocolLabel)
                    .font(.system(size: 9.5, weight: .bold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .foregroundStyle(.blue)
                    .background(Color.blue.opacity(0.14), in: Capsule())
            }

            Divider().opacity(0.3)

            InfoRow(name: "Вход", value: "\(live.inbound ?? "—") · порт \(live.port ?? 0)", mono: true)
            InfoRow(name: "Запросов", value: "\(live.requests_count ?? 0)", mono: true)
            InfoRow(name: "Доменов", value: "\(live.domains_count ?? 0)", mono: true)
            if let ip = live.source_ip, !ip.isEmpty {
                InfoRow(name: "IP в сети", value: ip, mono: true)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: headerTint, padding: 0)
    }

    private var headerTint: Color { live.isOnline ? .green : .secondary }

    private var domainsCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                ToolSectionHeader(title: "Домены (\(rows.count))", icon: "globe", tint: accent)
            }
            V5SearchField(placeholder: "Поиск по домену", text: $search, tint: accent)

            if rows.isEmpty {
                Text(search.isEmpty ? "Пока нет обращений — включите VPN с улицы."
                                    : "По запросу «\(search)» ничего нет.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
            } else {
                ForEach(rows) { item in
                    HStack(spacing: 9) {
                        DomainIconView(domain: item.domain, size: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.domain)
                                .font(.system(size: 12.5, weight: .medium))
                                .lineLimit(1)
                            Text("порт \(item.port ?? "—") · \(item.proto ?? "tcp") · \(item.date ?? "") \(item.time ?? "")")
                                .font(.system(size: 9.5).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Button {
                            Haptics.tap()
                            routeTarget = RouteDomainTarget(domain: item.domain)
                        } label: {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(accent)
                                .frame(width: 26, height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Маршрут домена \(item.domain)")
                    }
                    .padding(.vertical, 3)
                    .contextMenu {
                        Button {
                            UIPasteboard.general.string = item.domain
                            Haptics.success()
                        } label: {
                            Label("Скопировать домен", systemImage: "doc.on.doc")
                        }
                        Button {
                            Haptics.tap()
                            routeTarget = RouteDomainTarget(domain: item.domain)
                        } label: {
                            Label("Маршрут в 1 тап", systemImage: "arrow.triangle.branch")
                        }
                    }
                }
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }
}

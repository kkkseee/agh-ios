import SwiftUI

// MARK: - v5.0: вкладка «Журнал»
//
// Одна лента и переключатель источников. Внутри — те же журналы, что и раньше:
// `QueryLogView` (Flint 4) и `NextDNSLogView` (NextDNS) не переписаны и не
// урезаны, у каждого свои детали, фильтры и живой режим.

enum V5LogSource: String, CaseIterable, Identifiable {
    case all
    case flint
    case nextdns
    case wifi

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "Все"
        case .flint: return "Flint 4"
        case .nextdns: return "NextDNS"
        case .wifi: return "Wi-Fi"
        }
    }
}

struct LogV5View: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var nextdns: NextDNSClient
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings

    @AppStorage("v5_log_source") private var sourceRaw = V5LogSource.all.rawValue
    @State private var sheet: V5Sheet?

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    private var source: V5LogSource {
        V5LogSource(rawValue: sourceRaw) ?? .all
    }

    var body: some View {
        VStack(spacing: 0) {
            header

            Group {
                switch source {
                case .all:
                    MergedLogV5View()
                case .flint:
                    if client.config == nil {
                        LoginView()
                    } else {
                        QueryLogView()
                    }
                case .nextdns:
                    NextDNSLogView()
                case .wifi:
                    WiFiLogV5View()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(AuroraBackground(accent: accent).opacity(0.9))
        .v5Sheets($sheet)
        .onChange(of: sourceRaw) { _, _ in
            // Живой режим NextDNS включается, только когда его журнал открыт —
            // тот же флаг, что и в старых вкладках.
            if source == .nextdns { nextdns.selectedTab = 1 }
        }
        .onAppear {
            if source == .nextdns { nextdns.selectedTab = 1 }
        }
    }

    private var header: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text("Журнал")
                    .font(.system(size: 20, weight: .bold))
                Spacer(minLength: 0)
                if source == .wifi {
                    Button {
                        Haptics.tap()
                        Task {
                            await tools.loadDevices()
                            await tools.loadEvents()
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(accent)
                }
            }
            .padding(.horizontal, 16)

            Picker("Источник", selection: Binding(
                get: { source },
                set: { sourceRaw = $0.rawValue }
            )) {
                ForEach(V5LogSource.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
        }
        .padding(.top, 6)
        .padding(.bottom, 8)
    }
}

// MARK: - Смешанная лента «Все»

/// Одна строка общей ленты: источник, домен, устройство, время.
struct V5MergedRow: Identifiable {
    let id: String
    let date: Date?
    let domain: String
    let device: String
    let ip: String?
    let blocked: Bool
    let source: String
    let time: String
}

/// «Все»: журнал Flint 4 и журнал NextDNS в одной ленте, свежее сверху.
///
/// v5.0.1: у ленты появился настоящий Live (2 с) и рабочий выбор устройства —
/// крупная кнопка-пилюля открывает лист с поиском и количеством событий,
/// выбор живёт в `@AppStorage` и переживает перезапуск.
struct MergedLogV5View: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var nextdns: NextDNSClient
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.scenePhase) private var scenePhase

    @AppStorage("v5_log_device") private var deviceRaw = ""
    @AppStorage("v5_log_live") private var isLive = true

    @State private var search = ""
    @State private var onlyBlocked = false
    @State private var details: V5MergedRow?
    @State private var whyItem: V5WhyDomain?
    @State private var showDevicePicker = false
    @State private var lastTick: Date?

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    private var selectedDevice: String? {
        let name = deviceRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    /// Обе ленты вместе, без фильтров: по ним считаются устройства и их счётчики.
    private var allRows: [V5MergedRow] {
        var out: [V5MergedRow] = []

        for item in client.queryLog.prefix(600) {
            out.append(V5MergedRow(id: "agh|\(item.id)",
                                   date: item.queryDate,
                                   domain: item.question.name,
                                   device: client.displayName(for: item),
                                   ip: item.client,
                                   blocked: item.isBlocked,
                                   source: "Flint 4",
                                   time: item.formattedTime))
        }

        for item in nextdns.logs.prefix(600) {
            out.append(V5MergedRow(id: "nd|\(item.liveKey)",
                                   date: item.date,
                                   domain: item.domain,
                                   device: item.displayDevice ?? item.clientIp ?? "—",
                                   ip: item.clientIp,
                                   blocked: item.isBlocked,
                                   source: "NextDNS",
                                   time: item.formattedTime))
        }

        return out.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    /// Сводка по устройствам — по обеим лентам целиком, а не по уже отфильтрованным строкам:
    /// иначе после выбора устройство пропадало бы из списка, и вернуться к другому было нельзя.
    private var deviceStats: [V5DeviceStat] {
        var map: [String: V5DeviceStat] = [:]
        for row in allRows {
            let name = row.device.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name != "—" else { continue }
            var stat = map[name] ?? V5DeviceStat(name: name)
            stat.total += 1
            if row.blocked { stat.blocked += 1 }
            if row.source == "NextDNS" { stat.nextdns += 1 } else { stat.flint += 1 }
            if let ip = row.ip, !ip.isEmpty { stat.ips.insert(ip) }
            map[name] = stat
        }
        return map.values.sorted { lhs, rhs in
            if lhs.total != rhs.total { return lhs.total > rhs.total }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    /// IP выбранного устройства: второй источник иногда знает только адрес.
    private var selectedIPs: Set<String> {
        guard let selectedDevice else { return [] }
        return deviceStats.first { $0.name == selectedDevice }?.ips ?? []
    }

    private var rows: [V5MergedRow] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let deviceIPs = selectedIPs

        return allRows.filter { row in
            if onlyBlocked && !row.blocked { return false }
            if let selectedDevice {
                let byName = row.device == selectedDevice
                let byIP = row.ip.map { deviceIPs.contains($0) } ?? false
                if !byName && !byIP { return false }
            }
            if !q.isEmpty {
                return row.domain.lowercased().contains(q)
                    || row.device.lowercased().contains(q)
                    || (row.ip ?? "").contains(q)
            }
            return true
        }
    }

    private var emptyText: String {
        if let selectedDevice {
            if onlyBlocked {
                return "У устройства \(selectedDevice) нет блокировок в загруженных записях. Снимите фильтр или выберите другое устройство."
            }
            return "У устройства \(selectedDevice) нет событий в загруженных записях. Обновите журнал или выберите другое устройство."
        }
        return "Пока пусто: журналы загружаются при открытии вкладки."
    }

    /// Смена любого из значений перезапускает цикл опроса; уход с экрана
    /// (`.task` отменяется) или в фон — останавливает его.
    private var liveKey: String {
        "\(isLive)-\(scenePhase == .active)"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    fileterChips
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 2, leading: 12, bottom: 4, trailing: 12))

                    counterRow
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 4, trailing: 16))

                    if rows.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(emptyText)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                            if selectedDevice != nil {
                                Button {
                                    Haptics.tap()
                                    deviceRaw = ""
                                } label: {
                                    Text("Показать все устройства")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(accent)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .listRowBackground(Color.clear)
                    }

                    ForEach(rows) { row in
                        Button {
                            Haptics.tap()
                            details = row
                        } label: {
                            mergedRow(row)
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing) {
                            if row.blocked {
                                Button("Разрешить") {
                                    Haptics.select()
                                    Task { await client.toggleBlockDomain(row.domain, block: false) }
                                }
                                .tint(.green)
                            } else {
                                Button("Блок") {
                                    Haptics.warning()
                                    Task { await client.toggleBlockDomain(row.domain, block: true) }
                                }
                                .tint(.red)
                            }
                        }
                        .contextMenu {
                            Button {
                                UIPasteboard.general.string = row.domain
                                Haptics.success()
                            } label: {
                                Label("Скопировать домен", systemImage: "doc.on.doc")
                            }
                            Button {
                                Haptics.tap()
                                whyItem = V5WhyDomain(domain: row.domain)
                            } label: {
                                Label("Почему так?", systemImage: "questionmark.circle")
                            }
                        }
                    }
                } header: {
                    Text("Одна лента")
                } footer: {
                    Text("Flint 4 отдаёт журнал за последние сутки, NextDNS — по тарифу профиля. Строки обоих источников идут вместе, свежие сверху. Live опрашивает оба журнала каждые 2 секунды и останавливается, когда вы уходите с экрана или приложение уходит в фон.")
                        .font(.caption2)
                }
            }
            .miniPlayerInset()
            .glassListBackground()
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .searchable(text: $search, prompt: "Домен, устройство или IP")
            .navigationTitle("Все источники")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    liveButton
                }
            }
            .refreshable {
                await client.refreshQueryLogOnly()
                await nextdns.refreshLogsLive()
                lastTick = Date()
            }
            .task(id: liveKey) {
                if client.routerDeviceNames.isEmpty { await client.loadRouterDeviceNames() }
                if client.queryLog.isEmpty { await client.refreshQueryLogOnly() }
                if nextdns.logs.isEmpty { await nextdns.refreshLogsLive() }
                lastTick = Date()

                guard isLive, scenePhase == .active else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    if Task.isCancelled { break }
                    guard isLive, scenePhase == .active else { break }
                    await client.refreshQueryLogOnly()
                    await nextdns.refreshLogsLive()
                    lastTick = Date()
                }
            }
            .onChange(of: scenePhase) { _, phase in
                // Вернулись из фона — один тихий опрос, дальше цикл сам продолжится.
                if phase == .active, isLive {
                    Task {
                        await client.refreshQueryLogOnly()
                        await nextdns.refreshLogsLive()
                        lastTick = Date()
                    }
                }
            }
            .sheet(item: $details) { row in
                V5LogDetailSheet(row: row)
                    .environmentObject(client)
                    .environmentObject(tools)
                    .environmentObject(theme)
            }
            .sheet(item: $whyItem) { item in
                WhyBlockedSheet(domain: item.domain)
                    .environmentObject(client)
                    .environmentObject(tools)
                    .environmentObject(theme)
            }
            .sheet(isPresented: $showDevicePicker) {
                V5LogDevicePickerSheet(deviceRaw: $deviceRaw,
                                       stats: deviceStats,
                                       totalEvents: allRows.count)
                    .environmentObject(theme)
            }
        }
    }

    private var liveButton: some View {
        Button {
            Haptics.tap()
            isLive.toggle()
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(isLive ? Color.green : Color.secondary)
                    .frame(width: 8, height: 8)
                Text(isLive ? "Live" : "Пауза")
                    .font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .glassPill(tint: isLive ? .green : .gray, active: isLive)
        }
        .buttonStyle(.plain)
        .tint(isLive ? .green : .secondary)
        .accessibilityLabel(isLive
                            ? "Живой режим включён, нажми, чтобы поставить на паузу"
                            : "Живой режим на паузе, нажми, чтобы включить")
    }

    private var counterRow: some View {
        HStack(spacing: 6) {
            PulseDot(color: isLive ? .green : .secondary, size: 6)
            VStack(alignment: .leading, spacing: 0) {
                Text("\(rows.count) событий · Flint 4 + NextDNS")
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if isLive, let lastTick {
                    Text("обновлено \(ToolFormat.time(lastTick))")
                        .font(.system(size: 8.5).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 4)

            Button {
                Haptics.tap()
                showDevicePicker = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: selectedDevice == nil ? "square.stack.3d.up" : v5DeviceSymbol(selectedDevice ?? ""))
                        .font(.system(size: 10, weight: .semibold))
                    Text(selectedDevice ?? "Все устройства")
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .foregroundStyle(accent)
                .background(accent.opacity(0.14), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(selectedDevice == nil
                                ? "Все устройства, выбрать устройство"
                                : "Выбрано устройство \(selectedDevice ?? ""), изменить")
        }
    }

    private var fileterChips: some View {
        HStack(spacing: 7) {
            Button {
                Haptics.tap()
                onlyBlocked = false
            } label: {
                Text("Все события")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .foregroundStyle(onlyBlocked ? Color.secondary : accent)
                    .glassPill(tint: accent, active: !onlyBlocked)
            }
            .buttonStyle(.plain)

            Button {
                Haptics.tap()
                onlyBlocked = true
            } label: {
                Text("Только блокировки")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .foregroundStyle(onlyBlocked ? Color.red : Color.secondary)
                    .glassPill(tint: .red, active: onlyBlocked)
            }
            .buttonStyle(.plain)

            if let selectedDevice {
                Button {
                    Haptics.tap()
                    deviceRaw = ""
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "xmark")
                            .font(.system(size: 8, weight: .bold))
                        Text(selectedDevice)
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .foregroundStyle(accent)
                    .glassPill(tint: accent, active: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Сбросить фильтр устройства \(selectedDevice)")
            }

            Spacer(minLength: 0)
        }
    }

    private func mergedRow(_ row: V5MergedRow) -> some View {
        HStack(spacing: 9) {
            DomainIconView(domain: row.domain, size: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(row.domain)
                    .font(.system(size: 13, weight: row.blocked ? .semibold : .regular))
                    .foregroundStyle(row.blocked ? Color.red : Color.primary)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Text(row.source)
                        .font(.system(size: 8.5, weight: .bold))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .foregroundStyle(row.source == "NextDNS" ? Color.blue : accent)
                        .background((row.source == "NextDNS" ? Color.blue : accent).opacity(0.14),
                                    in: Capsule())
                    Text(row.device)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            Text(row.time)
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
    }
}

/// Обёртка, чтобы строка домена работала в `.sheet(item:)`.
struct V5WhyDomain: Identifiable {
    let domain: String
    var id: String { domain }
}

// MARK: - Детали строки из общей ленты

struct V5LogDetailSheet: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    let row: V5MergedRow

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    InfoRow(name: "Домен", value: row.domain, mono: true)
                    InfoRow(name: "Источник", value: row.source)
                    InfoRow(name: "Устройство", value: row.device)
                    if let ip = row.ip { InfoRow(name: "IP", value: ip, mono: true) }
                    InfoRow(name: "Статус", value: row.blocked ? "Заблокирован" : "Разрешён",
                            tint: row.blocked ? .red : .green)
                    InfoRow(name: "Время", value: row.time)
                }

                Section {
                    Button {
                        Haptics.warning()
                        Task { await client.toggleBlockDomain(row.domain, block: true) }
                        dismiss()
                    } label: {
                        Label("Заблокировать домен", systemImage: "hand.raised.fill")
                            .foregroundStyle(.red)
                    }
                    Button {
                        Haptics.select()
                        Task { await client.toggleBlockDomain(row.domain, block: false) }
                        dismiss()
                    } label: {
                        Label("Разрешить домен", systemImage: "checkmark.shield.fill")
                            .foregroundStyle(.green)
                    }
                    if row.blocked {
                        Button {
                            Haptics.select()
                            Task { _ = await client.allowTemporarily(row.domain, minutes: 15) }
                            dismiss()
                        } label: {
                            Label("Разрешить на 15 минут", systemImage: "clock.badge.checkmark")
                        }
                    }
                } footer: {
                    Text("Правило добавится в пользовательские правила AdGuard Home и подействует на всю домашнюю сеть.")
                        .font(.caption2)
                }
            }
            .navigationTitle("Запрос")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Wi-Fi: что известно роутеру прямо сейчас

/// Журнал Wi-Fi в v5.0 — честный, но неполный: роутер пока не отдаёт поток
/// подключений hostapd, поэтому показываем его события (подключение, гостевая
/// сеть) и живой снимок беспроводных клиентов. Полный поток отмечен в «Карте
/// переноса» как отложенный — для него нужен новый CGI на роутере.
struct WiFiLogV5View: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings

    @State private var search = ""

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    private var wifiEvents: [HomeEvent] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return tools.events
            .filter { ["device", "guest", "qos"].contains($0.kind) }
            .filter { q.isEmpty || $0.title.lowercased().contains(q) || $0.detail.lowercased().contains(q) }
            .sorted { $0.ts > $1.ts }
    }

    private var wifiDevices: [RouterDevice] {
        tools.devices
            .filter { !$0.wired }
            .sorted { lhs, rhs in
                if lhs.online != rhs.online { return lhs.online && !rhs.online }
                return lhs.shownName.localizedCaseInsensitiveCompare(rhs.shownName) == .orderedAscending
            }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if wifiDevices.isEmpty {
                        Text("Роутер ещё не отдал список клиентов.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    ForEach(wifiDevices) { device in
                        HStack(spacing: 9) {
                            Circle()
                                .fill(device.online ? Color.green : Color.secondary.opacity(0.5))
                                .frame(width: 7, height: 7)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(device.shownName)
                                    .font(.system(size: 13, weight: .medium))
                                    .lineLimit(1)
                                HStack(spacing: 5) {
                                    if !device.band.isEmpty { BandBadge(band: device.band) }
                                    Text(device.ip)
                                        .font(.system(size: 10).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    if device.paused {
                                        Text("пауза")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(.orange)
                                    }
                                }
                            }
                            Spacer(minLength: 4)
                            SignalBars(dbm: device.signalDbm)
                        }
                    }
                } header: {
                    Text("Wi-Fi сейчас · \(wifiDevices.filter { $0.online }.count) онлайн")
                }

                Section {
                    if wifiEvents.isEmpty {
                        Text("Событий Wi-Fi в журнале роутера пока нет.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    ForEach(wifiEvents) { event in
                        HStack(alignment: .top, spacing: 9) {
                            Image(systemName: event.icon)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.teal)
                                .frame(width: 18)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(event.title)
                                    .font(.system(size: 12.5, weight: .semibold))
                                if !event.detail.isEmpty {
                                    Text(event.detail)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                }
                                Text(ToolFormat.dayTime(event.date))
                                    .font(.system(size: 9.5).monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                } header: {
                    Text("События роутера")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Это события, которые фиксирует приложение: подключение устройств, гостевая сеть, лимиты. Поток «кто подключился и отключился» из hostapd роутер пока не отдаёт — для него нужен отдельный CGI. Пункт отмечен в «Карте переноса» как отложенный, данные Wi-Fi от этого не теряются: снимок выше всегда свежий.")
                        Button {
                            Haptics.tap()
                            Task {
                                await tools.loadDevices()
                                await tools.loadEvents()
                            }
                        } label: {
                            Text("Обновить")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(accent)
                        }
                        .buttonStyle(.plain)
                    }
                    .font(.caption2)
                }
            }
            .miniPlayerInset()
            .glassListBackground()
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .searchable(text: $search, prompt: "Устройство или событие")
            .navigationTitle("Wi-Fi")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable {
                await tools.loadDevices()
                await tools.loadEvents()
            }
            .task {
                if tools.devices.isEmpty { await tools.loadDevices() }
                if tools.events.isEmpty { await tools.loadEvents() }
            }
        }
    }
}

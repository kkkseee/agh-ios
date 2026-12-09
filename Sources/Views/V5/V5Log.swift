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
    case street

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "Все"
        case .flint: return "Flint 4"
        case .nextdns: return "NextDNS"
        case .wifi: return "Wi-Fi"
        case .street: return "С улицы"
        }
    }

    var icon: String {
        switch self {
        case .all: return "square.stack.3d.up"
        case .flint: return "shield.lefthalf.filled"
        case .nextdns: return "globe"
        case .wifi: return "wifi"
        case .street: return "antenna.radiowaves.left.and.right"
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
                    WiFiJournalV5View()
                case .street:
                    StreetLogV5View()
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
                if source == .wifi || source == .street {
                    Button {
                        Haptics.tap()
                        Task {
                            if source == .wifi {
                                await tools.loadWifiJournal(limit: 200)
                            } else {
                                await client.loadStreetClients()
                            }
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

            // Пять источников в одном сегменте: встроенный Picker на пять
            // подписей обрезает «NextDNS» и «С улицы», поэтому тот же сегмент
            // прокручивается по горизонтали.

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(V5LogSource.allCases) { item in
                        let selected = source == item
                        Button {
                            Haptics.tap()
                            withAnimation(.easeOut(duration: 0.15)) {
                                sourceRaw = item.rawValue
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: item.icon)
                                    .font(.system(size: 9.5, weight: .semibold))
                                Text(item.title)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                Capsule().fill(selected ? accent.opacity(0.22)
                                                        : Color.primary.opacity(0.06))
                            )
                            .overlay(
                                Capsule().strokeBorder(selected ? accent.opacity(0.55)
                                                                : Color.clear,
                                                       lineWidth: 0.8)
                            )
                            .foregroundStyle(selected ? accent : Color.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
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
    /// Что именно заблокировало: «Список · правило» для Flint 4,
    /// имена причин для NextDNS. nil — строку ничто не блокировало.
    var rule: String? = nil
}

/// Источник записи в общей ленте — для чипов «Flint 4 N / NextDNS M».
enum V5MergedSource: String, CaseIterable, Identifiable {
    case all
    case flint
    case nextdns

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "Оба источника"
        case .flint: return "Flint 4"
        case .nextdns: return "NextDNS"
        }
    }

    var rowSource: String? {
        switch self {
        case .all: return nil
        case .flint: return "Flint 4"
        case .nextdns: return "NextDNS"
        }
    }

    var tint: Color {
        switch self {
        case .all: return .blue
        case .flint: return .green
        case .nextdns: return .blue
        }
    }
}

/// Один лист на весь журнал: iOS 27 путает несколько `.sheet(item:)`
/// на одном экране (это уже ловили в build 41), поэтому все шторки — через
/// одно значение.
private enum V5LogSheet: Identifiable {
    case details(V5MergedRow)
    case why(String)
    case route(String)
    case devices

    var id: String {
        switch self {
        case .details(let row): return "details|\(row.id)"
        case .why(let domain): return "why|\(domain)"
        case .route(let domain): return "route|\(domain)"
        case .devices: return "devices"
        }
    }
}

/// Кэш собранной ленты — только для того, чтобы не строить её пять раз за кадр.
private final class V5MergedCache {
    var key = ""
    var rows: [V5MergedRow] = []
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
    @State private var dateFilter: LogDateFilter = .all
    @State private var mergedSource: V5MergedSource = .all
    /// Сколько строк показывать: «Показать ещё 500» поднимает это число
    /// и догружает журнал AdGuard Home с роутера.
    @State private var visibleLimit = 400
    @State private var activeSheet: V5LogSheet?
    @State private var lastTick: Date?
    /// За один проход `body` лента собирается несколько раз (список, счётчик
    /// устройств, чипы источников). После «Показать ещё 500» в журнале бывают
    /// тысячи строк, поэтому сборка кладётся в кэш по ключу данных.
    @State private var cache = V5MergedCache()

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    private var selectedDevice: String? {
        let name = deviceRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    /// Обе ленты целиком: по ним считаются устройства, их счётчики и чипы дат.
    /// Раньше здесь стоял жёсткий `prefix(600)`, поэтому лента «кончалась».
    private var everything: [V5MergedRow] {
        let key = cacheKey
        if cache.key == key { return cache.rows }
        let built = buildEverything()
        cache.key = key
        cache.rows = built
        return built
    }

    /// Всё, от чего зависит содержимое ленты.
    private var cacheKey: String {
        let flint = client.queryLog.first?.id ?? ""
        let nd = nextdns.logs.first?.liveKey ?? ""
        let filters = client.filtering?.filters?.count ?? 0
        return "\(client.queryLog.count)|\(flint)|\(nextdns.logs.count)|\(nd)|\(filters)"
    }

    private func buildEverything() -> [V5MergedRow] {
        var out: [V5MergedRow] = []

        for item in client.queryLog {
            out.append(V5MergedRow(id: "agh|\(item.id)",
                                   date: item.queryDate,
                                   domain: item.question.name,
                                   device: client.displayName(for: item),
                                   ip: item.client,
                                   blocked: item.isBlocked,
                                   source: "Flint 4",
                                   time: item.formattedTime,
                                   rule: ruleLabel(for: item)))
        }

        for item in nextdns.logs {
            out.append(V5MergedRow(id: "nd|\(item.liveKey)",
                                   date: item.date,
                                   domain: item.domain,
                                   device: item.displayDevice ?? item.clientIp ?? "—",
                                   ip: item.clientIp,
                                   blocked: item.isBlocked,
                                   source: "NextDNS",
                                   time: item.formattedTime,
                                   rule: nextdnsRuleLabel(for: item)))
        }

        return out.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    /// Обе ленты с учётом выбранной даты — база для списка и счётчиков.
    private var allRows: [V5MergedRow] {
        dateFilter == .all ? everything : everything.filter { dateFilter.matches($0.date) }
    }

    /// «Имя списка · правило» для блокировки в Flint 4 — та же логика,
    /// что в `QueryLogView.ruleLabel`.
    private func ruleLabel(for item: QueryLogItem) -> String? {
        guard item.isBlocked else { return nil }
        guard let rule = item.rules?.first else {
            return item.reason == "FilteredBlackList" ? "Чёрный список" : nil
        }
        var parts: [String] = []
        if let name = client.filterName(for: rule.filter_list_id) { parts.append(name) }
        if let text = rule.text, !text.isEmpty { parts.append(text) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// NextDNS присылает готовые имена причин вместо правил.
    private func nextdnsRuleLabel(for item: NextDNSLogItem) -> String? {
        guard item.isBlocked else { return nil }
        let names = item.reasonNames
        return names.isEmpty ? nil : names.joined(separator: " · ")
    }

    /// Сводка по устройствам — по обеим лентам целиком, а не по уже отфильтрованным строкам:
    /// иначе после выбора устройство пропадало бы из списка, и вернуться к другому было нельзя.
    private var deviceStats: [V5DeviceStat] {
        var map: [String: V5DeviceStat] = [:]
        // По обеим лентам и всем датам: иначе выбранная дата уносила бы
        // устройства из пикера, и вернуться к другому было бы нельзя.
        for row in everything {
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
        let sourceName = mergedSource.rowSource

        let filtered = allRows.filter { row in
            if let sourceName, row.source != sourceName { return false }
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
        return Array(filtered.prefix(visibleLimit))
    }

    private func sourceCount(_ source: V5MergedSource) -> Int {
        guard let name = source.rowSource else { return allRows.count }
        return allRows.filter { $0.source == name }.count
    }

    /// Есть ли что догружать: показан весь лимит и журнал AdGuard Home ещё
    /// знает более старые записи.
    private var canLoadMore: Bool {
        rows.count >= visibleLimit && !(client.queryLogOldest ?? "").isEmpty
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
                        .listRowInsets(EdgeInsets(top: 2, leading: 12, bottom: 2, trailing: 12))

                    dateChips
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 4, trailing: 12))

                    counterRow
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 2, trailing: 16))

                    sourceChips
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 5, trailing: 12))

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
                            activeSheet = .details(row)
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
                            // Меню строки догнало журнал Flint 4: копирование,
                            // белый и чёрный список, 15 минут, «почему так»
                            // и маршрут домена в один тап.
                            Button {
                                UIPasteboard.general.string = row.domain
                                Haptics.success()
                            } label: {
                                Label("Скопировать домен", systemImage: "doc.on.doc")
                            }
                            Button {
                                Haptics.warning()
                                Task { await client.toggleBlockDomain(row.domain, block: true) }
                            } label: {
                                Label("В чёрный список", systemImage: "hand.raised.fill")
                            }
                            Button {
                                Haptics.select()
                                Task { await client.toggleBlockDomain(row.domain, block: false) }
                            } label: {
                                Label("В белый список", systemImage: "checkmark.shield.fill")
                            }
                            Button {
                                Haptics.select()
                                Task { _ = await client.allowTemporarily(row.domain, minutes: 15) }
                            } label: {
                                Label("Разрешить на 15 минут", systemImage: "clock.badge.checkmark")
                            }
                            Button {
                                Haptics.tap()
                                activeSheet = .why(row.domain)
                            } label: {
                                Label("Почему так?", systemImage: "questionmark.circle")
                            }
                            Button {
                                Haptics.tap()
                                activeSheet = .route(row.domain)
                            } label: {
                                Label("Маршрут в 1 тап", systemImage: "arrow.triangle.branch")
                            }
                        }
                    }

                    if canLoadMore {
                        Button {
                            Haptics.tap()
                            visibleLimit += 500
                            Task { await client.loadMoreQueryLog() }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.down.circle")
                                    .font(.system(size: 12, weight: .semibold))
                                Text(client.isLoadingMoreLog ? "Загружаю…" : "Показать ещё 500")
                                    .font(.system(size: 12, weight: .semibold))
                                Spacer(minLength: 0)
                                Text("\(rows.count) из \(allRows.count)")
                                    .font(.system(size: 10).monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .foregroundStyle(accent)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(client.isLoadingMoreLog)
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
            .sheet(item: $activeSheet) { item in
                switch item {
                case .details(let row):
                    V5LogDetailSheet(row: row)
                        .environmentObject(client)
                        .environmentObject(tools)
                        .environmentObject(theme)
                case .why(let domain):
                    WhyBlockedSheet(domain: domain)
                        .environmentObject(client)
                        .environmentObject(tools)
                        .environmentObject(theme)
                case .route(let domain):
                    DomainRouteSheet(domain: domain)
                        .environmentObject(client)
                        .environmentObject(tools)
                        .environmentObject(theme)
                case .devices:
                    V5LogDevicePickerSheet(deviceRaw: $deviceRaw,
                                           stats: deviceStats,
                                           totalEvents: everything.count)
                        .environmentObject(theme)
                }
            }
            .onChange(of: dateFilter) { _, _ in visibleLimit = 400 }
            .onChange(of: mergedSource) { _, _ in visibleLimit = 400 }
        }
    }

    // MARK: - Чипы дат

    /// «Все / Сегодня / Вчера» — тот же `LogDateFilter`, что в журнале Flint 4:
    /// в общей ленте этих чипов не было, и лента читалась как «одни сутки».
    private var dateChips: some View {
        HStack(spacing: 7) {
            ForEach(LogDateFilter.allCases) { filter in
                let active = dateFilter == filter
                Button {
                    Haptics.tap()
                    dateFilter = filter
                } label: {
                    Text(filter.title)
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .foregroundStyle(active ? accent : Color.secondary)
                        .glassPill(tint: accent, active: active)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Дата: \(filter.title)")
            }
            Spacer(minLength: 0)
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
                Text(counterText)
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
                activeSheet = .devices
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

    private var counterText: String {
        let total = allRows.count
        let shown = rows.count
        if shown < total { return "\(shown) из \(total) событий" }
        return "\(total) событий"
    }

    /// Чип источника: «Flint 4 N» и «NextDNS M» с числами. Тап фильтрует
    /// общую ленту, повторный тап по выбранному — снова оба источника.
    /// Так видно, откуда пришла запись, не открывая строку.
    private var sourceChips: some View {
        HStack(spacing: 6) {
            ForEach(V5MergedSource.allCases) { item in
                let active = mergedSource == item
                let count = sourceCount(item)
                let tint: Color = item == .nextdns ? .blue : (item == .all ? accent : .green)
                Button {
                    Haptics.tap()
                    mergedSource = active && item != .all ? .all : item
                } label: {
                    HStack(spacing: 4) {
                        if item == .nextdns {
                            Image(systemName: "globe")
                                .font(.system(size: 9, weight: .bold))
                        } else if item == .flint {
                            Image(systemName: "shield.lefthalf.filled")
                                .font(.system(size: 9, weight: .bold))
                        }
                        Text("\(item == .all ? "Оба" : item.title) \(count)")
                            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .foregroundStyle(active ? tint : Color.secondary)
                    .glassPill(tint: tint, active: active)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Источник \(item.title), \(count) записей")
            }
            Spacer(minLength: 0)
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
                if let rule = row.rule, !rule.isEmpty {
                    // Подсветка виновника: какой список и какое правило закрыли домен.
                    HStack(spacing: 3) {
                        Image(systemName: "hand.raised.fill")
                            .font(.system(size: 7.5, weight: .bold))
                        Text(rule)
                            .font(.system(size: 9))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.red.opacity(0.85))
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

/// Обёртка для домена: осталась адресом для листов «Почему так?».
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
                    if let rule = row.rule, !rule.isEmpty {
                        InfoRow(name: "Правило", value: rule, tint: .red)
                    }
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

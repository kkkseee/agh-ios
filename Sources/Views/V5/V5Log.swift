import SwiftUI

// MARK: - v5.0: вкладка «Журнал»
//
// Одна лента и переключатель источников. Внутри — те же журналы, что и раньше:
// `QueryLogView` (Flint 4) и `NextDNSLogView` (NextDNS) не переписаны и не
// урезаны, у каждого свои детали, фильтры и живой режим.

enum V5LogSource: String, CaseIterable, Identifiable {
    case all
    // v5.2.1: все устройства одной лентой — и домашние, и с улицы.
    case devices
    case flint
    case nextdns
    case wifi
    case street

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "Все"
        case .devices: return "Устройства"
        case .flint: return "Flint 4"
        case .nextdns: return "NextDNS"
        case .wifi: return "Wi-Fi"
        case .street: return "С улицы"
        }
    }

    var icon: String {
        switch self {
        case .all: return "square.stack.3d.up"
        case .devices: return "desktopcomputer"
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
    @AppStorage("v5_log_live") private var isLive = true
    @AppStorage("v5_log_query") private var mergedQuery = ""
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
                case .devices:
                    DevicesJournalV5View()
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
                Spacer(minLength: 4)

                // v5.2: живой режим и последнее обновление видны прямо в шапке
                // общей ленты. У остальных источников свои живые режимы и свои
                // кнопки обновления — там этот индикатор только путал бы.
                if source == .all {
                    Button {
                        Haptics.tap()
                        isLive.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(isLive ? Color.green : Color.secondary)
                                .frame(width: 7, height: 7)
                            Text(isLive ? "Live" : "Пауза")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .foregroundStyle(isLive ? Color.green : Color.secondary)
                        .glassPill(tint: isLive ? .green : .gray, active: isLive)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isLive
                                        ? "Живой режим включён, нажми, чтобы поставить на паузу"
                                        : "Живой режим на паузе, нажми, чтобы включить")
                }

                Button {
                    Haptics.tap()
                    Task { await refreshCurrent() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(accent)
                .accessibilityLabel("Обновить журнал")
            }
            .padding(.horizontal, 16)

            // Источники в одном ряду, с числом записей: видно, откуда лента
            // и сколько там строк, без переключения туда-обратно.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(V5LogSource.allCases) { item in
                        V5Chip(title: item.title,
                               icon: item.icon,
                               tint: tint(for: item),
                               active: source == item,
                               count: count(for: item)) {
                            withAnimation(.easeOut(duration: 0.15)) {
                                sourceRaw = item.rawValue
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
            }

            // Поиск общей ленты живёт в шапке: у «Flint 4» и «NextDNS» свои
            // поиски в навбарах их экранов, дублировать их не нужно.
            if source == .all {
                V5SearchField(placeholder: "Домен, устройство или IP",
                              text: $mergedQuery, tint: accent)
                    .padding(.horizontal, 16)
            }
        }
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    private func count(for item: V5LogSource) -> Int? {
        switch item {
        case .all:
            let total = client.queryLog.count + nextdns.logs.count
            return total > 0 ? total : nil
        case .devices:
            let total = V5JournalDevices.all(client: client, tools: tools).count
            return total > 0 ? total : nil
        case .flint:
            return client.queryLog.isEmpty ? nil : client.queryLog.count
        case .nextdns:
            return nextdns.logs.isEmpty ? nil : nextdns.logs.count
        case .wifi:
            guard let events = tools.wifiJournal?.events, !events.isEmpty else { return nil }
            return events.count
        case .street:
            return client.streetClients.isEmpty ? nil : client.streetClients.count
        }
    }

    private func tint(for item: V5LogSource) -> Color {
        switch item {
        case .all: return accent
        case .devices: return .teal
        case .flint: return .green
        case .nextdns: return .blue
        case .wifi: return .teal
        case .street: return .green
        }
    }

    private func refreshCurrent() async {
        switch source {
        case .all:
            await client.refreshQueryLogOnly()
            await nextdns.refreshLogsLive()
        case .devices:
            await client.refreshOnlineDevices()
            await client.loadStreetClients()
            if tools.devices.isEmpty { await tools.loadDevices() }
        case .flint:
            await client.refreshQueryLogOnly()
        case .nextdns:
            await nextdns.refreshLogsLive()
        case .wifi:
            await tools.loadWifiJournal(limit: 200)
        case .street:
            await client.loadStreetClients()
        }
    }
}

// MARK: - Смешанная лента «Все»

/// Один ответ DNS в карточке запроса: тип, значение и TTL.
struct V5LogAnswer: Identifiable {
    let type: String
    let value: String
    let ttl: Int?
    var id: String { "\(type)|\(value)|\(ttl ?? 0)" }
}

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
    // v5.2: полная карточка запроса и в общей ленте (не только в «Flint 4»).
    var qtype: String? = nil
    var proto: String? = nil
    var elapsed: String? = nil
    var upstream: String? = nil
    var cached: Bool? = nil
    var answers: [V5LogAnswer] = []
    var stamp: String? = nil
}

extension V5MergedRow {
    /// Строка общей ленты из запроса Flint 4. Одна на ленту, карточку запроса
    /// и личный журнал устройства — чтобы правило, протокол и «ответ за»
    /// выглядели одинаково везде.
    @MainActor
    static func flint(_ item: QueryLogItem, client: AGHClient) -> V5MergedRow {
        V5MergedRow(id: "agh|\(item.id)",
                    date: item.queryDate,
                    domain: item.question.name,
                    device: client.displayName(for: item),
                    ip: item.client,
                    blocked: item.isBlocked,
                    source: "Flint 4",
                    time: item.formattedTime,
                    rule: client.v5RuleLabel(for: item),
                    qtype: item.question.type,
                    proto: item.protocolLabel,
                    elapsed: item.elapsedMs,
                    upstream: item.upstream,
                    cached: item.cached,
                    answers: (item.answer ?? []).compactMap { a in
                        guard let value = a.value, !value.isEmpty else { return nil }
                        return V5LogAnswer(type: a.type ?? "A", value: value, ttl: a.ttl)
                    },
                    stamp: item.formattedStamp)
    }
}

extension AGHClient {
    /// «Имя списка · правило», которое закрыло домен: та же подпись, что
    /// в журнале Flint 4 и в общей ленте.
    func v5RuleLabel(for item: QueryLogItem) -> String? {
        guard item.isBlocked else { return nil }
        guard let rule = item.rules?.first else {
            return item.reason == "FilteredBlackList" ? "Чёрный список" : nil
        }
        var parts: [String] = []
        if let name = filterName(for: rule.filter_list_id) { parts.append(name) }
        if let text = rule.text, !text.isEmpty { parts.append(text) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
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
    /// v5.2.1: карточка устройства из строки запроса.
    case device(V5JournalDevice)

    var id: String {
        switch self {
        case .details(let row): return "details|\(row.id)"
        case .why(let domain): return "why|\(domain)"
        case .route(let domain): return "route|\(domain)"
        case .devices: return "devices"
        case .device(let device): return "device|\(device.id)"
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

    /// Поиск общей ленты живёт в шапке вкладки (`v5_log_query`), чтобы у журнала
    /// был один вход, а не два.
    @AppStorage("v5_log_query") private var search = ""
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
            out.append(V5MergedRow.flint(item, client: client))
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
                                   rule: nextdnsRuleLabel(for: item),
                                   proto: item.protocolName,
                                   stamp: item.formattedDateTime))
        }

        return out.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    /// Обе ленты с учётом выбранной даты — база для списка и счётчиков.
    private var allRows: [V5MergedRow] {
        dateFilter == .all ? everything : everything.filter { dateFilter.matches($0.date) }
    }

    /// «Имя списка · правило» для блокировки в Flint 4 — та же логика,
    /// что в `QueryLogView.ruleLabel` и в `V5MergedRow.flint`.
    private func ruleLabel(for item: QueryLogItem) -> String? {
        client.v5RuleLabel(for: item)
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
                    // v5.2: один ряд фильтров вместо трёх — события, дата и
                    // устройство прокручиваются по горизонтали.
                    filtersRow
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 2, leading: 12, bottom: 2, trailing: 12))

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
                        // v5.2.1: тап по строке — карточка запроса, тап по имени
                        // устройства внутри строки — карточка устройства.
                        mergedRow(row)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                Haptics.tap()
                                activeSheet = .details(row)
                            }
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
                }
            }
            .miniPlayerInset()
            .glassListBackground()
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Все источники")
            .navigationBarTitleDisplayMode(.inline)
            // Живой режим — теперь в шапке вкладки, рядом с названием «Журнал»:
            // один индикатор и один переключатель на весь журнал.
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
                    V5DomainRouteSheet(domain: domain)
                        .environmentObject(client)
                        .environmentObject(tools)
                        .environmentObject(theme)
                case .devices:
                    V5LogDevicePickerSheet(deviceRaw: $deviceRaw,
                                           stats: deviceStats,
                                           totalEvents: everything.count)
                        .environmentObject(theme)
                case .device(let device):
                    V5LogDeviceSheet(device: device)
                        .environmentObject(client)
                        .environmentObject(tools)
                        .environmentObject(theme)
                }
            }
            .onChange(of: dateFilter) { _, _ in visibleLimit = 400 }
            .onChange(of: mergedSource) { _, _ in visibleLimit = 400 }
        }
    }

    /// Один ряд фильтров вместо трёх: события, дата, устройство и источник записи
    /// прокручиваются по горизонтали — шапка журнала остаётся чистой.
    private var filtersRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                V5Chip(title: "Все события", icon: "square.stack.3d.up", tint: accent,
                       active: !onlyBlocked) {
                    onlyBlocked = false
                }
                V5Chip(title: "Только блокировки", icon: "hand.raised.fill", tint: .red,
                       active: onlyBlocked) {
                    onlyBlocked = true
                }

                Divider().frame(height: 16).opacity(0.35)

                ForEach(LogDateFilter.allCases) { filter in
                    V5Chip(title: filter.title, tint: .blue, active: dateFilter == filter) {
                        dateFilter = filter
                    }
                }

                Divider().frame(height: 16).opacity(0.35)

                V5Chip(title: selectedDevice ?? "Все устройства",
                       icon: selectedDevice == nil
                           ? "square.stack.3d.up"
                           : v5DeviceSymbol(selectedDevice ?? ""),
                       tint: accent,
                       active: selectedDevice != nil) {
                    activeSheet = .devices
                }

                Divider().frame(height: 16).opacity(0.35)

                // Фильтр источника записи — тот же, что был в build 42,
                // только переехал в общий ряд и получил числа.
                ForEach(V5MergedSource.allCases) { item in
                    V5Chip(title: item.title,
                           icon: item == .nextdns ? "globe"
                               : (item == .flint ? "shield.lefthalf.filled" : "square.stack.3d.up"),
                           tint: item.tint,
                           active: mergedSource == item,
                           count: sourceCount(item)) {
                        mergedSource = mergedSource == item && item != .all ? .all : item
                    }
                }
            }
            .padding(.vertical, 1)
        }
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
                    deviceButton(row)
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

    /// Имя устройства в строке — кнопка: тап открывает карточку устройства,
    /// а не карточку запроса (v5.2.1, прямое требование Fibeo).
    @ViewBuilder
    private func deviceButton(_ row: V5MergedRow) -> some View {
        if let ip = row.ip, !ip.isEmpty {
            Button {
                Haptics.tap()
                activeSheet = .device(V5JournalDevices.home(ip: ip,
                                                           name: row.device,
                                                           client: client,
                                                           tools: tools))
            } label: {
                HStack(spacing: 2) {
                    Text(row.device)
                        .font(.system(size: 10))
                        .lineLimit(1)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 7, weight: .bold))
                        .opacity(0.7)
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Устройство \(row.device), открыть карточку")
        } else {
            Text(row.device)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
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
    private var tracker: TrackerInfo? { TrackerLookup.find(row.domain) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    headCard
                    detailsCard
                    if !row.answers.isEmpty {
                        answersCard
                    }
                    if let tracker {
                        trackerCard(tracker)
                    }
                    actionsCard
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, 24)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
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

    // MARK: - Шапка

    private var headCard: some View {
        V5RequestHeadCard(domain: row.domain,
                          source: row.source,
                          stamp: row.stamp ?? row.time,
                          blocked: row.blocked,
                          rule: row.rule)
    }

    // MARK: - Детали

    /// Полная карточка, а не только домен и время: тип запроса, протокол,
    /// задержка, upstream, кэш и правило — то же, что показывает журнал Flint 4.
    private var detailsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "Детали ответа", icon: "doc.text.magnifyingglass", tint: accent)
            InfoRow(name: "Устройство", value: row.device)
            if let ip = row.ip, !ip.isEmpty {
                InfoRow(name: "IP", value: ip, mono: true)
            }
            InfoRow(name: "Источник", value: row.source)
            if let qtype = row.qtype, !qtype.isEmpty {
                InfoRow(name: "Тип записи", value: qtype, mono: true)
            }
            if let proto = row.proto, !proto.isEmpty {
                InfoRow(name: "Протокол", value: proto)
            }
            if let elapsed = elapsedText {
                InfoRow(name: "Ответ за", value: elapsed, mono: true)
            }
            if let upstream = row.upstream, !upstream.isEmpty {
                InfoRow(name: "Upstream", value: upstream, mono: true)
            }
            if let cached = row.cached {
                InfoRow(name: "Из кэша", value: cached ? "да" : "нет",
                        tint: cached ? .green : .secondary)
            }
            InfoRow(name: "Время", value: row.stamp ?? row.time)
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private var elapsedText: String? {
        guard let raw = row.elapsed, !raw.isEmpty else { return nil }
        guard let value = Double(raw) else { return raw }
        return String(format: "%.1f мс", value)
    }

    // MARK: - Ответы DNS

    private var answersCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                ToolSectionHeader(title: "Ответы", icon: "arrow.left.arrow.right", tint: .blue)
                Spacer(minLength: 4)
                Text("\(row.answers.count)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ForEach(row.answers) { answer in
                HStack(spacing: 6) {
                    Text(answer.type)
                        .font(.system(size: 8.5, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .foregroundStyle(.blue)
                        .background(Color.blue.opacity(0.14), in: Capsule())
                    Text(answer.value)
                        .font(.system(size: 11, design: .monospaced))
                        .lineLimit(1)
                        .textSelection(.enabled)
                    Spacer(minLength: 4)
                    if let ttl = answer.ttl {
                        Text("ttl \(ttl)")
                            .font(.system(size: 9).monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.vertical, 1)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: .blue, padding: 0)
    }

    // MARK: - Трекер

    private func trackerCard(_ info: TrackerInfo) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "Известный трекер", icon: "eye.trianglebadge.exclamationmark", tint: .orange)
            InfoRow(name: "Имя", value: info.name)
            InfoRow(name: "Категория", value: info.category, tint: .orange)
            InfoRow(name: "Источник", value: info.source)
        }
        .padding(12)
        .glassCard(corner: 18, tint: .orange, padding: 0)
    }

    // MARK: - Действия

    private var actionsCard: some View {
        VStack(spacing: 0) {
            V5RequestActionRow(icon: "hand.raised.fill", tint: .red,
                               title: "Заблокировать домен",
                               subtitle: "Правило в пользовательские правила AGH") {
                Haptics.warning()
                Task { await client.toggleBlockDomain(row.domain, block: true) }
                dismiss()
            }
            Divider().opacity(0.28).padding(.leading, 40)
            V5RequestActionRow(icon: "checkmark.shield.fill", tint: .green,
                               title: "Разрешить домен",
                               subtitle: "Белый список для всей домашней сети") {
                Haptics.select()
                Task { await client.toggleBlockDomain(row.domain, block: false) }
                dismiss()
            }
            if row.blocked {
                Divider().opacity(0.28).padding(.leading, 40)
                V5RequestActionRow(icon: "clock.badge.checkmark", tint: .orange,
                                   title: "Разрешить на 15 минут",
                                   subtitle: "Снимется само, домен вернётся в блок") {
                    Haptics.select()
                    Task { _ = await client.allowTemporarily(row.domain, minutes: 15) }
                    dismiss()
                }
            }
        }
        .glassCard(corner: 18, tint: accent, padding: 4)
    }
}

// MARK: - Общие карточки запроса (Flint 4 · Все · С улицы · устройство)

/// Верхняя плашка карточки запроса: иконка домена, домен, источник и время,
/// статус-пилюля и правило-виновник. Одна на все экраны — чтобы карточка
/// «С улицы» совпадала с Flint 4 в точности (эталон Fibeo, 11-12).
struct V5RequestHeadCard: View {
    let domain: String
    let source: String
    let stamp: String
    let blocked: Bool
    var rule: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 9) {
                DomainIconView(domain: domain, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(domain)
                        .font(.system(size: 13.5, weight: .bold, design: .monospaced))
                        .lineLimit(2)
                    Text("\(source) · \(stamp)")
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(blocked ? "Заблокирован" : "Разрешён")
                    .font(.system(size: 9.5, weight: .bold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .foregroundStyle(blocked ? Color.red : Color.green)
                    .background((blocked ? Color.red : Color.green).opacity(0.14),
                                in: Capsule())
            }

            if let rule, !rule.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "hand.raised.fill")
                        .font(.system(size: 8, weight: .bold))
                    Text(rule)
                        .font(.system(size: 9.5))
                        .lineLimit(2)
                }
                .foregroundStyle(.red.opacity(0.9))
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: blocked ? .red : .green, padding: 0)
    }
}

/// Строка действия карточки: иконка в цветном квадрате, название и подпись.
struct V5RequestActionRow: View {
    let icon: String
    let tint: Color
    let title: String
    let subtitle: String
    var trailing: String? = nil
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(tint.opacity(0.14))
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(tint)
                }
                .frame(width: 29, height: 29)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if let trailing, !trailing.isEmpty {
                    Text(trailing)
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

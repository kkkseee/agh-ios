import SwiftUI
import UIKit

// MARK: - v5.2.1: вкладка «Другое»
//
// Бывшие «Сеть» и «Ещё» — теперь одна четвёртая вкладка. Ничего не потеряно:
// все 43 пункта обеих вкладок на месте и разложены по пяти секциям:
//
//   1. Дом                  — клиенты, устройства, Wi-Fi, порты, полный «Роутер»
//   2. Фильтры и защита     — правила, блоклисты, перезаписи, разрешения, слепки, DNS-кэш
//   3. Снаружи и ПК         — улица, утечки, узлы, Tailscale, Пульт ПК, SSH
//   4. Диагностика и NextDNS — девять инструментов, четыре экрана NextDNS, бэкапы, события
//   5. Приложение           — оформление, уведомления, плитки, сбросы, подключение, о приложении
//
// Каждый пункт открывает тот же экран, что и раньше (`V5Sheet`): ничего не
// переписано и не урезано. Значения в строках те же, что были в «Сети» и «Ещё».

struct MoreV5View: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var nextdns: NextDNSClient
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @EnvironmentObject var route: RouteManager

    @State private var sheet: V5Sheet?
    @AppStorage("ui_v5") private var uiV5 = true
    @AppStorage("agh_faceid_lock") private var faceIDLock = false
    @AppStorage("v424_quick_tiles") private var quickTileIDs = "pcScreen,vless,leak,travel,logs"

    @State private var confirmCacheReset = false
    @State private var confirmStatsReset = false
    @State private var confirmIconCache = false
    @State private var confirmLogout = false
    /// Что только что скопировали: галочка на строке «Быстрого доступа».
    @State private var copiedLink: String?
    /// Экран, который просит открыть ссылка (`aghmanager://events`).
    @AppStorage("v5_pending_sheet") private var pendingSheet = ""
    /// 6.1: поиск сверху «Другое» по названию, подзаголовку/значению и ключевым словам.
    @State private var search = ""

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    /// «включён» / «0 МБ» — состояние службы Appleseum в строке «Дома».
    private var appleseumValue: String {
        guard let s = tools.appleseum else { return "" }
        if s.running == true { return "включён" }
        return "0 МБ"
    }

    /// v6.11: значение строки «Правила и списки» — число правил, если снимок
    /// `rules_all` уже загружен на экране правил (иначе пусто).
    private var clashRulesValue: String? {
        guard let count = tools.clashAllRules?.rules?.count, count > 0 else { return nil }
        return "\(count) правил"
    }

    var body: some View {
        NavigationStack {
            SmoothListHost(groups: moreGroups)
            .auroraNavigationBackground(accent: accent)
            .navigationTitle("Другое")
            .navigationBarTitleDisplayMode(.inline)
            .v5Sheets($sheet)
            // Ссылка `aghmanager://events` кладёт адрес экрана в UserDefaults:
            // здесь он превращается в открытую шторку.
            .onAppear { openPendingSheet() }
            .onChange(of: pendingSheet) { _, _ in openPendingSheet() }
            // Значения в строках — настоящие, без открытия экранов: тот же набор
            // тихих запросов, что был у «Сети», плюс число слепков у «Защиты».
            // v6.17: все 13 запросов идут параллельно (самое долгое — группы
            // OpenClash, до 25 с — больше не тормозит остальные цифры).
            .task {
                let client = self.client
                let tools = self.tools
                let needOnline = client.onlineDevices.isEmpty
                let needDevices = tools.devices.isEmpty
                let needTailscale = tools.tailscale == nil
                let needPC = tools.pc == nil
                let needSSD = tools.ssd == nil
                let needTraffic = tools.traffic == nil
                let needConnections = tools.connections.isEmpty
                let needMetrics = tools.metrics == nil
                let needDoctor = tools.doctor == nil
                let needSafety = tools.safetyList == nil
                let needAppleseum = tools.appleseum == nil
                let needExtensions = tools.extensionsMemory == nil
                let needGroups = tools.proxyGroups.isEmpty
                guard needOnline || needDevices || needTailscale || needPC || needSSD
                        || needTraffic || needConnections || needMetrics || needDoctor
                        || needSafety || needAppleseum || needExtensions || needGroups else { return }
                await withTaskGroup(of: Void.self) { group in
                    if needOnline { group.addTask { await client.refreshOnlineDevices() } }
                    if needDevices { group.addTask { await tools.loadDevices(silent: true) } }
                    if needTailscale { group.addTask { await tools.loadTailscale() } }
                    if needPC { group.addTask { await tools.loadPC(silent: true) } }
                    if needSSD { group.addTask { await tools.loadSSD() } }
                    if needTraffic { group.addTask { await tools.sampleTraffic(keepHistory: false) } }
                    if needConnections { group.addTask { await tools.loadConnections() } }
                    if needMetrics { group.addTask { await tools.loadMetricsHistory() } }
                    if needDoctor { group.addTask { await tools.loadDoctor() } }
                    if needSafety { group.addTask { _ = await tools.loadSafety(silent: true) } }
                    if needAppleseum { group.addTask { await tools.loadAppleseum() } }
                    if needExtensions { group.addTask { await tools.loadExtensions() } }
                    if needGroups { group.addTask { await tools.loadProxyGroups() } }
                }
            }
            // Пульт ПК живёт отдельным отчётом: 30 секунд — тот же ритм,
            // что у экрана ПК, чтобы «офлайн» не застывало на полчаса.
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 30_000_000_000)
                    if Task.isCancelled { break }
                    // v6.17: фоновый опрос без isLoadingPC и лишних перерисовок.
                    await tools.loadPC(silent: true)
                }
            }
            .alert("Сбросить DNS-кэш?", isPresented: $confirmCacheReset) {
                Button("Сбросить", role: .destructive) {
                    Haptics.success()
                    Task { await client.clearCache() }
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("AdGuard Home забудет закэшированные ответы и спросит их заново.")
            }
            .alert("Сбросить статистику?", isPresented: $confirmStatsReset) {
                Button("Сбросить", role: .destructive) {
                    Haptics.warning()
                    Task { await client.resetStatistics() }
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("AdGuard Home начнёт считать запросы и блокировки заново. Журнал запросов не удаляется.")
            }
            .alert("Сбросить кэш иконок?", isPresented: $confirmIconCache) {
                Button("Сбросить", role: .destructive) {
                    DomainIconStore.shared.clear()
                    Haptics.success()
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Иконки сайтов будут загружены заново при следующем показе журнала.")
            }
            .alert("Выйти и сбросить Keychain?", isPresented: $confirmLogout) {
                Button("Выйти", role: .destructive) {
                    Haptics.warning()
                    client.logout()
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Логин, пароль и адреса будут удалены с iPhone. Данные роутера и AdGuard Home останутся как есть.")
            }
        }
    }

    // MARK: - v6.39: «Другое» на нативном UIKit-списке (как «Журнал»)

    /// Вся вкладка — настоящий `UITableView` (`SmoothListHost`): каждая строка
    /// пункта — переиспользуемая ячейка, а стеклянная карточка секции рисуется
    /// частями (первая ячейка со скруглением сверху, последняя — снизу).
    private var moreGroups: [SmoothGroup] {
        var groups: [SmoothGroup] = []

        // Шапка: заголовок, поиск (строка с постоянной версией — не теряет
        // фокус и клавиатуру при фильтрации), подпись.
        var top: [SmoothRow] = []
        top.append(morePlainRow(id: "title", version: "more-title") { moreTitleRow })
        top.append(SmoothRow(id: "search", version: "more-search") {
            V5SearchField(placeholder: "Поиск по разделам и функциям",
                          text: $search,
                          tint: accent)
                .padding(.horizontal, 14)
        })
        if query.isEmpty {
            top.append(morePlainRow(id: "hint", version: "more-hint") { moreHintRow })
        }
        groups.append(SmoothGroup(id: "more.top", rows: top, spacing: 10, bottomSpacing: 10))

        // MARK: 1. Дом
        appendMoreSection(&groups, id: "home", title: "Дом", entries: homeEntries)
        // MARK: 2. Фильтры и защита
        appendMoreSection(&groups, id: "filters", title: "Фильтры и защита", entries: filtersEntries)
        // MARK: 3. Снаружи и ПК
        appendMoreSection(&groups, id: "outside", title: "Снаружи и ПК", entries: outsideEntries)
        // MARK: 4. Диагностика и NextDNS
        appendMoreSection(&groups, id: "diag", title: "Диагностика и NextDNS", entries: diagnosticsEntries)
        // MARK: 5. Приложение
        appendMoreSection(&groups, id: "app", title: "Приложение", entries: appEntries)
        // MARK: 6. Быстрый доступ
        appendMoreSection(&groups, id: "quick", title: "Быстрый доступ (Команды / LiveContainer)",
                          entries: quickEntries, note: quickAccessNote)

        if !query.isEmpty && !anyVisible {
            groups.append(SmoothGroup(id: "more.empty",
                                      rows: [morePlainRow(id: "empty", version: "more-empty|\(accent)") { moreEmptySearchRow }],
                                      spacing: 0))
        }
        if query.isEmpty {
            groups.append(SmoothGroup(id: "more.footer",
                                      rows: [SmoothRow(id: "footer", version: "more-footer") { moreFooterRow }],
                                      spacing: 0))
        }
        return groups
    }

    private func morePlainRow<Content: View>(id: String, version: String, @ViewBuilder content: @escaping () -> Content) -> SmoothRow {
        SmoothRow(id: id, version: version) {
            content().padding(.horizontal, 14)
        }
    }

    private func appendMoreSection(_ groups: inout [SmoothGroup],
                                   id: String,
                                   title: String,
                                   entries: [MoreEntry],
                                   note: String? = nil) {
        let visible = visibleEntries(title, entries)
        guard !visible.isEmpty else { return }
        groups.append(SmoothGroup(id: "more.\(id).head",
                                  rows: [morePlainRow(id: "header", version: "hdr|\(title)|\(accent)") { V5GroupHeader(title: title, tint: accent) }],
                                  spacing: 0,
                                  bottomSpacing: 6))
        var rows: [SmoothRow] = []
        for entry in visible {
            // v6.40: каждый пункт — чистая UIKit-ячейка (`NativeRowCell`), 0% SwiftUI.
            rows.append(entrySmoothRow(entry))
        }
        if let note {
            rows.append(SmoothRow(id: "note", version: "note|\(note)") { self.moreNoteRow(note) })
        }
        groups.append(SmoothGroup(id: "more.\(id).card",
                                  rows: rows,
                                  card: SmoothCardStyle(corner: 18, padding: 4, tint: nil,
                                                        horizontalInset: 14, topSpacing: 0,
                                                        bottomSpacing: 10, dividerLeading: 53),
                                  spacing: 0))
    }

    // MARK: - v6.40: пункты «Другого» — чистые UIKit-ячейки

    private func entrySmoothRow(_ entry: MoreEntry) -> SmoothRow {
        SmoothRow(id: entry.id, version: entryVersion(entry), native: nativeEntry(entry))
    }

    /// Дешёвая подпись содержимого пункта: всё, что влияет на его вид.
    /// Пока она та же — `UITableView` не пересоздаёт ячейку.
    private func entryVersion(_ entry: MoreEntry) -> String {
        var parts: [String] = [
            "e",
            entry.title,
            entry.subtitle,
            entry.value ?? "",
            entry.valueTint.map { "\($0)" } ?? "-",
            "\(entry.tint)",
            entry.kindSignature
        ]
        if case .copyLink = entry.kind { parts.append(copiedLink == entry.title ? "1" : "0") }
        return parts.joined(separator: "|")
    }

    private func nativeEntry(_ entry: MoreEntry) -> NativeRowConfig {
        switch entry.kind {
        case .action(let action):
            var cfg = NativeRowConfig(icon: entry.icon, iconTint: nativeColor(entry.tint), title: entry.title)
            cfg.subtitle = entry.subtitle
            cfg.value = entry.value
            cfg.valueTint = entry.valueTint.map { nativeColor($0) } ?? .secondaryLabel
            cfg.chevron = true
            cfg.onTap = {
                Haptics.tap()
                action()
            }
            return cfg
        case .toggle(let binding):
            var cfg = NativeRowConfig(icon: entry.icon, iconTint: nativeColor(entry.tint), title: entry.title)
            cfg.subtitle = entry.subtitle
            cfg.vPad = 8
            cfg.toggle = NativeRowToggle(isOn: binding.wrappedValue, tint: nativeColor(accent)) { newValue in
                binding.wrappedValue = newValue
            }
            return cfg
        case .copyLink(let link):
            var cfg = NativeRowConfig(icon: entry.icon, iconTint: nativeColor(accent), title: entry.title)
            cfg.subtitle = entry.subtitle
            cfg.subtitleSize = 9.5
            cfg.subtitleMonospaced = true
            cfg.vPad = 8
            cfg.trailingSpacing = 4
            let copied = copiedLink == entry.title
            cfg.accessoryIcon = copied ? "checkmark.circle.fill" : "doc.on.doc"
            cfg.accessoryIconTint = copied ? nativeColor(.green) : UIColor.secondaryLabel.withAlphaComponent(0.8)
            cfg.onTap = {
                UIPasteboard.general.string = link
                Haptics.success()
                copiedLink = entry.title
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
                    if copiedLink == entry.title { copiedLink = nil }
                }
            }
            return cfg
        case .info:
            var cfg = NativeRowConfig(icon: entry.icon, iconTint: .secondaryLabel, title: entry.title)
            cfg.subtitle = entry.subtitle
            return cfg
        }
    }

    private var moreTitleRow: some View {
        HStack(spacing: 8) {
            Text("Другое")
                .font(.system(size: 20, weight: .bold))
            Spacer(minLength: 0)
            RouteBadge()
        }
    }

    private var moreHintRow: some View {
        Text("Дом, фильтры, доступ снаружи, диагностика и настройки — в одном месте.")
            .font(.system(size: 10.5))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var moreEmptySearchRow: some View {
        VStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("Ничего не найдено")
                .font(.system(size: 13.5, weight: .semibold))
            Text("Попробуйте другое слово или очистите поиск.")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            Button {
                Haptics.tap()
                search = ""
            } label: {
                Text("Очистить поиск")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .glassPill(tint: accent)
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 10)
        .padding(.bottom, 26)
    }

    private var moreFooterRow: some View {
        Text("v5.2.2: «Сеть» и «Ещё» объединены в эту вкладку — все 43 пункта обеих на месте, плюс журнал Wi-Fi и журнал NextDNS из шапки «Журнала». Прежний таббар (Обзор, Журнал, Устройства, Управление) включается переключателем «Классический интерфейс».")
            .font(.system(size: 9.5))
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.top, 10)
    }

    @ViewBuilder
    private func moreNoteRow(_ note: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "info.circle")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(note)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    // MARK: - 6.1: поиск и строки «Другое»

    /// Слово запроса без регистра и лишних пробелов.
    private var query: String {
        search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Один пункт вкладки «Другое»: что показать, куда ведёт и по каким словам
    /// его находить. `keywords` — синонимы для поиска (английские названия,
    /// «wifi», «vpn», «кэш» и т. п.), которых нет в видимой строке.
    private struct MoreEntry: Identifiable {
        enum Kind {
            case action(() -> Void)
            case toggle(Binding<Bool>)
            case copyLink(String)
            case info
        }

        let id: String
        let icon: String
        let title: String
        var subtitle: String = ""
        var value: String? = nil
        var valueTint: Color? = nil
        var tint: Color = .secondary
        var keywords: String = ""
        let kind: Kind

        /// Подпись вида пункта для версии строки (включая состояние тумблера).
        var kindSignature: String {
            switch kind {
            case .toggle(let binding): return "t\(binding.wrappedValue)"
            case .copyLink: return "c"
            case .info: return "i"
            case .action: return "a"
            }
        }
    }

    /// Совпадает ли пункт с запросом: по названию, подзаголовку/значению,
    /// ключевым словам и названию раздела. Каждое слово запроса должно найтись.
    private func entryMatches(_ entry: MoreEntry, section: String) -> Bool {
        let q = query
        guard !q.isEmpty else { return true }
        let haystack = [section, entry.title, entry.subtitle, entry.value ?? "", entry.keywords]
            .joined(separator: " ")
            .lowercased()
        for token in q.split(whereSeparator: { $0.isWhitespace }) {
            if !haystack.contains(token) { return false }
        }
        return true
    }

    private func visibleEntries(_ title: String, _ entries: [MoreEntry]) -> [MoreEntry] {
        guard !query.isEmpty else { return entries }
        return entries.filter { entryMatches($0, section: title) }
    }

    /// Есть ли хоть один пункт под запрос — иначе покажем «Ничего не найдено».
    private var anyVisible: Bool {
        !visibleEntries("Дом", homeEntries).isEmpty
            || !visibleEntries("Фильтры и защита", filtersEntries).isEmpty
            || !visibleEntries("Снаружи и ПК", outsideEntries).isEmpty
            || !visibleEntries("Диагностика и NextDNS", diagnosticsEntries).isEmpty
            || !visibleEntries("Приложение", appEntries).isEmpty
            || !visibleEntries("Быстрый доступ (Команды / LiveContainer)", quickEntries).isEmpty
    }

    /// Секция с заголовком; пустая после фильтрации секция не рисуется вовсе.
    @ViewBuilder
    private func sectionView(_ title: String, _ entries: [MoreEntry], note: String? = nil) -> some View {
        let visible = visibleEntries(title, entries)
        if !visible.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                V5GroupHeader(title: title, tint: accent)
                LazyVStack(spacing: 0) {
                    ForEach(Array(visible.enumerated()), id: \.offset) { index, entry in
                        if index > 0 { divider }
                        entryRow(entry)
                    }
                    if let note {
                        divider
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "info.circle")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Text(note)
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                    }
                }
                .glassCard(corner: 18, padding: 4)
            }
        }
    }

    @ViewBuilder
    private func entryRow(_ entry: MoreEntry) -> some View {
        switch entry.kind {
        case .action(let action):
            V5HubRow(icon: entry.icon, title: entry.title, subtitle: entry.subtitle,
                     value: entry.value, valueTint: entry.valueTint, tint: entry.tint,
                     action: action)
        case .toggle(let binding):
            toggleRow(icon: entry.icon, title: entry.title, subtitle: entry.subtitle,
                      tint: entry.tint, binding: binding)
        case .copyLink(let link):
            quickLinkRow(icon: entry.icon, title: entry.title, subtitle: entry.subtitle, link: link)
        case .info:
            infoRow(icon: entry.icon, title: entry.title, subtitle: entry.subtitle)
        }
    }

    /// Строка с переключателем (Face ID, классический интерфейс).
    private func toggleRow(icon: String, title: String, subtitle: String,
                           tint: Color, binding: Binding<Bool>) -> some View {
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
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            Toggle("", isOn: binding)
                .labelsHidden()
                .tint(accent)
                .controlSize(.mini)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
    }

    /// Строка «О приложении» с версией и сборкой.
    private func infoRow(icon: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.secondary.opacity(0.14))
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .frame(width: 29, height: 29)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
    }

    // MARK: - Пункты по секциям

    private var homeEntries: [MoreEntry] {
        [
            MoreEntry(id: "home.locator", icon: "location.circle", title: "Локатор",
                      subtitle: "Круг семьи на карте: геозоны, чат и SOS",
                      value: locatorValue, valueTint: locatorTint, tint: .pink,
                      keywords: "локатор locator карта семья круг друзья где кто геозоны геозона owntracks sos check-in чат геопозиция координаты",
                      kind: .action({ sheet = .locator })),
            MoreEntry(id: "home.clients", icon: "desktopcomputer", title: "Клиенты AdGuard Home",
                      subtitle: "Кто спрашивает DNS: имена, пауза, журнал",
                      value: aghOnlineCount, valueTint: .green, tint: .blue,
                      keywords: "clients клиенты adguard home dns кто спрашивает имена пауза журнал",
                      kind: .action({ sheet = .clients })),
            MoreEntry(id: "home.devices", icon: "wifi.router", title: "Устройства роутера",
                      subtitle: "Кто в сети, скорость, QoS, пауза",
                      value: tools.devices.isEmpty ? nil : "\(tools.devices.count)",
                      tint: .blue,
                      keywords: "devices устройства роутера lan сеть скорость qos пауза online кто в сети",
                      kind: .action({ sheet = .routerDevices })),
            MoreEntry(id: "home.guest", icon: "wifi", title: "Wi-Fi и гость",
                      subtitle: "SSID, пароль, QR, таймер",
                      value: tools.guest?.enabled == true ? "включена" : nil,
                      valueTint: .teal, tint: .teal,
                      keywords: "wifi wi-fi гостевая сеть guest ssid пароль qr таймер",
                      kind: .action({ sheet = .guestWiFi })),
            MoreEntry(id: "home.tvRemote", icon: "appletv", title: "Пульт ТВ",
                      subtitle: "Apple TV 4K и LG C3: навигация, громкость, HDMI, приложения",
                      tint: .indigo,
                      keywords: "пульт тв tv remote apple tv appletv lg c3 webos телевизор громкость пауза hdmi приложения привязка pyatv bscpylgtv",
                      kind: .action({ sheet = .tvRemote })),
            MoreEntry(id: "home.wifiJournal", icon: "wifi.exclamationmark", title: "Журнал Wi-Fi",
                      subtitle: "Подключения, отключения и выбросы роутером",
                      value: wifiEventsValue, tint: .teal,
                      keywords: "wifi wi-fi журнал подключения отключения выбросы роутер",
                      kind: .action({ sheet = .wifiJournal })),
            MoreEntry(id: "home.networkExtras", icon: "cable.connector", title: "Порты и кабель",
                      subtitle: "Внешний IP, пинг, MAC, диск SSD",
                      value: pingStatus, valueTint: .green, tint: .orange,
                      keywords: "порты кабель ping пинг внешний ip mac ssd диск сеть",
                      kind: .action({ sheet = .networkExtras })),
            MoreEntry(id: "home.appleseum", icon: "shippingbox", title: "Appleseum",
                      subtitle: "Установка приложений с iPhone без App Store",
                      value: appleseumValue,
                      valueTint: tools.appleseum?.running == true ? .green : .secondary,
                      tint: .indigo,
                      keywords: "appleseum установка приложений ipa sideload app store служба",
                      kind: .action({ sheet = .appleseum })),
            // v6.16: «Расширения и память» — тумблеры дополнительных служб
            // роутера с понятным описанием и свободной RAM сверху.
            MoreEntry(id: "home.extensions", icon: "switch.2", title: "Расширения и память",
                      subtitle: "Тумблеры служб роутера: что выключится и сколько RAM освободится",
                      value: extensionsValue, valueTint: .green, tint: .mint,
                      keywords: "расширения память ram тумблеры службы сервисы выключить включить navidrome samba qbittorrent tv_remoted torrserver sftpgo radicale caddy authelia appleseum локатор vaultwarden медиасервер почта бот ключей",
                      kind: .action({ sheet = .extensions })),
            MoreEntry(id: "home.routerClassic", icon: "wifi.router.fill", title: "Полный экран «Роутер»",
                      subtitle: "Статус, OpenClash, Xray и торренты как раньше",
                      tint: accent,
                      keywords: "router роутер полный экран openclash xray торренты статус",
                      kind: .action({ sheet = .routerClassic })),
        ]
    }

    private var filtersEntries: [MoreEntry] {
        [
            MoreEntry(id: "filters.rules", icon: "slider.horizontal.3", title: "Фильтры и правила",
                      subtitle: "Списки, свои правила, корзина, DNS и кэш",
                      value: "\(client.enabledListRules)", tint: .green,
                      keywords: "фильтры правила списки корзина dns кэш filters rules блоклист",
                      kind: .action({ sheet = .filtersAndRules })),
            MoreEntry(id: "filters.blocklists", icon: "list.bullet.rectangle", title: "Каталог блоклистов",
                      subtitle: "Готовые списки в один тап",
                      tint: .green,
                      keywords: "каталог блоклистов blocklists готовые списки",
                      kind: .action({ sheet = .blocklists })),
            MoreEntry(id: "filters.rewrites", icon: "link", title: "DNS-перезаписи",
                      subtitle: "Свои адреса для принтера, NAS и умного дома",
                      tint: .indigo,
                      keywords: "dns перезаписи rewrites принтер nas умный дом адреса",
                      kind: .action({ sheet = .rewrites })),
            MoreEntry(id: "filters.tempAllow", icon: "clock.badge.checkmark", title: "Временные разрешения",
                      subtitle: client.tempRules.isEmpty
                          ? "Сейчас нет активных разрешений"
                          : "Домены, открытые на время",
                      value: "\(client.tempRules.count)",
                      valueTint: client.tempRules.isEmpty ? .secondary : .green,
                      tint: .green,
                      keywords: "временные разрешения temp allow белый список домены на время",
                      kind: .action({ sheet = .tempAllow })),
            MoreEntry(id: "filters.safety", icon: "clock.arrow.circlepath", title: "Слепки и восстановление",
                      subtitle: "Точки сохранения конфигов и откат в пару тов",
                      value: safetyValue, valueTint: .green, tint: .teal,
                      keywords: "слепки восстановление safety бэкап бэкапы откат сохранения конфигов",
                      kind: .action({ sheet = .safety })),
            MoreEntry(id: "filters.cacheReset", icon: "arrow.triangle.2.circlepath", title: "Сброс DNS-кэша",
                      subtitle: "AdGuard Home спросит ответы заново",
                      tint: .blue,
                      keywords: "сброс dns кэша cache clear перезапрос",
                      kind: .action({ confirmCacheReset = true })),
            MoreEntry(id: "filters.dohBench", icon: "bolt.horizontal.circle", title: "Тест скорости DoH",
                      subtitle: "Замер DNS-over-HTTPS и выбор серверов OpenClash",
                      tint: .orange,
                      keywords: "doh dns-over-https dns over https тест скорости серверы openclash замер пинг ping cloudflare google adguard quad9",
                      kind: .action({ sheet = .dohBench })),
        ]
    }

    private var outsideEntries: [MoreEntry] {
        [
            MoreEntry(id: "outside.cloudflare", icon: "globe", title: "Доступ с улицы",
                      subtitle: "Три входа, Cloudflare IP, ссылки VLESS",
                      value: streetValue, valueTint: streetTint, tint: .green,
                      keywords: "доступ с улицы cloudflare туннель tunnel vless ссылки входы снаружи",
                      kind: .action({ sheet = .cloudflare })),
            MoreEntry(id: "outside.leakTest", icon: "checkmark.shield", title: "Тест утечек",
                      subtitle: "DNS, WebRTC и адрес выхода прямо с iPhone",
                      tint: .orange,
                      keywords: "тест утечек утечки leak dns webrtc адрес выхода ip",
                      kind: .action({ sheet = .leakTest })),
            MoreEntry(id: "outside.services", icon: "square.stack.3d.up", title: "Узлы и маршруты",
                      subtitle: "OpenClash, Xray, правила, «почему так»",
                      value: tools.proxyGroups.isEmpty ? nil : "\(tools.proxyGroups.count) групп",
                      tint: .purple,
                      keywords: "узлы маршруты openclash xray правила маршрутизация proxy группы почему так",
                      kind: .action({ sheet = .services })),
            // v6.11: «Правила и списки» — отдельный экран рядом с «Узлами».
            MoreEntry(id: "outside.clashRules", icon: "list.bullet.rectangle", title: "Правила и списки",
                      subtitle: "Списки GitHub, все правила OpenClash и группы прокси",
                      value: clashRulesValue, tint: .purple,
                      keywords: "правила списки github rule-set ruleset openclash группы прокси маршруты в боевом порядке",
                      kind: .action({ sheet = .clashRules })),
            MoreEntry(id: "outside.tailscale", icon: "network", title: "Tailscale",
                      subtitle: "Узлы сети и одобрение устройств",
                      value: tailscaleValue, tint: .blue,
                      keywords: "tailscale vpn узлы сети одобрение устройств",
                      kind: .action({ sheet = .tailscale })),
            MoreEntry(id: "outside.pc", icon: "desktopcomputer", title: "Пульт ПК",
                      subtitle: "Питание, процессы, экран, буфер, агенты",
                      value: pcValue, valueTint: pcTint, tint: .cyan,
                      keywords: "пульт пк pc питание процессы экран буфер агенты компьютер",
                      kind: .action({ sheet = .pc })),
            MoreEntry(id: "outside.ssh", icon: "terminal", title: "SSH-терминал",
                      subtitle: "Прямой shell на роутере",
                      tint: .green,
                      keywords: "ssh терминал shell консоль роутер",
                      kind: .action({ sheet = .ssh })),
        ]
    }

    private var diagnosticsEntries: [MoreEntry] {
        [
            MoreEntry(id: "diag.diagnostics", icon: "stethoscope", title: "Диагностика",
                      subtitle: "Обновления, ошибки, события",
                      tint: .gray,
                      keywords: "диагностика diagnostics обновления ошибки события",
                      kind: .action({ sheet = .diagnostics })),
            MoreEntry(id: "diag.logs", icon: "text.alignleft", title: "Живые логи",
                      subtitle: "OpenClash, Xray, торренты и система",
                      tint: .purple,
                      keywords: "живые логи logs openclash xray торренты система log",
                      kind: .action({ sheet = .logs })),
            MoreEntry(id: "diag.radar", icon: "antenna.radiowaves.left.and.right", title: "Радар соединений",
                      subtitle: "Кто куда ходит прямо сейчас",
                      value: tools.connections.isEmpty ? nil : "\(tools.connections.count)",
                      tint: .purple,
                      keywords: "радар соединений connections соединения трафик кто куда ходит",
                      kind: .action({ sheet = .radar })),
            MoreEntry(id: "diag.speed", icon: "speedometer", title: "Скорость сети",
                      subtitle: "График и замер Wi-Fi",
                      tint: .mint,
                      keywords: "скорость сети speed speedtest график замер wifi",
                      kind: .action({ sheet = .speed })),
            MoreEntry(id: "diag.speedtest", icon: "arrow.up.arrow.down.circle", title: "Speedtest: РФ + VPN",
                      subtitle: "Два замера разом: напрямую и через OpenClash",
                      tint: .mint,
                      keywords: "speedtest спидтест скорость интернета замер впн vpn прямой рф зарубежный download upload пинг ping cloudflare selectel openclash",
                      kind: .action({ sheet = .speedtest })),
            MoreEntry(id: "diag.pkey", icon: "key.fill", title: "Ключи и CID",
                      subtitle: "PKeyMaster: CID по IID, проверка ключей, живые ленты",
                      tint: .yellow,
                      keywords: "ключи ключ cid iid pkeymaster office windows mak retail oem активация лицензия проверка ключа живая лента история cid",
                      kind: .action({ sheet = .pkey })),
            MoreEntry(id: "diag.browser", icon: "safari", title: "Браузер",
                      subtitle: "Встроенный: изолированные cookies, Desktop / Mobile UA, вкладки",
                      tint: .blue,
                      keywords: "браузер browser safari web сайт интернет вкладки cookies user-agent desktop mobile kichhoat24h антидетект",
                      kind: .action({ sheet = .browser })),
            MoreEntry(id: "diag.tempmail", icon: "envelope.badge", title: "Почта @kiski.loc.cc",
                      subtitle: "Ящики, входящие, коды подтверждения и скрытые",
                      tint: .blue,
                      keywords: "почта mail email kiski.loc.cc ящик temp mail mail.tm код otp подтверждение письма входящие скрыть",
                      kind: .action({ sheet = .tempMail })),
            MoreEntry(id: "diag.netcheck", icon: "shield.lefthalf.filled", title: "Проверка сети",
                      subtitle: "Сервисы и утечки",
                      tint: .orange,
                      keywords: "проверка сети netcheck сервисы утечки",
                      kind: .action({ sheet = .netcheck })),
            MoreEntry(id: "diag.ports", icon: "lock.open", title: "Открытые порты",
                      subtitle: "Аудит устройств в LAN",
                      tint: .red,
                      keywords: "открытые порты ports аудит устройств lan",
                      kind: .action({ sheet = .ports })),
            MoreEntry(id: "diag.metrics", icon: "chart.xyaxis.line", title: "Метрики 24 ч",
                      subtitle: "RAM, SSD, температура и CPU: мин/сред/макс",
                      value: metricsValue, tint: .pink,
                      keywords: "метрики 24 ч metrics ram ssd температура cpu график",
                      kind: .action({ sheet = .metrics24 })),
            MoreEntry(id: "diag.temp", icon: "thermometer.medium", title: "Температура 24 ч",
                      subtitle: "Роутер и ПК по датчикам, график",
                      tint: .pink,
                      keywords: "температура 24 ч temp роутер пк датчики график",
                      kind: .action({ sheet = .temp })),
            MoreEntry(id: "diag.siteFix", icon: "wrench.and.screwdriver", title: "Починить сайт",
                      subtitle: "Проверка домена: AGH, NextDNS, маршрут",
                      tint: .indigo,
                      keywords: "починить сайт site fix проверка домена agh nextdns маршрут",
                      kind: .action({ sheet = .siteFix })),
            MoreEntry(id: "diag.nextdns", icon: "globe", title: "NextDNS",
                      subtitle: "Профили, журнал, списки и импорт",
                      value: nextdns.profiles.isEmpty ? nil : "\(nextdns.profiles.count) профиля",
                      tint: .blue,
                      keywords: "nextdns профили журнал списки импорт dns",
                      kind: .action({ sheet = .nextdnsOverview })),
            MoreEntry(id: "diag.nextdnsLog", icon: "list.bullet.rectangle", title: "NextDNS · журнал",
                      subtitle: "Запросы профиля NextDNS, фильтры и Live",
                      value: nextdns.logs.isEmpty ? nil : "\(nextdns.logs.count)",
                      tint: .blue,
                      keywords: "nextdns журнал log запросы профиля фильтры live",
                      kind: .action({ sheet = .nextdnsLog })),
            MoreEntry(id: "diag.nextdnsLists", icon: "list.bullet.rectangle", title: "NextDNS · списки",
                      subtitle: "Свои и встроенные списки профиля",
                      tint: .blue,
                      keywords: "nextdns списки lists свои встроенные профиля",
                      kind: .action({ sheet = .nextdnsLists })),
            MoreEntry(id: "diag.nextdnsSettings", icon: "gearshape", title: "NextDNS · настройки",
                      subtitle: "Профиль, журнал, приватность",
                      tint: .blue,
                      keywords: "nextdns настройки settings профиль журнал приватность",
                      kind: .action({ sheet = .nextdnsSettings })),
            MoreEntry(id: "diag.nextdnsImport", icon: "square.and.arrow.down", title: "NextDNS · импорт из GitHub",
                      subtitle: "Список правил одной ссылкой",
                      tint: .indigo,
                      keywords: "nextdns импорт github ссылка список правил import",
                      kind: .action({ sheet = .nextdnsImport })),
            MoreEntry(id: "diag.backups", icon: "archivebox", title: "Бэкапы конфигов",
                      subtitle: "Один тап на архив роутера",
                      tint: .brown,
                      keywords: "бэкапы конфигов backups архив роутера",
                      kind: .action({ sheet = .backups })),
            MoreEntry(id: "diag.events", icon: "clock.arrow.circlepath", title: "События дома",
                      subtitle: "Что происходило с роутером и сетью",
                      tint: .orange,
                      keywords: "события дома events хронология роутер сеть",
                      kind: .action({ sheet = .events })),
        ]
    }

    private var appEntries: [MoreEntry] {
        var items: [MoreEntry] = [
            MoreEntry(id: "app.theme", icon: "paintbrush.fill", title: "Оформление",
                      subtitle: "Тема, акцент и свои цвета",
                      tint: .purple,
                      keywords: "оформление тема акцент цвета theme внешний вид",
                      kind: .action({ sheet = .theme })),
            MoreEntry(id: "app.notifications", icon: "bell", title: "Уведомления",
                      subtitle: "События дома, лимиты и температура",
                      tint: .orange,
                      keywords: "уведомления notifications пуши bark события лимиты температура",
                      kind: .action({ sheet = .notifications })),
            MoreEntry(id: "app.faceid", icon: "faceid", title: "Вход по Face ID",
                      subtitle: "Спрашивать лицо при запуске",
                      tint: .blue,
                      keywords: "вход face id faceid лицо биометрия при запуске блокировка",
                      kind: .toggle($faceIDLock)),
            MoreEntry(id: "app.quickTiles", icon: "bolt.fill", title: "Быстрые плитки",
                      subtitle: "До шести действий на «Доме»",
                      value: quickTilesValue, valueTint: .green, tint: .green,
                      keywords: "быстрые плитки quick tiles дом действия",
                      kind: .action({ sheet = .quickTiles })),
            MoreEntry(id: "app.security", icon: "lock.shield", title: "Безопасность и ключи",
                      subtitle: "X-AGH-Token и токен медиасервера в Keychain",
                      value: AGHTokenStore.shared.hasToken ? "ключ есть" : "без ключа",
                      valueTint: AGHTokenStore.shared.hasToken ? .green : .orange,
                      tint: .orange,
                      keywords: "безопасность токен ключ x-agh-token media_token keychain доступ аудит",
                      kind: .action({ sheet = .security })),
            MoreEntry(id: "app.connection", icon: "checkmark.shield.fill", title: "Flint 4 · AdGuard Home",
                      subtitle: client.config?.baseURL ?? "не подключён",
                      value: client.config == nil ? "войти" : "активен",
                      valueTint: client.config == nil ? .orange : .green,
                      tint: .green,
                      keywords: "flint 4 adguard home подключение сервер логин пароль connection",
                      kind: .action({
                          if client.config == nil {
                              sheet = .connection
                          } else {
                              sheet = .connectionHub
                          }
                      })),
        ]
        if client.config != nil {
            items.append(MoreEntry(id: "app.logout", icon: "rectangle.portrait.and.arrow.right",
                                   title: "Выйти и сбросить Keychain",
                                   subtitle: "Удалить сохранённые логин и адреса",
                                   valueTint: .red, tint: .red,
                                   keywords: "выйти сбросить keychain логин пароль адреса logout",
                                   kind: .action({ confirmLogout = true })))
        }
        items.append(contentsOf: [
            MoreEntry(id: "app.statsReset", icon: "chart.bar.xaxis", title: "Сбросить статистику AGH",
                      subtitle: "Счётчики запросов и блокировок с нуля",
                      tint: .orange,
                      keywords: "сбросить статистику agh счётчики запросов блокировок reset stats",
                      kind: .action({ confirmStatsReset = true })),
            MoreEntry(id: "app.iconCache", icon: "photo.on.rectangle.angled", title: "Сбросить кэш иконок",
                      subtitle: "Иконки сайтов загрузятся заново",
                      tint: .purple,
                      keywords: "сбросить кэш иконок icons кэш иконки сайтов",
                      kind: .action({ confirmIconCache = true })),
            MoreEntry(id: "app.classic", icon: "rectangle.on.rectangle", title: "Классический интерфейс",
                      subtitle: "Прежние вкладки: Обзор, Журнал, Устройства, Управление",
                      tint: .secondary,
                      keywords: "классический интерфейс classic прежние вкладки обзор журнал устройства управление ui_v5",
                      kind: .toggle(Binding(
                          get: { !uiV5 },
                          set: { classic in
                              Haptics.tap()
                              uiV5 = !classic
                          }
                      ))),
            MoreEntry(id: "app.about", icon: "info.circle", title: "AdGuard Home Manager",
                      subtitle: "v\(appVersion)",
                      tint: .secondary,
                      keywords: "о приложении about версия version сборка build",
                      kind: .info),
            MoreEntry(id: "app.parityMap", icon: "list.bullet.rectangle.portrait", title: "Карта переноса",
                      subtitle: "Все функции v4.2.4 и их новый адрес",
                      value: "\(ParityMapV5View.itemCount)", valueTint: accent, tint: accent,
                      keywords: "карта переноса parity map функции v4.2.4 адрес",
                      kind: .action({ sheet = .parityMap })),
        ])
        return items
    }

    private var quickEntries: [MoreEntry] {
        [
            MoreEntry(id: "quick.log", icon: "list.bullet.rectangle", title: "Журнал",
                      subtitle: "aghmanager://log", tint: accent,
                      keywords: "журнал log ссылка aghmanager команды livecontainer быстрый доступ",
                      kind: .copyLink(AGHDeepLink.liveContainerLink(to: "log"))),
            MoreEntry(id: "quick.media", icon: "play.circle", title: "Медиа",
                      subtitle: "aghmanager://media", tint: accent,
                      keywords: "медиа media ссылка aghmanager команды livecontainer быстрый доступ",
                      kind: .copyLink(AGHDeepLink.liveContainerLink(to: "media"))),
            MoreEntry(id: "quick.events", icon: "clock.arrow.circlepath", title: "События дома",
                      subtitle: "aghmanager://events · «Другое» и события", tint: accent,
                      keywords: "события дома events ссылка aghmanager команды livecontainer быстрый доступ",
                      kind: .copyLink(AGHDeepLink.liveContainerLink(to: "events"))),
            MoreEntry(id: "quick.cid", icon: "key.fill", title: "Ключи и CID · ввод IID",
                      subtitle: "aghmanager://cid · сразу вкладка CID", tint: accent,
                      keywords: "ключи cid iid pkey ссылка aghmanager команды livecontainer быстрый доступ",
                      kind: .copyLink(AGHDeepLink.liveContainerLink(to: "cid"))),
            MoreEntry(id: "quick.clipboard", icon: "doc.on.clipboard", title: "Буфер → файл",
                      subtitle: "aghmanager://clipboard · текст из буфера в просмотр", tint: accent,
                      keywords: "буфер обмена clipboard текст файл ссылка aghmanager команды livecontainer быстрый доступ shortcuts",
                      kind: .copyLink(AGHDeepLink.liveContainerLink(to: "clipboard"))),
        ]
    }

    private var quickAccessNote: String {
        "В «Командах»: действие «Открыть URL» и вставь скопированную ссылку. LiveContainer запустит приложение сразу на нужной вкладке. Папка приложения и контейнер подставляются в ссылку сами — копируй её из той копии, которую ставишь через LiveContainer."
    }

    private func quickLinkRow(icon: String, title: String, subtitle: String, link: String) -> some View {
        Button {
            UIPasteboard.general.string = link
            Haptics.success()
            copiedLink = title
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
                if copiedLink == title { copiedLink = nil }
            }
        } label: {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(accent.opacity(0.14))
                    Image(systemName: icon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(accent)
                }
                .frame(width: 29, height: 29)

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: copiedLink == title ? "checkmark.circle.fill" : "doc.on.doc")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(copiedLink == title ? Color.green : Color.secondary.opacity(0.8))
                    .frame(width: 24)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Открывает экран, которого ждёт ссылка: после перехода на «Другое»
    /// даём вкладке встать и только потом показываем шторку.
    private func openPendingSheet() {
        let raw = pendingSheet
        guard !raw.isEmpty else { return }
        pendingSheet = ""
        guard let target = V5Sheet(rawValue: raw) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            sheet = target
        }
    }

    // MARK: - Мелочи

    private var divider: some View {
        Divider().opacity(0.28).padding(.leading, 40)
    }

    private func group<Content: View>(_ title: String,
                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            V5GroupHeader(title: title, tint: accent)
            VStack(spacing: 0) { content() }
                .glassCard(corner: 18, padding: 4)
        }
    }

    /// Клиенты AdGuard Home, а не устройства роутера: раньше счётчик
    /// показывал `tools.devices`, то есть чужие числа под чужой подписью.
    private var aghOnlineCount: String? {
        let online = client.onlineDevices.count
        return online > 0 ? "\(online) онлайн" : nil
    }

    /// Сколько людей в круге Локатора и кто сейчас на связи — прямо в строке.
    private var locatorValue: String? {
        guard let members = tools.locatorState?.members, !members.isEmpty else { return nil }
        let online = members.filter { $0.connected == true }.count
        return online > 0 ? "\(online) из \(members.count) на связи" : "\(members.count)"
    }

    private var locatorTint: Color {
        guard let members = tools.locatorState?.members else { return .secondary }
        return members.contains { $0.connected == true } ? .green : .secondary
    }

    /// Сколько слепков знает роутер — видно прямо в строке, без открытия экрана.
    /// Ставится после первого открытия «Слепков»; nil — ещё не спрашивали.
    private var safetyValue: String? {
        guard let count = tools.safetyList?.count else { return nil }
        return count == 0 ? "нет" : "\(count)"
    }

    /// Сколько плиток выбрано — видно прямо в строке настройки.
    private var quickTilesValue: String? {
        let count = quickTileIDs
            .split(separator: ",")
            .map(String.init)
            .compactMap { QuickTileKind(rawValue: $0) }
            .count
        return "\(count) из 6"
    }

    private var pcValue: String? {
        guard let pc = tools.pc else { return nil }
        return pc.online == true ? "онлайн" : "офлайн"
    }

    private var pcTint: Color {
        guard let pc = tools.pc else { return .secondary }
        return pc.online == true ? .green : .secondary
    }

    /// v6.16: свободная RAM и число включённых расширений в строке «Другого».
    private var extensionsValue: String? {
        guard let mem = tools.extensionsMemory else { return nil }
        let on = tools.extensions.filter { $0.isOn }.count
        return "\(mem.availableMb ?? 0) МБ · \(on) вкл"
    }

    /// Жив ли туннель снаружи — по `proxy_doctor.cf`, а не по связи с роутером.
    private var streetValue: String? {
        if let cf = tools.doctor?.cf { return cf.ok == true ? "работает" : "не отвечает" }
        if tools.isLoadingDoctor { return "проверяю…" }
        return nil
    }

    private var streetTint: Color {
        guard let cf = tools.doctor?.cf else { return .secondary }
        return cf.ok == true ? .green : .orange
    }

    private var metricsValue: String? {
        guard let point = tools.metrics?.points?.last else { return nil }
        var parts: [String] = []
        if let ram = point.ramPct { parts.append(String(format: "RAM %.0f%%", ram)) }
        if let ssd = point.ssdFreeGb { parts.append(String(format: "%.0f ГБ", ssd)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var tailscaleValue: String? {
        guard let info = tools.tailscale else { return nil }
        return "\(info.online ?? 0)/\(info.total ?? 0)"
    }

    /// Сколько событий в журнале Wi-Fi знает роутер — до открытия экрана.
    private var wifiEventsValue: String? {
        guard let events = tools.wifiJournal?.events else { return nil }
        return events.isEmpty ? nil : "\(events.count)"
    }

    private var pingStatus: String? {
        guard !tools.pingItems.isEmpty else { return nil }
        let alive = tools.pingItems.filter { $0.alive == true }.count
        return "\(alive)/\(tools.pingItems.count)"
    }

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return "\(version) (\(build))"
    }
}

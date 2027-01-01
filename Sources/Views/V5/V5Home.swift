import SwiftUI
import Charts

// MARK: - v5.0: вкладка «Дом»
//
// Только статус и четыре главных действия. Всё остальное — в своих вкладках.
// Карточки «Роутер», «Режим отъезда» и «Авто-доктор» — те же, что были на «Обзоре»:
// они не переписаны, а просто стоят здесь.

struct HomeV5View: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @EnvironmentObject var route: RouteManager
    /// Память роутера берётся из `/cgi-bin/router_status` — того же источника,
    /// что использует классический «Роутер» («Свободно RAM»).
    @EnvironmentObject var router: RouterClient

    @State private var sheet: V5Sheet?
    @State private var showPauseChoices = false
    @State private var showCustomPause = false
    @State private var customPauseMinutes = "45"
    @State private var confirmCacheReset = false

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }
    private var protectionOn: Bool { client.status?.protection_enabled ?? false }

    var body: some View {
        Group {
            if client.config == nil {
                // Без входа в AdGuard Home «Дому» нечего показывать —
                // это тот же экран логина, что и раньше, без лишнего NavigationStack.
                LoginView()
            } else {
                homeNavigation
            }
        }
    }

    private var homeNavigation: some View {
        NavigationStack {
            content
            .auroraNavigationBackground(accent: accent)
            .navigationTitle("Дом")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    // v5.1: «Живые логи» вернулись на первый уровень — в v5.0
                    // кнопка v4.2.4 жила только внутри «Сети».
                    Button {
                        Haptics.tap()
                        sheet = .logs
                    } label: {
                        Image(systemName: "text.alignleft")
                    }
                    .accessibilityLabel("Живые логи")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Haptics.tap()
                        Task { await refresh() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .v5Sheets($sheet)
            .confirmationDialog("Пауза блокировки",
                                isPresented: $showPauseChoices,
                                titleVisibility: .visible) {
                Button("5 минут") { pause(minutes: 5) }
                Button("15 минут") { pause(minutes: 15) }
                Button("30 минут") { pause(minutes: 30) }
                Button("Своё время…") { customPauseMinutes = "45"; showCustomPause = true }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("AdGuard Home перестанет блокировать запросы на это время.")
            }
            .alert("Своё время паузы (минуты)", isPresented: $showCustomPause) {
                TextField("45", text: $customPauseMinutes)
                    .keyboardType(.numberPad)
                Button("Поставить паузу") {
                    let mins = max(1, Int(customPauseMinutes.trimmingCharacters(in: .whitespaces)) ?? 30)
                    pause(minutes: mins)
                }
                Button("Отмена", role: .cancel) {}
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
        }
    }

    // MARK: - Содержимое

    // MARK: - v6.39: «Дом» на нативном UIKit-списке (как «Журнал»)

    /// Каждая карточка «Дома» — строка нативного `UITableView`
    /// (`SmoothListHost`): ячейки переиспользуются, высоты кэшируются,
    /// прокрутка — системный `UIScrollView` на 120 Гц.
    ///
    /// v6.40: у каждой строки — реальная дешёвая `version` из тех данных,
    /// которые она показывает. Пока версия та же, `UITableView` не вызывает
    /// `UIHostingConfiguration` вообще (0 перерисовок на пустые тики `@Published`).
    /// Карточки-структуры (`V5RouterStatusCard`, `RouterHealthCard`,
    /// `TravelModeCard`, `ProxyDoctorCard`, `RouteBadge`) сами наблюдают
    /// окружение и обновляются внутри ячейки — им версия не нужна.
    private var homeGroups: [SmoothGroup] {
        var rows: [SmoothRow] = []
        if let err = client.lastError {
            rows.append(homeRow(id: "banner", version: "banner|\(err)") { banner(err) })
        }
        rows.append(homeRow(id: "title", version: "title") { titleRow })
        rows.append(homeRow(id: "hero", version: heroVersion) { heroCard })
        rows.append(homeRow(id: "quick", version: quickVersion) { quickGrid })
        rows.append(homeRow(id: "calm", version: calmVersion) { calmRow })
        rows.append(homeRow(id: "strip", version: stripVersion) { nowStrip })
        rows.append(homeRow(id: "now", version: nowCardVersion) { nowCard })
        // v5.1: статус роутера целиком (RAM, Swap, CPU, uptime, службы,
        // ПК и туннель) — тем же источником, что классический «Роутер».
        rows.append(homeRow(id: "routerStatus", version: "routerStatus") { V5RouterStatusCard { sheet = .routerClassic } })
        rows.append(homeRow(id: "health", version: "health") { RouterHealthCard() })
        rows.append(homeRow(id: "travel", version: "travel") { TravelModeCard() })
        rows.append(homeRow(id: "doctor", version: "doctor") { ProxyDoctorCard() })
        rows.append(homeRow(id: "stats", version: "stats|\(accent)") { allStatsButton })
        return [SmoothGroup(id: "home", rows: rows, spacing: 12, bottomSpacing: 22)]
    }

    private func homeRow<Content: View>(id: String, version: String, @ViewBuilder content: @escaping () -> Content) -> SmoothRow {
        SmoothRow(id: id, version: version) {
            content().padding(.horizontal, 14)
        }
    }

    // MARK: v6.40: дешёвые версии строк (что изменилось — то и перерисуется)

    private var heroVersion: String {
        let st = client.stats
        return [
            "hero",
            "\(st?.num_dns_queries ?? -1)",
            "\(st?.num_blocked_filtering ?? -1)",
            "\(client.status?.protection_enabled == true)",
            "\(client.status?.version ?? "")",
            "\(client.enabledListRules)",
            "\(client.pauseEnd?.timeIntervalSince1970 ?? 0)",
            "\(client.dnsInfo?.cache_enabled == true)",
            "\(client.dnsInfo?.cache_size ?? 0)",
            "\(accent)"
        ].joined(separator: "|")
    }

    private var quickVersion: String {
        var parts: [String] = ["quick", quickTileIDs, "\(accent)"]
        for tile in homeTiles {
            parts.append(tile.id)
            parts.append(tileTitle(tile))
            parts.append(tileCaption(tile))
        }
        return parts.joined(separator: "|")
    }

    private var calmVersion: String {
        "calm|\(tools.doctor?.badChecks24h ?? -1)|\(tools.doctor?.state ?? "")"
    }

    private var stripVersion: String {
        [
            "strip",
            "\(tools.routerHealth?.cpuTemp ?? -1)",
            routerCaption,
            "\(tools.ssd?.usedPct ?? -1)",
            "\(tools.ssd?.freeGb ?? -1)",
            streetValue,
            streetCaption,
            "\(streetTint)"
        ].joined(separator: "|")
    }

    private var nowCardVersion: String {
        let period = homeStatsPeriod
        guard client.homeStatsKey == period.rawValue, let stats = client.homeStats else {
            return "now|none|\(period.rawValue)|\(client.isLoadingHomeStats)|\(accent)"
        }
        let q = stats.dns_queries ?? []
        let b = stats.blocked_filtering ?? []
        let top = topBlockedForPeriod(stats).map { "\($0.0)=\($0.1)" }.joined(separator: ",")
        return "now|\(period.rawValue)|\(stats.num_dns_queries)|\(stats.num_blocked_filtering)|\(q.count)|\(q.reduce(0, +))|\(b.count)|\(b.reduce(0, +))|\(top)|\(accent)"
    }

    private var content: some View {
        SmoothListHost(groups: homeGroups)
        .refreshable { await refresh() }
        .task {
            // v6.17: независимые стартовые загрузки — параллельно.
            let client = self.client
            let tools = self.tools
            let router = self.router
            let needAll = client.status == nil
            let needDoctor = tools.doctor == nil
            let needTravel = tools.travel == nil
            let needRouter = router.status == nil
            let needPC = tools.pc == nil
            guard needAll || needDoctor || needTravel || needRouter || needPC else { return }
            await withTaskGroup(of: Void.self) { group in
                if needAll { group.addTask { await client.refreshAll() } }
                if needDoctor { group.addTask { await tools.loadDoctor() } }
                if needTravel { group.addTask { await tools.loadTravel() } }
                if needRouter { group.addTask { await router.loadStatus(silent: true) } }
                // Подпись плитки «Экран ПК» и строка туннеля не должны ждать,
                // пока пользователь сам откроет «Другое».
                if needPC { group.addTask { await tools.loadPC(silent: true) } }
            }
        }
        // Память роутера меняется медленно: раз в 20 секунд достаточно,
        // и это не тот же круг, что 4-секундный опрос «Дома».
        .task {
            let router = self.router
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                if Task.isCancelled { break }
                await router.loadStatus(silent: true)
            }
        }
        // v6.38: статистика карточки за выбранный период (24 ч / неделя / месяц / всё время).
        .task(id: homeStatsPeriodRaw) {
            await client.loadHomeStats(period: homeStatsPeriod)
        }
        .task(id: homeStatsPeriodRaw) {
            let client = self.client
            let period = homeStatsPeriod
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                if Task.isCancelled { break }
                await client.loadHomeStats(period: period)
            }
        }
    }

    private var titleRow: some View {
        HStack(spacing: 8) {
            Text("Flint 4")
                .font(.system(size: 20, weight: .bold))
                .lineLimit(1)
            Spacer(minLength: 0)
            RouteBadge()
        }
    }

    // MARK: - Шапка: кольцо, защита, пауза

    private var heroCard: some View {
        let stats = client.stats
        let total = max(1, stats?.num_dns_queries ?? 0)
        let blocked = stats?.num_blocked_filtering ?? 0
        let percent = stats == nil ? 0 : Double(blocked) / Double(total) * 100

        return VStack(spacing: 11) {
            HStack(alignment: .center, spacing: 13) {
                RingMeter(value: percent,
                          tint: percent >= 20 ? .green : accent,
                          lineWidth: 9,
                          size: 88,
                          caption: "блок")

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Image(systemName: protectionOn ? "checkmark.shield.fill" : "pause.circle.fill")
                            .font(.system(size: 11, weight: .semibold))
                        Text(protectionOn ? "Защита активна" : "Пауза блокировки")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(protectionOn ? Color.green : Color.orange)

                    Text("Заблокировано \(blocked) из \(stats?.num_dns_queries ?? 0)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Text("\(client.enabledListRules.formatted()) правил · AGH \(client.status?.version ?? "—")")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)

                    if !protectionOn, let end = client.pauseEnd {
                        // v6.40: 1-секундный тикер — только внутри маленькой
                        // изолированной вью: тикает она сама, а вся `V5Home`
                        // (и этот ряд) не пересобирается.
                        V5PauseCountdown(end: end)
                    }
                }

                Spacer(minLength: 0)

                if !protectionOn { resumeButton }
            }

            if protectionOn {
                HStack(spacing: 6) {
                    // Раньше здесь стояла жёсткая плитка «Пауза» с этим диалогом;
                    // теперь пауза живёт в шапке и раскрывает все варианты.
                    Button {
                        Haptics.tap()
                        showPauseChoices = true
                    } label: {
                        HStack(spacing: 2) {
                            Text("Пауза")
                                .font(.system(size: 10, weight: .medium))
                            Image(systemName: "chevron.down")
                                .font(.system(size: 6.5, weight: .bold))
                        }
                        .foregroundStyle(.secondary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Пауза блокировки: выбрать время")
                    pauseChip("5 мин", minutes: 5)
                    pauseChip("15", minutes: 15)
                    pauseChip("30", minutes: 30)
                    Button {
                        Haptics.tap()
                        customPauseMinutes = "45"
                        showCustomPause = true
                    } label: {
                        Text("Своё")
                            .font(.system(size: 10.5, weight: .semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4.5)
                            .foregroundStyle(.orange)
                            .glassPill(tint: .orange, active: false)
                    }
                    .buttonStyle(.plain)
                    Spacer(minLength: 0)
                }
            }

            Divider().opacity(0.3)

            HStack(spacing: 8) {
                Button {
                    Haptics.tap()
                    confirmCacheReset = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "trash").font(.system(size: 10, weight: .semibold))
                        Text("Сброс кэша").font(.system(size: 10.5, weight: .semibold))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .foregroundStyle(.blue)
                    .glassPill(tint: .blue, active: false)
                }
                .buttonStyle(.plain)

                HintedButton(title: "Обновить фильтры",
                             explain: "AdGuard Home перечитает все списки блокировок и скачает свежие версии с серверов. Это нужно, когда новые правила ещё не применились, и занимает несколько секунд.") {
                    Haptics.tap()
                    Task { await client.refreshFilters() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Фильтры").font(.system(size: 10.5, weight: .semibold))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .foregroundStyle(.purple)
                    .glassPill(tint: .purple, active: false)
                }
                .buttonStyle(.plain)

                Spacer(minLength: 0)

                if let dns = client.dnsInfo, dns.cache_enabled == true {
                    // `cache_size` — это настроенный лимит кэша, а не занятая память
                    // (в v5.0 подпись «кэш 4096 МБ» читалась как «занято 4 ГБ»).
                    Text("лимит кэша \((dns.cache_size ?? 0) / 1024 / 1024) МБ")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .glassCard(tint: accent)
    }

    private var resumeButton: some View {
        Button {
            Haptics.success()
            Task { await client.setProtection(enabled: true, durationMs: nil) }
        } label: {
            Text("Включить")
                .font(.system(size: 11, weight: .bold))
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .foregroundStyle(.green)
                .glassPill(tint: .green, active: true)
        }
        .buttonStyle(.plain)
    }

    private func pauseChip(_ title: String, minutes: Int) -> some View {
        Button {
            pause(minutes: minutes)
        } label: {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 4.5)
                .foregroundStyle(.orange)
                .glassPill(tint: .orange, active: false)
        }
        .buttonStyle(.plain)
    }

    private func pause(minutes: Int) {
        Haptics.warning()
        Task { await client.setProtection(enabled: false, durationMs: Int64(minutes) * 60_000) }
    }

    // MARK: - Быстрые плитки (v424_quick_tiles)

    /// Список плиток тот же, что настраивается в «Другое → Приложение → Быстрые плитки».
    /// В v5.0 грид был жёстким и настройка писала в пустоту — теперь «Дом» читает
    /// сохранённый список, как это делал `QuickTilesRow` в v4.2.4: до шести плиток,
    /// по порядку выбора. «Домен» и «Гость» стоят в гриде всегда: в v5.0 это были
    /// две из четырёх жёстких плиток, и терять их первый тап нельзя.
    @AppStorage("v424_quick_tiles") private var quickTileIDs = "pcScreen,vless,leak,travel,logs"
    /// v6.38: период карточки статистики на «Доме» (маленькая стрелочка → меню).
    @AppStorage("v5_home_stats_period") private var homeStatsPeriodRaw = HomeStatsPeriod.day24.rawValue

    private var homeStatsPeriod: HomeStatsPeriod {
        HomeStatsPeriod(rawValue: homeStatsPeriodRaw) ?? .day24
    }

    private var quickTiles: [QuickTileKind] {
        let list = quickTileIDs
            .split(separator: ",")
            .map(String.init)
            .compactMap { QuickTileKind(rawValue: $0) }
        return list.isEmpty ? [.pcScreen, .vless, .leak, .travel] : Array(list.prefix(6))
    }

    /// Плитка грида: выбор пользователя плюс два постоянных действия.
    private enum HomeTile: Identifiable {
        case quick(QuickTileKind)
        case domain
        case guest

        var id: String {
            switch self {
            case .quick(let kind): return kind.rawValue
            case .domain: return "domain"
            case .guest: return "guest"
            }
        }
    }

    private var homeTiles: [HomeTile] {
        quickTiles.map(HomeTile.quick) + [.domain, .guest]
    }

    private var quickGrid: some View {
        VStack(spacing: 7) {
            HStack(spacing: 6) {
                Text("Быстрый доступ")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Button {
                    Haptics.tap()
                    sheet = .quickTiles
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Настроить")
                            .font(.system(size: 9.5, weight: .semibold))
                    }
                    .foregroundStyle(accent)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Настроить быстрые плитки")
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 4),
                      spacing: 7) {
                ForEach(homeTiles) { tile in
                    quickTile(tile)
                }
            }
        }
    }

    private func quickTile(_ tile: HomeTile) -> some View {
        Button {
            Haptics.tap()
            run(tile)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Image(systemName: tileIcon(tile))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tileTint(tile))
                Text(tileTitle(tile))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(tileCaption(tile))
                    .font(.system(size: 8))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, minHeight: 58, alignment: .topLeading)
            .padding(8)
            .glassCard(corner: 14, tint: tileTint(tile), padding: 0)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(tileTitle(tile)), \(tileCaption(tile))")
    }

    private func tileIcon(_ tile: HomeTile) -> String {
        switch tile {
        case .quick(let kind): return kind.icon
        case .domain: return "nosign"
        case .guest: return "wifi"
        }
    }

    private func tileTitle(_ tile: HomeTile) -> String {
        switch tile {
        case .quick(let kind):
            switch kind {
            case .pcScreen: return "Экран ПК"
            case .vless: return "VLESS"
            case .leak: return "Утечки"
            case .travel: return "Отъезд"
            case .logs: return "Логи"
            case .sleep: return "Сон"
            case .doctor: return "Доктор"
            case .torrents: return "Торренты"
            }
        case .domain: return "Домен"
        case .guest: return "Гость"
        }
    }

    private func tileTint(_ tile: HomeTile) -> Color {
        switch tile {
        case .quick(let kind):
            switch kind.tint {
            case "blue": return .blue
            case "purple": return .purple
            case "orange": return .orange
            case "teal": return .teal
            case "gray": return .secondary
            case "indigo": return .indigo
            case "green": return .green
            case "cyan": return .cyan
            default: return accent
            }
        case .domain: return .red
        case .guest: return .teal
        }
    }

    /// В подписи — только то, что известно: «…», пока данные не пришли,
    /// и «офлайн» только когда роутер реально ответил, что ПК не на связи.
    private func tileCaption(_ tile: HomeTile) -> String {
        switch tile {
        case .domain:
            return "блок / разрешить"
        case .guest:
            return guestCaption
        case .quick(let kind):
            switch kind {
            case .pcScreen:
                guard let pc = tools.pc else { return "…" }
                return pc.online == true ? "онлайн" : "офлайн"
            case .vless:
                return "ссылки и IP"
            case .leak:
                return "тест с iPhone"
            case .travel:
                guard let travel = tools.travel else { return "…" }
                return travel.enabled == true ? "включён" : "выключен"
            case .logs:
                return "OpenClash, Xray"
            case .sleep:
                return "остановить звук"
            case .doctor:
                guard let state = tools.doctor?.state else { return "…" }
                let ok = state.lowercased() == "ok" || state.lowercased() == "healthy"
                return ok ? "всё чисто" : "есть замечания"
            case .torrents:
                return "qBittorrent"
            }
        }
    }

    private func run(_ tile: HomeTile) {
        switch tile {
        case .domain: sheet = .addDomain
        case .guest: sheet = .guestWiFi
        case .quick(let kind):
            switch kind {
            case .pcScreen: sheet = .pc
            case .vless: sheet = .cloudflare
            case .leak: sheet = .leakTest
            case .travel: sheet = .travelCard
            case .logs: sheet = .logs
            case .sleep: sheet = .sleep
            case .doctor: sheet = .doctorCard
            case .torrents: sheet = .downloads
            }
        }
    }

    private var guestCaption: String {
        guard let guest = tools.guest else { return "QR и таймер" }
        if guest.enabled == true { return "включена" }
        return "QR и таймер"
    }

    // MARK: - «Всё спокойно»

    private var calmRow: some View {
        let bad = (tools.doctor?.badChecks24h ?? 0) > 0
        let doctorState = (tools.doctor?.state ?? "").lowercased()
        let ok = !bad && (doctorState.isEmpty || doctorState == "ok" || doctorState == "healthy")
        return HStack(spacing: 7) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(ok ? Color.green : Color.orange)
            Text(ok ? "Всё спокойно" : "Есть замечания")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(ok ? Color.green : Color.orange)
            Spacer(minLength: 4)
            Text(ok ? "доктор молчит" : "открой «Авто-доктор»")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .glassCard(corner: 14, tint: ok ? .green : .orange, padding: 0)
    }

    // MARK: - Полоса «сейчас»

    private var nowStrip: some View {
        HStack(spacing: 6) {
            V5MiniTile(icon: "router",
                       title: "Роутер",
                       value: tools.routerHealth?.cpuTemp.map { String(format: "%.0f °C", $0) } ?? "—",
                       caption: routerCaption,
                       tint: tempTint(tools.routerHealth?.cpuTemp),
                       action: { sheet = .routerClassic })

            V5MiniTile(icon: "externaldrive.fill",
                       title: "SSD",
                       value: tools.ssd?.usedPct.map { String(format: "%.0f%%", $0) } ?? "—",
                       caption: tools.ssd?.freeGb.map { String(format: "%.0f ГБ свободно", $0) } ?? "нет данных",
                       tint: .indigo,
                       action: { sheet = .files })

            // v5.1: «С улицы» — это про туннель Cloudflare, а не про связь iPhone
            // с роутером. Значение берётся из `proxy_doctor.cf` (жив ли туннель,
            // миллисекунды, число соединений), а «нет связи с роутером» пишется
            // только когда роутер правда не ответил.
            V5MiniTile(icon: "globe",
                       title: "С улицы",
                       value: streetValue,
                       caption: streetCaption,
                       tint: streetTint,
                       action: { sheet = .cloudflare })
        }
    }

    // Память роутера (МБ и %) с порогами 500/300 теперь живёт в карточке
    // «Роутер» ниже — в плитке и в карточке одни и те же данные были дважды.

    /// Состояние внешнего входа, а не маршрута до роутера.
    /// Порядок честный: `proxy_doctor.cf` → «проверяю…» → «нет данных» → «нет связи».
    private var streetValue: String {
        if let cf = tools.doctor?.cf {
            return cf.ok == true ? "Туннель жив" : "Туннель лёг"
        }
        if tools.isLoadingDoctor { return "проверяю…" }
        if router.status != nil { return "нет данных" }
        if route.reachable == false { return "нет связи с роутером" }
        return "проверяю…"
    }

    private var streetCaption: String {
        if let cf = tools.doctor?.cf {
            guard cf.ok == true else {
                let reason = (cf.error ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                return reason.isEmpty ? "вход не отвечает" : reason
            }
            var parts: [String] = []
            if let ms = cf.ms { parts.append("\(ms) мс") }
            if let conn = cf.connections, !conn.isEmpty { parts.append("\(conn) соед.") }
            return parts.isEmpty ? "вход работает" : parts.joined(separator: " · ")
        }
        if tools.isLoadingDoctor { return "спрашиваю доктор" }
        if router.status != nil { return "доктор молчит" }
        return route.title
    }

    private var streetTint: Color {
        guard let cf = tools.doctor?.cf else { return .secondary }
        return cf.ok == true ? .green : .orange
    }

    private var routerCaption: String {
        guard let point = tools.metrics?.points?.last else {
            return tools.routerHealth?.cpuTemp == nil ? "нет датчика" : "Flint 4"
        }
        var parts: [String] = []
        if let cpu = point.cpuPct { parts.append(String(format: "CPU %.0f%%", cpu)) }
        if let ram = point.ramPct { parts.append(String(format: "RAM %.0f%%", ram)) }
        return parts.isEmpty ? "Flint 4" : parts.joined(separator: " · ")
    }

    private func tempTint(_ value: Double?) -> Color {
        guard let value else { return .secondary }
        if value >= 80 { return .red }
        if value >= 70 { return .orange }
        return .green
    }

    // MARK: - Статистика за период (меню: 24 часа / неделя / месяц / всё время)

    /// v6.38: раньше карточка с заголовком «За 24 часа» показывала сумму за 30 дней
    /// хранения AGH (потому что `/control/stats` без `recent` отдаёт весь интервал).
    /// Теперь заголовок — меню со стрелочкой, а цифры/график/топ-3 приходят ровно за
    /// выбранный период (`/control/stats?recent=<ms>`).
    private var nowCard: some View {
        let period = homeStatsPeriod
        let stats = client.homeStatsKey == period.rawValue ? client.homeStats : nil
        let queries = stats?.dns_queries ?? []
        let blocked = stats?.blocked_filtering ?? []
        let total = stats?.num_dns_queries ?? 0
        let blockCount = stats?.num_blocked_filtering ?? 0
        let top = topBlockedForPeriod(stats)

        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 4) {
                Menu {
                    ForEach(HomeStatsPeriod.allCases) { item in
                        Button {
                            Haptics.tap()
                            homeStatsPeriodRaw = item.rawValue
                        } label: {
                            if item == period {
                                Label(item.title, systemImage: "checkmark")
                            } else {
                                Text(item.title)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text(period.title)
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(.primary)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .heavy))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Период статистики: \(period.title). Нажми, чтобы выбрать")

                Spacer(minLength: 4)

                if client.isLoadingHomeStats && stats == nil {
                    ProgressView().controlSize(.small)
                } else {
                    Text("\(total.formatted()) запросов · \(blockCount.formatted()) блок")
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }

            if stats == nil {
                Text(client.isLoadingHomeStats ? "Считаю за период…" : "Статистика появится после первых запросов.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
            } else {
                if queries.isEmpty && blocked.isEmpty {
                    Text("Статистика появится после первых запросов.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                } else {
                    Chart {
                        ForEach(Array(queries.enumerated()), id: \.offset) { idx, value in
                            AreaMark(x: .value("Точка", idx), y: .value("Запросы", value))
                                .foregroundStyle(.blue.opacity(0.18))
                            LineMark(x: .value("Точка", idx), y: .value("Запросы", value),
                                     series: .value("Серия", "Всего"))
                                .foregroundStyle(.blue)
                        }
                        ForEach(Array(blocked.enumerated()), id: \.offset) { idx, value in
                            LineMark(x: .value("Точка", idx), y: .value("Блок", value),
                                     series: .value("Серия", "Блок"))
                                .foregroundStyle(.red)
                        }
                    }
                    .chartXAxis(.hidden)
                    .chartYAxis(.hidden)
                    .frame(height: 58)
                }

                if !top.isEmpty {
                    VStack(spacing: 5) {
                        ForEach(top, id: \.0) { name, count in
                            HStack(spacing: 6) {
                                DomainIconView(domain: name, size: 15)
                                Text(name)
                                    .font(.system(size: 10.5))
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Text("\(count.formatted())")
                                    .font(.system(size: 10.5, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(.red)
                            }
                        }
                    }
                }
            }

            Text(period.note)
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)

            Button {
                Haptics.tap()
                sheet = .stats
            } label: {
                HStack(spacing: 5) {
                    Text("Вся статистика")
                        .font(.system(size: 11.5, weight: .semibold))
                    Image(systemName: "arrow.right")
                        .font(.system(size: 9.5, weight: .bold))
                }
                .foregroundStyle(accent)
                .padding(.vertical, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .glassCard(tint: .blue)
    }

    private func topBlockedForPeriod(_ stats: AGHStats?) -> [(String, Int)] {
        (stats?.top_blocked_domains ?? []).prefix(3).compactMap { dict in
            guard let key = dict.keys.first, let value = dict[key] else { return nil }
            return (key, value)
        }
    }

    private var allStatsButton: some View {
        Button {
            Haptics.tap()
            sheet = .stats
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chart.bar.xaxis")
                    .font(.system(size: 12, weight: .semibold))
                Text("Вся статистика и топы")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .glassCard(corner: 16, tint: accent, padding: 0)
    }

    private func banner(_ text: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "exclamationmark.triangle.fill")
            Text(text).font(.system(size: 10.5)).lineLimit(2)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.red)
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .glassCard(corner: 13, tint: .red, padding: 0)
    }

    // MARK: - Данные

    private func refresh() async {
        // v6.17: девять независимых обновлений — параллельно.
        let client = self.client
        let tools = self.tools
        let router = self.router
        let period = homeStatsPeriod
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await client.refreshAll() }
            group.addTask { await client.loadHomeStats(period: period, force: true) }
            group.addTask { await router.loadStatus(silent: true) }
            group.addTask { await tools.loadRouterHealth() }
            group.addTask { await tools.loadTravel() }
            group.addTask { await tools.loadDoctor() }
            group.addTask { await tools.loadMetricsHistory() }
            group.addTask { await tools.loadSysInfo() }
            group.addTask { await tools.loadSSD() }
            group.addTask { await tools.loadGuest() }
        }
    }
}

/// v6.40: обратный отсчёт паузы блокировки. Свой `TimelineView(.periodic(by: 1))`
/// живёт только здесь — внутри одной маленькой строки и только пока пауза активна.
private struct V5PauseCountdown: View {
    let end: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Text("вернётся через \(Self.remaining(until: end, now: context.date))")
                .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.orange)
        }
    }

    static func remaining(until end: Date, now: Date) -> String {
        let left = max(0, Int(end.timeIntervalSince(now)))
        let h = left / 3600
        let m = (left % 3600) / 60
        let s = left % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }
}

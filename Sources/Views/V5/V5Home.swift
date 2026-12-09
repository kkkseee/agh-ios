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
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Дом")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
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

    private var content: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let err = client.lastError {
                    banner(err)
                }

                titleRow
                heroCard
                quickGrid
                calmRow
                nowStrip
                nowCard

                RouterHealthCard()
                TravelModeCard()
                ProxyDoctorCard()

                allStatsButton
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 22)
        }
        .miniPlayerInset()
        .refreshable { await refresh() }
        .task {
            if client.status == nil { await client.refreshAll() }
            if tools.doctor == nil { await tools.loadDoctor() }
            if tools.travel == nil { await tools.loadTravel() }
            if router.status == nil { await router.loadStatus() }
        }
        // Память роутера меняется медленно: раз в 20 секунд достаточно,
        // и это не тот же круг, что 4-секундный опрос «Дома».
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                if Task.isCancelled { break }
                await router.loadStatus()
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
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text("вернётся через \(remaining(until: end, now: context.date))")
                                .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(.orange)
                        }
                    }
                }

                Spacer(minLength: 0)

                if !protectionOn { resumeButton }
            }

            if protectionOn {
                HStack(spacing: 6) {
                    Text("Пауза")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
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
                    Text("кэш \((dns.cache_size ?? 0) / 1024 / 1024) МБ")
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

    private func remaining(until end: Date, now: Date) -> String {
        let left = max(0, Int(end.timeIntervalSince(now)))
        let h = left / 3600
        let m = (left % 3600) / 60
        let s = left % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }

    // MARK: - Четыре плитки

    private var quickGrid: some View {
        HStack(spacing: 8) {
            quickTile(title: "Пауза", caption: "5–30 минут", icon: "pause.fill", tint: .orange) {
                if protectionOn { showPauseChoices = true } else { pause(minutes: 15) }
            }
            quickTile(title: "Домен", caption: "блок / разрешить", icon: "nosign", tint: .red) {
                sheet = .addDomain
            }
            quickTile(title: "Гость", caption: guestCaption, icon: "wifi", tint: .teal) {
                sheet = .guestWiFi
            }
            quickTile(title: "С улицы", caption: route.reachable == true ? "работает" : "ссылки и IP",
                     icon: "globe", tint: .blue) {
                sheet = .cloudflare
            }
        }
    }

    private func quickTile(title: String, caption: String, icon: String,
                           tint: Color, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(caption)
                    .font(.system(size: 8.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, minHeight: 62, alignment: .topLeading)
            .padding(9)
            .glassCard(corner: 15, tint: tint, padding: 0)
        }
        .buttonStyle(.plain)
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

            // v5.0.2: память роутера рядом с температурой и SSD — чтобы запас
            // памяти был виден там, где на него смотрят. Пороги те же: 500 / 300 МБ.
            V5MiniTile(icon: "memorychip",
                       title: "RAM",
                       value: ramValue,
                       caption: ramCaption,
                       tint: ramTint,
                       action: { sheet = .routerClassic })

            V5MiniTile(icon: "externaldrive.fill",
                       title: "SSD",
                       value: tools.ssd?.usedPct.map { String(format: "%.0f%%", $0) } ?? "—",
                       caption: tools.ssd?.freeGb.map { String(format: "%.0f ГБ свободно", $0) } ?? "нет данных",
                       tint: .indigo,
                       action: { sheet = .files })

            V5MiniTile(icon: "globe",
                       title: "С улицы",
                       value: route.reachable == true ? "Работает" : "Нет связи",
                       caption: route.title,
                       tint: route.reachable == true ? .green : .orange,
                       action: { sheet = .cloudflare })
        }
    }

    /// Свободная память роутера: «412 МБ» и процент в подписи.
    private var ramValue: String {
        guard let mb = router.status?.mem?.available_mb else { return "—" }
        return String(format: "%.0f МБ", mb)
    }

    private var ramCaption: String {
        let mem = router.status?.mem
        guard let mb = mem?.available_mb else { return "свободно" }
        if let total = mem?.total_mb, total > 0 {
            return String(format: "свободно %.0f%%", mb / total * 100)
        }
        return "свободно"
    }

    /// ≥500 МБ — зелёный, 300–500 — жёлтый, <300 — красный.
    private var ramTint: Color {
        guard let mb = router.status?.mem?.available_mb else { return .secondary }
        if mb >= 500 { return .green }
        if mb >= 300 { return .yellow }
        return .red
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

    // MARK: - «За сутки» со ссылкой на полную статистику

    private var nowCard: some View {
        let queries = client.stats?.dns_queries ?? []
        let blocked = client.stats?.blocked_filtering ?? []
        let top = topBlocked

        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("За сутки")
                    .font(.system(size: 12.5, weight: .bold))
                Spacer(minLength: 4)
                Text("\(client.stats?.num_dns_queries ?? 0) запросов")
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if queries.isEmpty && blocked.isEmpty {
                Text("Статистика появится после первых запросов.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            } else {
                Chart {
                    ForEach(Array(queries.enumerated()), id: \.offset) { idx, value in
                        AreaMark(x: .value("Час", idx), y: .value("Запросы", value))
                            .foregroundStyle(.blue.opacity(0.18))
                        LineMark(x: .value("Час", idx), y: .value("Запросы", value),
                                 series: .value("Серия", "Всего"))
                            .foregroundStyle(.blue)
                    }
                    ForEach(Array(blocked.enumerated()), id: \.offset) { idx, value in
                        LineMark(x: .value("Час", idx), y: .value("Блок", value),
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
                            Text("\(count)")
                                .font(.system(size: 10.5, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(.red)
                        }
                    }
                }
            }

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

    private var topBlocked: [(String, Int)] {
        (client.stats?.top_blocked_domains ?? []).prefix(3).compactMap { dict in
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
        await client.refreshAll()
        await router.loadStatus()
        await tools.loadRouterHealth()
        await tools.loadTravel()
        await tools.loadDoctor()
        await tools.loadMetricsHistory()
        await tools.loadSysInfo()
        await tools.loadSSD()
        await tools.loadGuest()
    }
}

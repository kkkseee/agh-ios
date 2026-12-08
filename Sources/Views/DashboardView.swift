import SwiftUI
import Charts

struct DashboardView: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @EnvironmentObject var router: RouterClient
    @State private var showCustomPause = false
    @State private var customPauseMinutes = "45"
    @State private var confirmCacheReset = false

    // v4.2.4: что открыто из быстрых плиток
    @State private var sheet: QuickSheet?
    @State private var showLogs = false

    private enum QuickSheet: String, Identifiable {
        case vless, leak, travel, doctor, torrents, pcScreen, sleep
        var id: String { rawValue }
    }

    private var accent: Color {
        theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49)
    }

    private var protectionOn: Bool { client.status?.protection_enabled ?? false }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if let err = client.lastError {
                        glassBanner(text: err, color: .red, icon: "exclamationmark.triangle.fill")
                    }

                    // v4.2.0: где мы сейчас (Дом / Tailscale) — одним взглядом.
                    HStack {
                        RouteBadge()
                        Spacer(minLength: 0)
                    }

                    // v4.2.4: быстрые плитки — главные действия в один тап.
                    QuickTilesRow { kind in
                        openTile(kind)
                    }

                    headerCard
                    RouterHealthCard()
                    TravelModeCard()
                    ProxyDoctorCard()
                    MetricsHistoryCard()
                    periodPicker

                    if client.isLoadingStats {
                        ProgressView("Считаю статистику…")
                            .padding()
                    } else if let stats = client.stats {
                        metricsGrid(stats)
                        hourlyChart(stats)
                        topClientsCard(stats)
                        topListCard(title: "Топ заблокированных", items: stats.top_blocked_domains ?? [],
                                    color: .red, showIcons: true)
                        topListCard(title: "Топ доменов", items: stats.top_queried_domains ?? [],
                                    color: .green, showIcons: true)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 24)
            }
            .miniPlayerInset()
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("AdGuard Home")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable {
                await client.refreshAll()
                await tools.loadRouterHealth()
                await tools.loadTravel()
                await tools.loadDoctor()
                await tools.loadMetricsHistory()
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 10) {
                        Button {
                            Haptics.tap()
                            showLogs = true
                        } label: {
                            Image(systemName: "text.alignleft")
                        }
                        Button {
                            Haptics.tap()
                            Task {
                                await client.refreshAll()
                                await tools.loadRouterHealth()
                                await tools.loadTravel()
                                await tools.loadDoctor()
                                await tools.loadMetricsHistory()
                            }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                }
            }
            .sheet(item: $sheet) { item in
                switch item {
                case .vless:
                    CloudflareIPView()
                        .environmentObject(tools)
                        .environmentObject(theme)
                case .leak:
                    LeakTestView()
                        .environmentObject(theme)
                case .travel:
                    TravelModeSheet()
                        .environmentObject(tools)
                        .environmentObject(theme)
                case .doctor:
                    DoctorSheet()
                        .environmentObject(tools)
                        .environmentObject(theme)
                case .torrents:
                    QbitBoardView()
                        .environmentObject(router)
                        .environmentObject(theme)
                case .pcScreen:
                    PCRemoteScreenView()
                        .environmentObject(theme)
                case .sleep:
                    SleepTimerSheet()
                }
            }
            .sheet(isPresented: $showLogs) {
                LogsView()
                    .environmentObject(tools)
                    .environmentObject(theme)
            }
            .alert("Своё время паузы (минуты)", isPresented: $showCustomPause) {
                TextField("45", text: $customPauseMinutes)
                    .keyboardType(.numberPad)
                Button("Поставить паузу") {
                    let mins = max(1, Int(customPauseMinutes.trimmingCharacters(in: .whitespaces)) ?? 30)
                    Haptics.warning()
                    Task { await client.setProtection(enabled: false, durationMs: Int64(mins) * 60_000) }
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

    // MARK: - Компактная шапка: кольцо, пауза, быстрые действия

    private var headerCard: some View {
        let stats = client.stats
        let total = max(1, stats?.num_dns_queries ?? 0)
        let blocked = stats?.num_blocked_filtering ?? 0
        let percent = stats == nil ? 0 : Double(blocked) / Double(total) * 100

        return VStack(spacing: 12) {
            HStack(alignment: .center, spacing: 14) {
                RingMeter(value: percent,
                          tint: percent >= 20 ? .green : accent,
                          lineWidth: 10,
                          size: 98,
                          caption: "блок")

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Image(systemName: protectionOn ? "checkmark.shield.fill" : "pause.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(protectionOn ? .green : .orange)
                        Text(protectionOn ? "Защита активна" : "Пауза блокировки")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(protectionOn ? .green : .orange)
                    }
                    Text("Заблокировано \(blocked) из \(stats?.num_dns_queries ?? 0)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text("AGH \(client.status?.version ?? "—")")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                    if !protectionOn, let end = client.pauseEnd {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text("вернётся через \(remainingText(until: end, now: context.date))")
                                .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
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
                    pauseChip("15 мин", minutes: 15)
                    pauseChip("30 мин", minutes: 30)
                    Button {
                        Haptics.tap()
                        customPauseMinutes = "45"
                        showCustomPause = true
                    } label: {
                        Text("Своё")
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .foregroundStyle(.orange)
                            .glassPill(tint: .orange, active: false)
                    }
                    .buttonStyle(.plain)
                    Spacer(minLength: 0)
                }
            }

            Divider().opacity(0.35)

            HStack(spacing: 8) {
                quickAction(title: "Сброс DNS-кэша", icon: "trash", tint: .blue) {
                    Haptics.tap()
                    confirmCacheReset = true
                }
                HintedButton(title: "Обновить фильтры",
                             explain: "AdGuard Home перечитает все списки блокировок и скачает свежие версии с серверов. Это нужно, когда новые правила ещё не применились, и занимает несколько секунд.") {
                    Haptics.tap()
                    Task { await client.refreshFilters() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Обновить фильтры")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .foregroundStyle(Color.purple)
                    .glassPill(tint: .purple, active: false)
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
                if let dns = client.dnsInfo, dns.cache_enabled == true {
                    Text("лимит кэша \((dns.cache_size ?? 0) / 1024 / 1024) МБ")
                        .font(.system(size: 9.5))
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
                .font(.system(size: 11.5, weight: .bold))
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .foregroundStyle(.green)
                .glassPill(tint: .green, active: true)
        }
        .buttonStyle(.plain)
    }

    private func pauseChip(_ title: String, minutes: Int) -> some View {
        Button {
            Haptics.warning()
            Task { await client.setProtection(enabled: false, durationMs: Int64(minutes) * 60_000) }
        } label: {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .foregroundStyle(.orange)
                .glassPill(tint: .orange, active: false)
        }
        .buttonStyle(.plain)
    }

    private func quickAction(title: String, icon: String, tint: Color,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 10.5, weight: .semibold))
                Text(title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .foregroundStyle(tint)
            .glassPill(tint: tint, active: false)
        }
        .buttonStyle(.plain)
    }

    private func remainingText(until end: Date, now: Date) -> String {
        let left = max(0, Int(end.timeIntervalSince(now)))
        let h = left / 3600
        let m = (left % 3600) / 60
        let s = left % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }

    private var periodPicker: some View {
        VStack(spacing: 8) {
            Picker("Период", selection: Binding(
                get: { client.statsPeriod },
                set: { newPeriod in
                    Haptics.tap()
                    Task { await client.loadStats(for: newPeriod, day: client.selectedStatsDay) }
                }
            )) {
                ForEach(StatsPeriod.allCases) { p in
                    Text(p.title).tag(p)
                }
            }
            .pickerStyle(.segmented)

            if client.statsPeriod == .day {
                DatePicker(
                    "Выберите день",
                    selection: Binding(
                        get: { client.selectedStatsDay },
                        set: { newDay in
                            Task { await client.loadStats(for: .day, day: newDay) }
                        }
                    ),
                    in: ...Date(),
                    displayedComponents: .date
                )
                .datePickerStyle(.compact)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .glassCard(corner: 14, tint: nil, padding: 0)
            }
        }
    }

    private func metricsGrid(_ s: AGHStats) -> some View {
        let total = max(1, s.num_dns_queries)
        let pct = Double(s.num_blocked_filtering) / Double(total) * 100.0
        let ms = s.avg_processing_time * 1000.0

        return LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            metricTile("Всего запросов", "\(s.num_dns_queries)", icon: "globe", color: .blue)
            metricTile("Заблокировано", "\(s.num_blocked_filtering) (\(String(format: "%.1f", pct))%)",
                       icon: "hand.raised.fill", color: .red)
            metricTile("Среднее время", String(format: "%.1f мс", ms), icon: "bolt.fill", color: .yellow)
            metricTile("Safe / Parental", "\(s.num_replaced_safebrowsing + s.num_replaced_parental)",
                       icon: "lock.shield", color: .purple)
        }
    }

    private func metricTile(_ title: String, _ value: String, icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(.caption)
                .foregroundStyle(color)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .minimumScaleFactor(0.7)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(corner: 16, tint: color.opacity(0.7), padding: 12)
    }

    private func hourlyChart(_ s: AGHStats) -> some View {
        let queries = s.dns_queries ?? []
        let blocked = s.blocked_filtering ?? []
        return VStack(alignment: .leading, spacing: 8) {
            Text("Активность за 24 часа")
                .font(.subheadline.weight(.semibold))
            Chart {
                ForEach(Array(queries.enumerated()), id: \.offset) { idx, val in
                    AreaMark(x: .value("Час", idx), y: .value("Запросы", val))
                        .foregroundStyle(.blue.opacity(0.20))
                    LineMark(x: .value("Час", idx), y: .value("Запросы", val),
                             series: .value("Серия", "Всего"))
                        .foregroundStyle(.blue)
                }
                ForEach(Array(blocked.enumerated()), id: \.offset) { idx, val in
                    LineMark(x: .value("Час", idx), y: .value("Блок", val),
                             series: .value("Серия", "Блок"))
                        .foregroundStyle(.red)
                }
            }
            .frame(height: 150)
        }
        .glassCard(tint: .blue)
    }

    // MARK: - Топ-5 устройств (нажатие открывает журнал с фильтром)

    private func topClientsCard(_ s: AGHStats) -> some View {
        let pairs: [(String, Int)] = (s.top_clients ?? []).prefix(5).compactMap { dict in
            guard let k = dict.keys.first, let v = dict[k] else { return nil }
            return (k, v)
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Топ-5 устройств")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("нажми — журнал с фильтром")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if pairs.isEmpty {
                Text("Нет данных").font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(pairs, id: \.0) { raw, count in
                    let name = client.deviceName(for: raw) ?? raw
                    Button {
                        Haptics.select()
                        client.openLiveLog(forIP: raw, name: name)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "desktopcomputer")
                                .font(.system(size: 12))
                                .foregroundStyle(.blue)
                                .frame(width: 16)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(name)
                                    .font(.system(size: 13, weight: .medium))
                                    .lineLimit(1)
                                if name != raw {
                                    Text(raw)
                                        .font(.system(size: 10).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Text("\(count)")
                                .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(.blue)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if raw != pairs.last?.0 { Divider().opacity(0.35) }
                }
            }
        }
        .glassCard(tint: .blue)
    }

    // MARK: - Топ доменов

    private func topListCard(title: String, items: [[String: Int]], color: Color, showIcons: Bool = false) -> some View {
        let pairs: [(String, Int)] = items.prefix(5).compactMap { dict in
            guard let k = dict.keys.first, let v = dict[k] else { return nil }
            return (k, v)
        }
        return VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.subheadline.weight(.semibold))
            if pairs.isEmpty {
                Text("Нет данных").font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(pairs, id: \.0) { rawName, count in
                    HStack(spacing: 8) {
                        if showIcons {
                            DomainIconView(domain: rawName, size: 20)
                        }
                        Text(rawName)
                            .font(.system(size: 13))
                            .lineLimit(1)
                        Spacer()
                        Text("\(count)")
                            .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(color)
                    }
                    if rawName != pairs.last?.0 { Divider().opacity(0.35) }
                }
            }
        }
        .glassCard(tint: color)
    }

    // MARK: - v4.2.4: плитки и листы

    private func openTile(_ kind: QuickTileKind) {
        switch kind {
        case .vless: sheet = .vless
        case .leak: sheet = .leak
        case .travel: sheet = .travel
        case .logs: showLogs = true
        case .sleep: sheet = .sleep
        case .doctor: sheet = .doctor
        case .torrents: sheet = .torrents
        case .pcScreen: sheet = .pcScreen
        }
    }

    private func glassBanner(text: String, color: Color, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
            Text(text).font(.footnote)
            Spacer(minLength: 0)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .glassCard(corner: 14, tint: color, padding: 0)
    }
}

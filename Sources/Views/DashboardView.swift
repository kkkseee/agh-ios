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

                    // v5.0: период, метрики, график и топы живут в общем блоке —
                    // его же показывает отдельный экран «Вся статистика».
                    DashboardStatsSection()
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

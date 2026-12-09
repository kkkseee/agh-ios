import SwiftUI
import Charts

// MARK: - v5.1: «Метрики 24 ч» — RAM, SSD, °C и CPU с историей
//
// В v4.2.4 это была карточка `MetricsHistoryCard` на «Обзоре»: четыре серии,
// мин/сред/макс под графиком. В v5.0 осталась только «Температура 24 ч`, а
// данные `metrics_history` (проверено на роутере 09-12-2026: серии `ram_pct`,
// `ssd_free_gb`, `router_temp`, `pc_temp`, `cpu_pct`, по 288 точек) продолжали
// приходить. Здесь та же карточка плюс CPU — и честное «нет данных», если
// история ещё не накопилась.

struct V5Metrics24View: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    MetricsHistoryCard()
                    cpuCard
                    noteCard
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 24)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Метрики 24 ч")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Закрыть") { dismiss() } }
            }
            .task {
                if tools.metrics == nil { await tools.loadMetricsHistory() }
            }
        }
    }

    // MARK: - CPU

    /// Ключ серии — `cpuPct`: декодер приводит `cpu_pct` к camelCase,
    /// как и `ramPct` в карточке выше.
    private var cpuSeries: [MetricsSeriesPoint] {
        guard let all = tools.metrics?.series else { return [] }
        // `cpuPct` — после приведения snake_case; `cpu_pct` — как отдаёт роутер.
        for key in ["cpuPct", "cpu_pct"] {
            if let list = all[key] { return list.filter { $0.v != nil } }
        }
        return []
    }

    private var cpuStats: (min: Double, avg: Double, max: Double) {
        let values = cpuSeries.compactMap { $0.v }
        guard !values.isEmpty else { return (0, 0, 0) }
        return (values.min() ?? 0, values.reduce(0, +) / Double(values.count), values.max() ?? 0)
    }

    private var cpuCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Image(systemName: "cpu")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.teal)
                Text("Загрузка CPU")
                    .font(.system(size: 12, weight: .bold))
                Spacer(minLength: 4)
                Text(cpuSeries.last?.v.map { String(format: "%.0f%%", $0) } ?? "нет данных")
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.teal)
            }

            if cpuSeries.count > 1 {
                Chart(cpuSeries) { point in
                    if let value = point.v {
                        AreaMark(x: .value("Время", Date(timeIntervalSince1970: TimeInterval(point.ts))),
                                 y: .value("CPU", value))
                            .foregroundStyle(LinearGradient(colors: [Color.teal.opacity(0.25), Color.teal.opacity(0.02)],
                                                           startPoint: .top, endPoint: .bottom))
                        LineMark(x: .value("Время", Date(timeIntervalSince1970: TimeInterval(point.ts))),
                                 y: .value("CPU", value))
                            .foregroundStyle(.teal)
                            .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round))
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                        AxisValueLabel(format: .dateTime.hour()).font(.system(size: 8))
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                        AxisGridLine().foregroundStyle(Color.primary.opacity(0.06))
                        AxisValueLabel {
                            if let v = value.as(Double.self) {
                                Text("\(Int(v))%").font(.system(size: 8))
                            }
                        }
                    }
                }
                .frame(height: 110)

                HStack(spacing: 10) {
                    cpuStat("мин", cpuStats.min)
                    cpuStat("сред", cpuStats.avg)
                    cpuStat("макс", cpuStats.max)
                    Spacer(minLength: 0)
                }
            } else {
                Text("История CPU копится: точка раз в 5 минут.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
        .glassCard(tint: .teal)
    }

    private func cpuStat(_ title: String, _ value: Double) -> some View {
        HStack(spacing: 3) {
            Text(title)
                .font(.system(size: 8.5))
                .foregroundStyle(.tertiary)
            Text(String(format: "%.0f%%", value))
                .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private var noteCard: some View {
        VStack(alignment: .leading, spacing: 5) {
            ToolSectionHeader(title: "Откуда данные", icon: "info.circle", tint: .secondary)
            Text("Сторож на роутере раз в 5 минут дописывает в `/cgi-bin/metrics_history` температуру SoC и ПК, занятую память, свободное место на SSD и загрузку CPU — 288 точек на сутки. Всё это время серии приходили в приложение, но показывать их было негде.")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .glassCard(corner: 16, tint: .secondary, padding: 0)
    }
}

// MARK: - v5.1: экран «Подключение» вместо пустой формы логина
//
// В v5.0 строка «Flint 4 · AdGuard Home» открывала `LoginView` — пустую форму
// с адресами по умолчанию (`192.168.8.1`), как будто приложение не подключено.
// Здесь видно текущее подключение: режим, адреса, логин, маршрут (Дом/Tailscale),
// версия AdGuard Home и живой ответ роутера. «Сменить» открывает прежнюю форму.

struct V5ConnectionView: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var route: RouteManager
    @EnvironmentObject var router: RouterClient
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var showLogin = false

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    stateCard
                    addressCard
                    Button {
                        Haptics.tap()
                        showLogin = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 12, weight: .semibold))
                            Text("Сменить подключение")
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

                    Text("Форма входа откроется с текущими адресами; новый вход заменит сохранённые логин и пароль в Keychain.")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 24)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Подключение")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
            }
            .sheet(isPresented: $showLogin) {
                LoginView()
                    .environmentObject(client)
            }
            .task {
                await route.resolve(force: true)
                if router.status == nil { await router.loadStatus() }
            }
        }
    }

    private var stateCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                ZStack {
                    Circle().fill(tint.opacity(0.14)).frame(width: 30, height: 30)
                    Image(systemName: client.config == nil ? "exclamationmark.triangle" : "checkmark.shield.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(tint)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(client.config == nil ? "Не подключено" : "Подключено")
                        .font(.system(size: 12.5, weight: .bold))
                    Text(summary)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
            }
            Divider().opacity(0.3)
            InfoRow(name: "Режим", value: client.config?.authMode.title ?? "—")
            InfoRow(name: "Маршрут", value: route.title, tint: route.reachable ? .green : .orange)
            InfoRow(name: "Роутер", value: routerReply)
            InfoRow(name: "AdGuard Home", value: client.status?.version ?? "—", mono: true)
        }
        .padding(12)
        .glassCard(corner: 18, tint: tint, padding: 0)
    }

    private var tint: Color {
        if client.config == nil { return .orange }
        return route.reachable ? .green : .yellow
    }

    private var summary: String {
        guard client.config != nil else { return "Войди, чтобы «Дом» показывал данные AdGuard Home." }
        if route.reachable { return "Роутер отвечает по маршруту «\(route.title)»" }
        return "Роутер сейчас не отвечает — данные на экране могут быть старыми"
    }

    private var routerReply: String {
        if route.isResolving { return "проверяю…" }
        guard let status = router.status else {
            return route.reachable ? "нет данных" : "нет связи"
        }
        if let mb = status.mem?.available_mb {
            return String(format: "отвечает · свободно %.0f МБ", mb)
        }
        return "отвечает"
    }

    private var addressCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Image(systemName: "link")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent)
                Text("Адреса")
                    .font(.system(size: 12, weight: .bold))
                Spacer(minLength: 0)
            }
            InfoRow(name: "AdGuard Home", value: client.config?.baseURL ?? "—", mono: true)
            InfoRow(name: "Роутер (GL.iNet)", value: client.config?.routerURL ?? "—", mono: true)
            InfoRow(name: "Порт CGI", value: "8089", mono: true)
            InfoRow(name: "Логин", value: client.config?.username ?? "—", mono: true)
            InfoRow(name: "Пароль", value: client.config == nil ? "—" : "сохранён в Keychain")
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }
}

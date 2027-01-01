import SwiftUI
import Charts

// MARK: - v5.0: статистика одним блоком
//
// Раньше все эти панели были private-функциями `DashboardView`. Теперь блок
// вынесен в отдельный вид: его показывает и прежний «Обзор», и новый экран
// «Вся статистика». Код один и тот же — переписывать статистику не пришлось.

/// Период, метрики, график активности и три топа — ровно то, что было на «Обзоре».
struct DashboardStatsSection: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var theme: ThemeSettings

    /// На отдельном экране период нужен сверху, на «Обзоре» — на прежнем месте.
    var showsPeriodPicker: Bool = true

    /// v5.0.1: если блок показан шторкой («Статистика»), тап по устройству сначала
    /// вызывает этот closure — экран сам закроет шторку и переключит вкладку.
    /// На «Обзоре» closure нет, и работает прежнее `client.openLiveLog`.
    var onOpenDeviceLog: ((_ ip: String, _ name: String) -> Void)? = nil

    private var accent: Color {
        theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49)
    }

    var body: some View {
        VStack(spacing: 14) {
            if showsPeriodPicker {
                periodPicker
            }

            // v6.38: не пустой спиннер на весь экран: тонкая строка прогресса, а цифры
            // (кэш или промежуточный результат по страницам) видны сразу и растут.
            if client.isLoadingStats {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.small)
                    Text(progressText)
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .glassCard(corner: 12, tint: .blue, padding: 0)
            }

            if let stats = client.stats {
                metricsGrid(stats)
                hourlyChart(stats)
                topClientsCard(stats)
                topListCard(title: "Топ заблокированных", items: stats.top_blocked_domains ?? [],
                            color: .red, showIcons: true)
                topListCard(title: "Топ доменов", items: stats.top_queried_domains ?? [],
                            color: .green, showIcons: true)
            } else if !client.isLoadingStats {
                Text("Статистика ещё не загружена.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                    .glassCard(corner: 16, padding: 0)
            }
        }
    }

    private var progressText: String {
        guard let count = client.stats?.num_dns_queries, count > 0 else { return "Считаю статистику…" }
        return "Считаю статистику… уже \(count.formatted()) запросов"
    }

    // MARK: - Период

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

    // MARK: - Метрики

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

    // MARK: - График

    private func hourlyChart(_ s: AGHStats) -> some View {
        let queries = s.dns_queries ?? []
        let blocked = s.blocked_filtering ?? []
        return VStack(alignment: .leading, spacing: 8) {
            Text(chartTitle(s))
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

    /// v6.38: подпись графика честно соответствует периоду и тому, в чём AGH
    /// вернул массивы (`time_units`: часы или дни).
    private func chartTitle(_ s: AGHStats) -> String {
        switch client.statsPeriod {
        case .today: return "Активность сегодня по часам"
        case .day: return "Активность за день по часам"
        case .allTime:
            return s.time_units == "days" ? "Активность по дням (срок хранения AGH)" : "Активность по часам"
        }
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
                        if let onOpenDeviceLog {
                            onOpenDeviceLog(raw, name)
                        } else {
                            client.openLiveLog(forIP: raw, name: name)
                        }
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

    // MARK: - Топ доменов и заблокированных

    private func topListCard(title: String, items: [[String: Int]], color: Color,
                             showIcons: Bool = false) -> some View {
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
}

// MARK: - v5.0: отдельный экран «Вся статистика»

struct StatsV5View: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    /// v5.0.1: тап по устройству в «Топ-5» закрывает эту шторку и уводит
    /// в «Журнал → Flint 4» с живым фильтром по устройству.
    @AppStorage("v5_tab") private var tabRaw = V5Tab.home.rawValue
    @AppStorage("v5_log_device_id") private var logDeviceRaw = ""

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    var body: some View {
        NavigationStack {
            NativeScrollView {
                DashboardStatsSection(onOpenDeviceLog: { ip, name in
                    client.openLiveLog(forIP: ip, name: name)
                    // Фильтр `logClientFilterIP` читает старый журнал Flint 4 —
                    // он живёт внутри вкладки «Журнал → Flint 4», поэтому и источник
                    // переключаем туда же, иначе лента «Все» осталась бы без фильтра.
                    logDeviceRaw = "home|\(ip)"
                    tabRaw = V5Tab.log.rawValue
                    dismiss()
                })
                .padding(.horizontal, 14)
                .padding(.bottom, 24)
            }
            .miniPlayerInset()
            .auroraNavigationBackground(accent: accent)
            .navigationTitle("Статистика")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        Haptics.tap()
                        Task { await client.loadStats(for: client.statsPeriod, day: client.selectedStatsDay, force: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .refreshable {
                await client.loadStats(for: client.statsPeriod, day: client.selectedStatsDay, force: true)
            }
            .task {
                if client.stats == nil {
                    await client.loadStats(for: client.statsPeriod, day: client.selectedStatsDay)
                }
            }
        }
    }
}

import SwiftUI
import Charts

struct DashboardView: View {
    @EnvironmentObject var client: AGHClient

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let err = client.lastError {
                        Text(err)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .padding()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.red.opacity(0.15), in: RoundedRectangle(cornerRadius: 14))
                    }

                    statusCard

                    periodPicker

                    if client.isLoadingStats {
                        ProgressView("Считаю статистику...")
                            .padding()
                    } else if let stats = client.stats {
                        metricsGrid(stats)
                        hourlyChart(stats)
                        topListCard(title: "Топ устройств", items: stats.top_clients ?? [], color: .blue, resolveClients: true)
                        topListCard(title: "Топ заблокированных", items: stats.top_blocked_domains ?? [], color: .red, showIcons: true)
                        topListCard(title: "Топ доменов", items: stats.top_queried_domains ?? [], color: .green, showIcons: true)
                    }
                }
                .padding()
            }
            .navigationTitle("AdGuard Home")
            .refreshable { await client.refreshAll() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await client.refreshAll() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
        }
    }

    private var statusCard: some View {
        let enabled = client.status?.protection_enabled ?? false
        return VStack(spacing: 14) {
            HStack {
                Image(systemName: enabled ? "checkmark.shield.fill" : "pause.circle.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(enabled ? .green : .orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(enabled ? "Защита активна" : "Защита на паузе")
                        .font(.headline)
                    Text("Версия: \(client.status?.version ?? "—")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(enabled ? "Пауза" : "Включить") {
                    Task {
                        await client.setProtection(enabled: !enabled, durationMs: enabled ? 300_000 : nil)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(enabled ? .orange : .green)
            }

            HStack(spacing: 10) {
                Menu {
                    Button("5 минут") { Task { await client.setProtection(enabled: false, durationMs: 300_000) } }
                    Button("15 минут") { Task { await client.setProtection(enabled: false, durationMs: 900_000) } }
                    Button("1 час") { Task { await client.setProtection(enabled: false, durationMs: 3_600_000) } }
                    Button("Навсегда") { Task { await client.setProtection(enabled: false, durationMs: nil) } }
                } label: {
                    Label("Пауза на...", systemImage: "timer")
                        .font(.caption.bold())
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button {
                    Task { await client.clearCache() }
                } label: {
                    Label("Сброс кэша", systemImage: "trash")
                        .font(.caption.bold())
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button {
                    Task { await client.refreshFilters() }
                } label: {
                    Label("Фильтры", systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption.bold())
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var periodPicker: some View {
        VStack(spacing: 10) {
            Picker("Период", selection: Binding(
                get: { client.statsPeriod },
                set: { newPeriod in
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
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    private func metricsGrid(_ s: AGHStats) -> some View {
        let total = max(1, s.num_dns_queries)
        let pct = Double(s.num_blocked_filtering) / Double(total) * 100.0
        let ms = s.avg_processing_time * 1000.0

        return LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            metricTile("Всего запросов", "\(s.num_dns_queries)", icon: "globe", color: .blue)
            metricTile("Заблокировано", "\(s.num_blocked_filtering) (\(String(format: "%.1f", pct))%)", icon: "hand.raised.fill", color: .red)
            metricTile("Среднее время", String(format: "%.1f мс", ms), icon: "bolt.fill", color: .yellow)
            metricTile("Safe / Parental", "\(s.num_replaced_safebrowsing + s.num_replaced_parental)", icon: "lock.shield", color: .purple)
        }
    }

    private func metricTile(_ title: String, _ value: String, icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon)
                .font(.caption)
                .foregroundStyle(color)
            Text(value)
                .font(.title3.bold())
                .minimumScaleFactor(0.7)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private func hourlyChart(_ s: AGHStats) -> some View {
        let queries = s.dns_queries ?? []
        let blocked = s.blocked_filtering ?? []
        return VStack(alignment: .leading, spacing: 8) {
            Text("Активность за 24 часа")
                .font(.headline)
            Chart {
                ForEach(Array(queries.enumerated()), id: \.offset) { idx, val in
                    AreaMark(
                        x: .value("Час", idx),
                        y: .value("Запросы", val)
                    )
                    .foregroundStyle(.blue.opacity(0.22))
                    LineMark(
                        x: .value("Час", idx),
                        y: .value("Запросы", val),
                        series: .value("Серия", "Всего")
                    )
                    .foregroundStyle(.blue)
                }
                ForEach(Array(blocked.enumerated()), id: \.offset) { idx, val in
                    LineMark(
                        x: .value("Час", idx),
                        y: .value("Блок", val),
                        series: .value("Серия", "Блок")
                    )
                    .foregroundStyle(.red)
                }
            }
            .frame(height: 150)
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private func topListCard(title: String, items: [[String: Int]], color: Color, resolveClients: Bool = false, showIcons: Bool = false) -> some View {
        let pairs: [(String, Int)] = items.prefix(6).compactMap { dict in
            guard let k = dict.keys.first, let v = dict[k] else { return nil }
            return (k, v)
        }
        return VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
            if pairs.isEmpty {
                Text("Нет данных")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(pairs, id: \.0) { rawName, count in
                    let resolved = resolveClients ? client.deviceName(for: rawName) : nil
                    HStack(spacing: 8) {
                        if showIcons {
                            DomainIconView(domain: rawName, size: 20)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(resolved ?? rawName)
                                .font(.subheadline)
                                .lineLimit(1)
                            if let resolved, resolved != rawName {
                                Text(rawName)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Text("\(count)")
                            .font(.subheadline.monospacedDigit().bold())
                            .foregroundStyle(color)
                    }
                    Divider()
                }
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

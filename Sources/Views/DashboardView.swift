import SwiftUI
import Charts

struct DashboardView: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var theme: ThemeSettings
    @State private var showCustomPause = false
    @State private var customPauseMinutes = "45"
    @State private var confirmCacheReset = false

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

                    pauseStrip
                    heroCard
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
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("AdGuard Home")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await client.refreshAll() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Haptics.tap()
                        Task { await client.refreshAll() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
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

    // MARK: - Пауза блокировки (сверху экрана)

    private var pauseStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: protectionOn ? "shield.lefthalf.filled" : "pause.circle.fill")
                    .foregroundStyle(protectionOn ? accent : .orange)
                if protectionOn {
                    Text("Блокировка включена")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("Пауза:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Блокировка на паузе")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if let end = client.pauseEnd {
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text(remainingText(until: end, now: context.date))
                                .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(.orange)
                        }
                    }
                    resumeButton
                }
            }

            if protectionOn {
                HStack(spacing: 6) {
                    pauseChip("5 мин", minutes: 5)
                    pauseChip("15 мин", minutes: 15)
                    pauseChip("30 мин", minutes: 30)
                    Button {
                        Haptics.tap()
                        customPauseMinutes = "45"
                        showCustomPause = true
                    } label: {
                        Text("Своё")
                            .font(.system(size: 11.5, weight: .semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .foregroundStyle(.orange)
                            .glassPill(tint: .orange, active: false)
                    }
                    .buttonStyle(.plain)
                    Spacer(minLength: 0)
                }
            }
        }
        .glassCard(corner: 18, tint: protectionOn ? accent : .orange, padding: 12)
    }

    private var resumeButton: some View {
        Button {
            Haptics.success()
            Task { await client.setProtection(enabled: true, durationMs: nil) }
        } label: {
            Text("Включить")
                .font(.system(size: 12, weight: .bold))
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
                .font(.system(size: 11.5, weight: .semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .foregroundStyle(.orange)
                .glassPill(tint: .orange, active: false)
        }
        .buttonStyle(.plain)
    }

    private func remainingText(until end: Date, now: Date) -> String {
        let left = max(0, Int(end.timeIntervalSince(now)))
        let m = left / 60
        let s = left % 60
        if m >= 60 {
            return String(format: "%d:%02d:%02d", m / 60, m % 60, s)
        }
        return String(format: "%d:%02d", m, s)
    }

    // MARK: - Кольцо и действия

    private var heroCard: some View {
        let stats = client.stats
        let total = max(1, stats?.num_dns_queries ?? 0)
        let blocked = stats?.num_blocked_filtering ?? 0
        let percent = stats == nil ? 0 : Double(blocked) / Double(total) * 100
        return VStack(spacing: 12) {
            HStack(spacing: 14) {
                RingMeter(value: percent,
                          tint: percent >= 20 ? .green : accent,
                          size: 112,
                          caption: "заблокировано")
                VStack(alignment: .leading, spacing: 6) {
                    Text(protectionOn ? "Защита активна" : "Защита на паузе")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(protectionOn ? .green : .orange)
                    Text("Запросов: \(stats?.num_dns_queries ?? 0)")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("Заблокировано: \(blocked)")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("Версия AGH: \(client.status?.version ?? "—")")
                        .font(.caption2).foregroundStyle(.tertiary)
                    if let dns = client.dnsInfo, dns.cache_enabled == true {
                        Text("Кэш: \((dns.cache_size ?? 0) / 1024 / 1024) МБ")
                            .font(.caption2).foregroundStyle(.tertiary)
                    }
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 8) {
                smallAction(title: "Сбросить DNS-кэш", icon: "trash", tint: .blue) {
                    Haptics.tap()
                    confirmCacheReset = true
                }
                smallAction(title: "Обновить фильтры", icon: "arrow.triangle.2.circlepath", tint: .purple) {
                    Haptics.tap()
                    Task { await client.refreshFilters() }
                }
            }
        }
        .glassCard(tint: accent)
    }

    private func smallAction(title: String, icon: String, tint: Color,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                Text(title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .foregroundStyle(tint)
            .glassPill(tint: tint, active: false)
        }
        .buttonStyle(.plain)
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

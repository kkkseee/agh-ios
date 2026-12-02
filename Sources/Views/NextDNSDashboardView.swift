import SwiftUI
import Charts

struct NextDNSDashboardView: View {
    @EnvironmentObject var nextdns: NextDNSClient
    @Environment(\.scenePhase) private var scenePhase
    @State private var isLive = true
    @State private var showUsageDetails = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    header

                    if let err = nextdns.lastError {
                        errorBanner(err)
                    }

                    profileCard
                    rangePicker
                    dayPicker

                    if nextdns.isLoading && nextdns.statusRows.isEmpty {
                        ProgressView("Загружаю статистику NextDNS...")
                            .padding(.top, 30)
                    } else if nextdns.statusRows.isEmpty {
                        emptyCard
                    } else {
                        metricsGrid
                        activityChart
                        domainsCard(title: "Топ заблокированных", rows: nextdns.topBlocked, color: .red)
                        reasonsCard
                        devicesCard
                        protocolsCard
                        domainsCard(title: "Топ доменов", rows: nextdns.topQueried, color: .green)
                    }
                }
                .padding()
            }
            .miniPlayerInset()
            .background(AuroraBackground(accent: Color(red: 0.20, green: 0.60, blue: 0.98)).opacity(0.9))
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await nextdns.reloadAll() }
            .alert("Лимит NextDNS", isPresented: $showUsageDetails) {
                Button("Обновить") {
                    Task { await nextdns.loadMonthlyUsage(force: true) }
                }
                Button("Закрыть", role: .cancel) {}
            } message: {
                Text(limitAlertText)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    liveButton
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await nextdns.reloadAll() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .task {
                if nextdns.profiles.isEmpty {
                    await nextdns.loadProfiles()
                }
                await nextdns.loadMonthlyUsage()
            }
            .task(id: dashboardLiveKey) {
                guard isLive, scenePhase == .active, nextdns.selectedTab == 0 else { return }
                while !Task.isCancelled {
                    await nextdns.refreshLive()
                    try? await Task.sleep(nanoseconds: 15_000_000_000)
                    if Task.isCancelled { break }
                    // На другой вкладке или в фоне квоту API не жжём.
                    guard isLive, scenePhase == .active, nextdns.selectedTab == 0 else { break }
                }
            }
            .onChange(of: scenePhase) { phase in
                // В фоне сеть не дёргаем: при возврате экран обновится сам (цикл перезапустится).
                if phase == .active, isLive, nextdns.selectedTab == 0, nextdns.statusRows.isEmpty {
                    Task { await nextdns.refreshLive() }
                }
            }
        }
    }

    // MARK: - Шапка: крупная надпись и виджет месячного лимита

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("NextDNS")
                .font(.largeTitle.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            monthlyLimitBadge
        }
        .padding(.top, 2)
    }

    private var monthlyLimitBadge: some View {
        Button {
            Task { await nextdns.loadMonthlyUsage(force: true) }
            showUsageDetails = true
        } label: {
            VStack(alignment: .trailing, spacing: 4) {
                Text(limitHeadline)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(limitColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                limitBar
                Text(limitSubheadline)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(width: 122, alignment: .trailing)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(limitAccessibilityLabel)
    }

    private var limitHeadline: String {
        guard nextdns.monthlyUsed != nil else { return "Лимит 300k" }
        return "Осталось \(compactNumber(nextdns.monthlyRemaining))"
    }

    private var limitSubheadline: String {
        guard nextdns.monthlyUsed != nil else { return "нажми, чтобы обновить" }
        return "из 300k · сброс \(resetShort)"
    }

    /// Спокойный зелёный при хорошем запасе, оранжевый и красный — когда квота кончается.
    private var limitColor: Color {
        guard nextdns.monthlyUsed != nil else { return .secondary }
        let remaining = nextdns.monthlyRemaining
        if remaining < 10_000 { return .red }
        if remaining < 50_000 { return .orange }
        return Color(red: 0.41, green: 0.76, blue: 0.49)
    }

    /// Полоска показывает, сколько квоты осталось (как заряд батареи).
    private var limitBar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.18))
                if nextdns.monthlyUsed != nil {
                    Capsule()
                        .fill(limitColor)
                        .frame(width: max(3, geo.size.width * CGFloat(remainingFraction)))
                }
            }
        }
        .frame(height: 5)
    }

    private var remainingFraction: Double {
        guard let used = nextdns.monthlyUsed else { return 0 }
        let limit = Double(NextDNSClient.freeMonthlyLimit)
        return max(0, min(1, (limit - Double(used)) / limit))
    }

    private var limitAccessibilityLabel: String {
        guard nextdns.monthlyUsed != nil else {
            return "Месячный лимит NextDNS: данных пока нет. Нажми, чтобы обновить"
        }
        return "Месячный лимит NextDNS: осталось \(exactNumber(nextdns.monthlyRemaining)) из \(exactNumber(NextDNSClient.freeMonthlyLimit)), сброс \(resetLong)"
    }

    private var limitAlertText: String {
        guard let used = nextdns.monthlyUsed else {
            return nextdns.lastError
                ?? "Нет данных о расходе за месяц. Проверь API-ключ NextDNS во вкладке «Настройки» и попробуй ещё раз."
        }
        var lines: [String] = [
            "Использовано: \(exactNumber(used)) из \(exactNumber(NextDNSClient.freeMonthlyLimit))",
            "Осталось: \(exactNumber(nextdns.monthlyRemaining))",
            "Сброс: \(resetLong)"
        ]
        if nextdns.monthlyByProfile.count > 1 {
            let parts = nextdns.monthlyByProfile.map { usage in
                "\(profileName(usage.id)) — \(exactNumber(usage.used))"
            }
            lines.append("По профилям: " + parts.joined(separator: ", "))
        }
        if let at = nextdns.monthlyUpdated {
            lines.append("Обновлено: \(at.formatted(date: .omitted, time: .shortened))")
        }
        return lines.joined(separator: "\n")
    }

    private func profileName(_ id: String) -> String {
        nextdns.profiles.first { $0.id == id }?.displayName ?? id
    }

    private var resetShort: String { Self.resetShortFormatter.string(from: nextdns.monthlyResetDate) }
    private var resetLong: String { Self.resetLongFormatter.string(from: nextdns.monthlyResetDate) }

    private static let resetShortFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "d MMM"
        return f
    }()

    private static let resetLongFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "d MMMM yyyy"
        return f
    }()

    /// «257k», «42,9k» — коротко для шапки.
    private func compactNumber(_ value: Int) -> String {
        if value >= 100_000 { return "\(Int((Double(value) / 1000).rounded()))k" }
        if value >= 1_000 {
            return String(format: "%.1fk", Double(value) / 1000)
                .replacingOccurrences(of: ".", with: ",")
        }
        return "\(value)"
    }

    /// «257 073» — точные цифры для алерта.
    private func exactNumber(_ value: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.groupingSeparator = "\u{00A0}"
        f.maximumFractionDigits = 0
        return f.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    // MARK: - Живое обновление

    /// Смена вкладки, паузы или ухода в фон перезапускает цикл, а уход — завершает.
    private var dashboardLiveKey: String {
        "\(isLive)-\(scenePhase == .active)-\(nextdns.selectedTab)"
    }

    private var liveButton: some View {
        Button {
            isLive.toggle()
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(isLive ? Color.green : Color.secondary)
                    .frame(width: 8, height: 8)
                Text(isLive ? "Live" : "Пауза")
                    .font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                (isLive ? Color.green : Color.secondary).opacity(0.16),
                in: Capsule()
            )
        }
        .tint(isLive ? .green : .secondary)
        .accessibilityLabel(isLive ? "Живое обновление включено, нажми, чтобы поставить на паузу" : "Живое обновление на паузе, нажми, чтобы включить")
    }

    // MARK: - Карточки

    private func errorBanner(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.red)
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.red.opacity(0.15), in: RoundedRectangle(cornerRadius: 14))
    }

    /// Процент блокировки за выбранный период — кольцо в стеклянной карточке.
    private var blockedPercent: Double {
        let total = max(1, nextdns.totalQueries)
        return Double(nextdns.blockedQueries) / Double(total) * 100
    }

    private var profileCard: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                RingMeter(value: blockedPercent,
                          tint: Color(red: 0.41, green: 0.76, blue: 0.49),
                          size: 92,
                          caption: "блок")
                VStack(alignment: .leading, spacing: 3) {
                    Text(nextdns.currentProfile?.displayName ?? "Профиль не выбран")
                        .font(.headline)
                        .lineLimit(1)
                    Text(profileSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 5) {
                        Image(systemName: "pause.circle")
                            .font(.system(size: 9))
                        Text("пауза блокировки — только на Flint 4")
                            .font(.system(size: 9.5))
                    }
                    .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
            }

            if nextdns.profiles.count > 1 {
                Menu {
                    ForEach(nextdns.profiles) { p in
                        Button {
                            nextdns.selectedProfileID = p.id
                            Task { await nextdns.reloadAll() }
                        } label: {
                            if p.id == nextdns.selectedProfileID {
                                Label(p.displayName, systemImage: "checkmark")
                            } else {
                                Text(p.displayName)
                            }
                        }
                    }
                } label: {
                    Label("Сменить профиль", systemImage: "person.2.badge.gearshape")
                        .font(.caption.bold())
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }

            if let updated = nextdns.lastUpdated {
                Text("Обновлено: \(updated.formatted(date: .omitted, time: .shortened))")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .glassCard(tint: Color(red: 0.20, green: 0.60, blue: 0.98))
    }

    private var profileSubtitle: String {
        guard let p = nextdns.currentProfile else { return "Открой вкладку «Настройки» и загрузи профили" }
        let total = nextdns.totalQueries
        return "ID \(p.id) · \(total) запросов за \(nextdns.periodTitle)"
    }

    private var rangePicker: some View {
        Picker("Период", selection: Binding(
            get: { nextdns.range },
            set: { newValue in
                Task { await nextdns.setRange(newValue) }
            }
        )) {
            ForEach(NextDNSTimeRange.allCases) { r in
                Text(r.title).tag(r)
            }
        }
        .pickerStyle(.segmented)
    }

    /// Конкретный день — как в AdGuard Home: выбранный день перекрывает чипы периода.
    private var dayPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label(nextdns.customDay == nil ? "Конкретный день" : "Показан день \(nextdns.periodTitle)",
                      systemImage: "calendar")
                    .font(.caption)
                    .foregroundStyle(nextdns.customDay == nil ? Color.secondary : Color.accentColor)
                Spacer()
                if nextdns.customDay != nil {
                    Button("На период") {
                        Task { await nextdns.setCustomDay(nil) }
                    }
                    .font(.caption.bold())
                    .buttonStyle(.bordered)
                }
            }

            DatePicker("День", selection: Binding(
                get: { nextdns.customDay ?? Date() },
                set: { day in Task { await nextdns.setCustomDay(day) } }
            ), in: ...Date(), displayedComponents: .date)
            .datePickerStyle(.compact)
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private var emptyCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "chart.bar.xaxis")
                .font(.system(size: 28))
                .foregroundStyle(.secondary)
            Text("Данных пока нет")
                .font(.subheadline)
            Text("Если профиль только что создан, статистика появится после первых DNS-запросов.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding()
        .frame(maxWidth: .infinity)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var metricsGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            metricTile("Всего запросов", "\(nextdns.totalQueries)", icon: "globe", color: .blue)
            metricTile("Заблокировано", "\(nextdns.blockedQueries) (\(String(format: "%.1f", nextdns.blockedPercent))%)", icon: "hand.raised.fill", color: .red)
            metricTile("В белом списке", "\(nextdns.allowedQueries)", icon: "checkmark.shield", color: .green) {
                openAllowedLogs()
            }
            metricTile("Обычных", "\(nextdns.defaultQueries)", icon: "circle.dashed", color: .secondary)
        }
    }

    /// Плитка «В белом списке» ведёт в журнал с фильтром allowed.
    private func openAllowedLogs() {
        nextdns.logFilter = .allowed
        nextdns.selectedTab = 1
        Task {
            if let day = nextdns.customDay {
                await nextdns.setLogDateFilter(.day(day))
            } else {
                await nextdns.resetAndLoadLogs()
            }
        }
    }

    private func metricTile(_ title: String, _ value: String, icon: String, color: Color,
                            action: (() -> Void)? = nil) -> some View {
        let content = VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Label(title, systemImage: icon)
                    .font(.caption)
                    .foregroundStyle(color)
                if action != nil {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.tertiary)
                }
            }
            Text(value)
                .font(.title3.bold())
                .minimumScaleFactor(0.6)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))

        return Group {
            if let action = action {
                Button(action: action) { content }
                    .buttonStyle(.plain)
            } else {
                content
            }
        }
    }

    private var hasSeries: Bool {
        !(nextdns.blockedSeries.isEmpty && nextdns.defaultSeries.isEmpty && nextdns.allowedSeries.isEmpty)
    }

    private var activityChart: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Активность: \(nextdns.periodTitle)")
                .font(.headline)
            if hasSeries {
                Chart {
                    ForEach(Array(nextdns.defaultSeries.enumerated()), id: \.offset) { idx, val in
                        LineMark(
                            x: .value("Точка", idx),
                            y: .value("Запросы", val),
                            series: .value("Серия", "Обычные")
                        )
                        .foregroundStyle(.blue)
                    }
                    ForEach(Array(nextdns.blockedSeries.enumerated()), id: \.offset) { idx, val in
                        LineMark(
                            x: .value("Точка", idx),
                            y: .value("Запросы", val),
                            series: .value("Серия", "Блок")
                        )
                        .foregroundStyle(.red)
                    }
                    ForEach(Array(nextdns.allowedSeries.enumerated()), id: \.offset) { idx, val in
                        LineMark(
                            x: .value("Точка", idx),
                            y: .value("Запросы", val),
                            series: .value("Серия", "Разрешено")
                        )
                        .foregroundStyle(.green)
                    }
                }
                .frame(height: 160)
                .chartLegend(position: .bottom, spacing: 6)

                if let first = nextdns.seriesLabels.first, let last = nextdns.seriesLabels.last {
                    HStack {
                        Text(axisLabel(first))
                        Spacer()
                        Text(axisLabel(last))
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
            } else {
                Text("Нет данных для графика")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private func axisLabel(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = nextdns.periodInterval == "1d" ? "dd.MM" : "HH:mm"
        return f.string(from: date)
    }

    private func domainsCard(title: String, rows: [NextDNSDomainRow], color: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
            if rows.isEmpty {
                Text("Нет данных")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(rows.prefix(8)) { row in
                    HStack(spacing: 8) {
                        DomainIconView(domain: row.root ?? row.domain, size: 20)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(row.domain)
                                .font(.subheadline)
                                .lineLimit(1)
                            if let tracker = row.tracker, !tracker.isEmpty {
                                Text("трекер: \(tracker)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Text("\(row.queries)")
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

    private var reasonsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Причины блокировки")
                .font(.headline)
            if nextdns.reasons.isEmpty {
                Text("Нет данных")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(nextdns.reasons.prefix(8)) { row in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(row.displayName)
                                .font(.subheadline)
                                .lineLimit(1)
                            Text(row.id)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Text("\(row.queries)")
                            .font(.subheadline.monospacedDigit().bold())
                            .foregroundStyle(.orange)
                    }
                    Divider()
                }
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var devicesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Устройства")
                .font(.headline)
            if nextdns.devices.isEmpty {
                Text("Нет данных")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(nextdns.devices.prefix(8)) { row in
                    Button {
                        nextdns.logDevice = row.id
                        nextdns.logFilter = .all
                        nextdns.selectedTab = 1
                        Task { await nextdns.resetAndLoadLogs() }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(row.displayName)
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                Text(deviceSubtitle(row))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(row.queries)")
                                .font(.subheadline.monospacedDigit().bold())
                                .foregroundStyle(.blue)
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .buttonStyle(.plain)
                    Divider()
                }
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private func deviceSubtitle(_ row: NextDNSDeviceRow) -> String {
        var parts: [String] = []
        if let model = row.model, !model.isEmpty { parts.append(model) }
        else if let ip = row.localIp, !ip.isEmpty { parts.append(ip) }
        parts.append(row.id)
        return parts.joined(separator: " · ")
    }

    private var protocolsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Протоколы")
                .font(.headline)
            if nextdns.protocols.isEmpty {
                Text("Нет данных")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(nextdns.protocols.prefix(8)) { row in
                    HStack {
                        Text(row.name)
                            .font(.subheadline)
                        Spacer()
                        Text("\(row.queries)")
                            .font(.subheadline.monospacedDigit().bold())
                            .foregroundStyle(.teal)
                    }
                    Divider()
                }
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

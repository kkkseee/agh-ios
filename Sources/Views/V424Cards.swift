import SwiftUI
import Charts

// MARK: - v4.2.4: карточки «Обзора» — быстрые плитки, режим отъезда,
// авто-доктор с аптаймом 24 ч и графики температуры/CPU/RAM/SSD.

// MARK: - Быстрые плитки

/// Настраиваемый ряд плиток вверху «Обзора»: 4–6 главных действий в один тап.
struct QuickTilesRow: View {
    @EnvironmentObject var theme: ThemeSettings
    @AppStorage("v424_quick_tiles") private var stored = "pcScreen,vless,leak,travel,logs"
    @State private var showSettings = false

    var onTap: (QuickTileKind) -> Void

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    private var tiles: [QuickTileKind] {
        let ids = stored.split(separator: ",").map(String.init)
        let list = ids.compactMap { QuickTileKind(rawValue: $0) }
        return list.isEmpty ? [.pcScreen, .vless, .leak, .travel] : list
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Text("Быстрый доступ")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    Haptics.tap()
                    showSettings = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accent)
                }
                .buttonStyle(.plain)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(tiles) { kind in
                        Button {
                            Haptics.select()
                            onTap(kind)
                        } label: {
                            VStack(spacing: 5) {
                                Image(systemName: kind.icon)
                                    .font(.system(size: 16, weight: .semibold))
                                Text(shortTitle(kind))
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                            }
                            .frame(width: 62, height: 54)
                            .foregroundStyle(color(kind))
                            .background(color(kind).opacity(0.10),
                                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(color(kind).opacity(0.22), lineWidth: 0.8)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 1)
            }
        }
        .sheet(isPresented: $showSettings) {
            QuickTileSettingsView()
                .environmentObject(theme)
        }
    }

    private func shortTitle(_ kind: QuickTileKind) -> String {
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
    }

    private func color(_ kind: QuickTileKind) -> Color {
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
    }
}

/// Выбор плиток: до шести штук, порядок — как в списке.
struct QuickTileSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var theme: ThemeSettings
    @AppStorage("v424_quick_tiles") private var stored = "pcScreen,vless,leak,travel,logs"

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    private var selected: [QuickTileKind] {
        stored.split(separator: ",").map(String.init).compactMap { QuickTileKind(rawValue: $0) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(QuickTileKind.allCases) { kind in
                        Button {
                            toggle(kind)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: kind.icon)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(accent)
                                    .frame(width: 22)
                                Text(kind.title)
                                    .foregroundStyle(.primary)
                                Spacer()
                                if selected.contains(kind) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(accent)
                                } else {
                                    Image(systemName: "circle")
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } footer: {
                    Text("Выбрано \(selected.count) из 6. Плитки стоят на «Доме» в блоке «Быстрый доступ» и всегда под рукой.")
                }
            }
            .navigationTitle("Быстрые плитки")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
        }
    }

    private func toggle(_ kind: QuickTileKind) {
        var list = selected
        if let idx = list.firstIndex(of: kind) {
            list.remove(at: idx)
        } else {
            guard list.count < 6 else { Haptics.warning(); return }
            list.append(kind)
        }
        Haptics.tap()
        stored = list.map { $0.rawValue }.joined(separator: ",")
    }
}

// MARK: - Режим отъезда

struct TravelModeCard: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @State private var confirmVNC = false

    private var accent: Color { .teal }
    private var state: TravelStatus? { tools.travel }
    private var enabled: Bool { state?.enabled ?? false }
    private var quarantine: [TravelQuarantine] { state?.quarantined ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ZStack {
                    Circle().fill(accent.opacity(0.14)).frame(width: 30, height: 30)
                    Image(systemName: enabled ? "airplane.departure" : "airplane")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(enabled ? accent : .secondary)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("Режим отъезда")
                        .font(.system(size: 12.5, weight: .bold))
                    Text(subtitle)
                        .font(.system(size: 9.5))
                        .foregroundStyle(enabled ? accent : .secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if tools.isLoadingTravel && state == nil {
                    ProgressView().scaleEffect(0.6).frame(width: 14, height: 14)
                }
                Toggle("", isOn: Binding(
                    get: { enabled },
                    set: { value in Task { await tools.setTravelMode(on: value) } }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .tint(accent)
                .disabled(tools.travelWorking)
            }

            if enabled {
                vncRow
                if quarantine.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.shield.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.green)
                        Text("Новых устройств нет — все из списка доверия")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("На карантине (\(quarantine.count))")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.orange)
                    ForEach(quarantine.prefix(4)) { item in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.shownName)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .lineLimit(1)
                                Text([item.ip ?? "", item.mac].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.system(size: 9).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Button {
                                Haptics.success()
                                Task { await tools.allowTravelDevice(item.mac) }
                            } label: {
                                Text("Разрешить")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .foregroundStyle(.green)
                                    .glassPill(tint: .green, active: false)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.vertical, 3)
                        .padding(.horizontal, 8)
                        .background(Color.orange.opacity(0.06),
                                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                }
                if let events = state?.events, !events.isEmpty {
                    Divider().opacity(0.3)
                    ForEach(events.prefix(2)) { event in
                        HStack(spacing: 6) {
                            Image(systemName: eventIcon(event.kind))
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                                .frame(width: 12)
                            Text(event.name ?? "")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            Text(timeText(event.ts))
                                .font(.system(size: 9).monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            } else {
                Text("Заморозит доверенные устройства и закроет интернет любым новым MAC. Экран ПК гасится одной кнопкой.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .glassCard(tint: enabled ? accent : nil)
        .task {
            if state == nil { await tools.loadTravel() }
        }
        .confirmationDialog("Погасить экран ПК?", isPresented: $confirmVNC, titleVisibility: .visible) {
            Button("Погасить UltraVNC", role: .destructive) {
                Task { await tools.setPCVNC(on: false) }
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Служба uvnc_service остановится на ПК. Вернуть можно здесь же или кнопкой «Аварийный рестарт» на «Пульте ПК».")
        }
    }

    private var subtitle: String {
        guard let state else { return "читаю с роутера…" }
        if state.enabled == false { return "выключен · под защитой интернета" }
        let trusted = state.knownCount ?? state.trustedCount ?? 0
        let since = state.sinceText.map { "с \($0)" } ?? ""
        return "включён \(since) · доверенных \(trusted) · на карантине \(quarantine.count)"
    }

    private var vncRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "display")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.blue)
            VStack(alignment: .leading, spacing: 1) {
                Text("Экран ПК (UltraVNC)")
                    .font(.system(size: 11, weight: .medium))
                Text(vncCaption)
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Toggle("", isOn: Binding(
                get: { state?.vnc?.on ?? false },
                set: { value in
                    if value {
                        Task { await tools.setPCVNC(on: true) }
                    } else {
                        confirmVNC = true
                    }
                }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
            .tint(.blue)
            .disabled(tools.travelWorking || state?.vnc?.available != true)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.blue.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var vncCaption: String {
        guard let vnc = state?.vnc else { return "нет ответа от ПК" }
        if vnc.available == false { return vnc.error ?? "ПК не отвечает" }
        switch vnc.status ?? "" {
        case "Running": return "служба работает"
        case "Stopped": return "погашен"
        default: return "состояние неизвестно"
        }
    }

    private func eventIcon(_ kind: String?) -> String {
        switch kind {
        case "quarantine": return "exclamationmark.shield"
        case "allow": return "checkmark.shield"
        case "block": return "hand.raised"
        case "enable": return "airplane.departure"
        case "disable": return "airplane.arrival"
        default: return "circle"
        }
    }

    private func timeText(_ ts: Int) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(ts))
        let fmt = DateFormatter()
        fmt.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "dd.MM HH:mm"
        return fmt.string(from: date)
    }
}

// MARK: - Авто-доктор прокси и туннеля

struct ProxyDoctorCard: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @State private var confirmRestart = false

    private var accent: Color { .green }
    private var state: DoctorStatus? { tools.doctor }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ZStack {
                    Circle().fill(stateColor.opacity(0.14)).frame(width: 30, height: 30)
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(stateColor)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("Авто-доктор туннеля")
                        .font(.system(size: 12.5, weight: .bold))
                    HStack(spacing: 4) {
                        PulseDot(color: stateColor, size: 5)
                        Text(subtitle)
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if tools.doctorWorking || tools.isLoadingDoctor {
                    ProgressView().scaleEffect(0.6).frame(width: 14, height: 14)
                }
            }

            HStack(spacing: 6) {
                chip(title: "cloudflared", value: cfText, tint: stateColor)
                ForEach(Array(groups.prefix(2))) { group in
                    chip(title: group.name == "SE1-Main" ? "SE1" : group.name,
                         value: group.delay.map { "\($0) мс" } ?? "—",
                         tint: (group.ok ?? false) ? .green : .orange)
                }
                Spacer(minLength: 0)
            }

            if let history = state?.history, history.count > 1 {
                uptimeBars(history)
            }

            HStack(spacing: 6) {
                Button {
                    Haptics.tap()
                    Task { await tools.doctorCheckNow() }
                } label: {
                    Text("Проверить")
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .foregroundStyle(accent)
                        .glassPill(tint: accent, active: false)
                }
                .buttonStyle(.plain)
                .disabled(tools.doctorWorking)

                Button {
                    Haptics.warning()
                    confirmRestart = true
                } label: {
                    Text("Перезапустить туннель")
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .foregroundStyle(.orange)
                        .glassPill(tint: .orange, active: false)
                }
                .buttonStyle(.plain)
                .disabled(tools.doctorWorking)

                Spacer(minLength: 0)
                if let restarts = state?.autoRestarts24h, restarts > 0 {
                    Text("авто-рестартов \(restarts)")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .glassCard(tint: stateColor)
        .task {
            if state == nil { await tools.loadDoctor() }
        }
        .confirmationDialog("Перезапустить cloudflared?", isPresented: $confirmRestart,
                            titleVisibility: .visible) {
            Button("Перезапустить", role: .destructive) {
                Task { await tools.restartTunnel() }
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Туннель к ПК и вход «с улицы» прервутся на несколько секунд.")
        }
    }

    private var groups: [DoctorGroup] {
        guard let list = state?.groups else { return [] }
        return list
    }

    private var stateColor: Color {
        switch state?.state ?? "" {
        case "ok": return .green
        case "warn": return .orange
        case "down": return .red
        default: return .secondary
        }
    }

    private var subtitle: String {
        guard let state else { return "читаю с роутера…" }
        switch state.state {
        case "ok": return "туннель и узлы в порядке · проверок \(state.checks24h ?? 0)"
        case "warn": return "часть проверок не прошла · проблем \(state.badChecks24h ?? 0)"
        case "down": return "туннель не отвечает"
        default: return "нет данных"
        }
    }

    private var cfText: String {
        guard let cf = state?.cf else { return "—" }
        if cf.ok == true {
            if let ms = cf.ms { return "\(ms) мс" }
            return "жив"
        }
        return "нет"
    }

    private func chip(title: String, value: String, tint: Color) -> some View {
        VStack(spacing: 1) {
            Text(title)
                .font(.system(size: 8.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.04),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    /// 24 часа проверок: зелёная полоска — всё хорошо, оранжевая — сбой.
    private func uptimeBars(_ history: [DoctorPoint]) -> some View {
        let points = Array(history.suffix(36))
        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(points) { point in
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(point.isGood ? Color.green.opacity(0.85) : Color.orange.opacity(0.9))
                        .frame(height: point.isGood ? 10 : 16)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 16, alignment: .bottom)
            HStack {
                Text("−24 ч")
                    .font(.system(size: 8))
                    .foregroundStyle(.tertiary)
                Spacer()
                Text("сейчас")
                    .font(.system(size: 8))
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

// MARK: - Графики температуры, CPU, RAM и SSD за 24 часа

struct MetricsHistoryCard: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings

    private enum Metric: String, CaseIterable, Identifiable {
        case routerTemp
        case pcTemp
        case ram
        case ssd

        var id: String { rawValue }

        var title: String {
            switch self {
            case .routerTemp: return "Роутер"
            case .pcTemp: return "ПК"
            case .ram: return "RAM"
            case .ssd: return "SSD"
            }
        }

        var key: String {
            switch self {
            // JSONDecoder с convertFromSnakeCase превращает и ключи словаря series,
            // поэтому здесь уже camelCase.
            case .routerTemp: return "routerTemp"
            case .pcTemp: return "pcTemp"
            case .ram: return "ramPct"
            case .ssd: return "ssdFreeGb"
            }
        }

        /// Ключ в JSON до приведения к camelCase — на случай, если декодер
        /// оставит ключи словаря `series` как есть. Роутер отдаёт `ram_pct`
        /// и `ssd_free_gb` (проверено 09-12-2026).
        var snakeKey: String {
            switch self {
            case .routerTemp: return "router_temp"
            case .pcTemp: return "pc_temp"
            case .ram: return "ram_pct"
            case .ssd: return "ssd_free_gb"
            }
        }

        var unit: String {
            switch self {
            case .routerTemp, .pcTemp: return "°C"
            case .ram: return "%"
            case .ssd: return " ГБ"
            }
        }

        var tint: Color {
            switch self {
            case .routerTemp: return .green
            case .pcTemp: return .orange
            case .ram: return .blue
            case .ssd: return .purple
            }
        }
    }

    @State private var metric: Metric = .routerTemp

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    private var series: [MetricsSeriesPoint] {
        guard let all = tools.metrics?.series else { return [] }
        for key in [metric.key, metric.snakeKey] {
            if let list = all[key] { return list.filter { $0.v != nil } }
        }
        return []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "chart.xyaxis.line")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent)
                Text("За 24 часа")
                    .font(.system(size: 12, weight: .bold))
                if tools.isLoadingMetrics { ProgressView().scaleEffect(0.5).frame(width: 10, height: 10) }
                Spacer(minLength: 4)
                Text(latestText)
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(metric.tint)
            }

            Picker("Показатель", selection: $metric) {
                ForEach(Metric.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: metric) { _, _ in Haptics.tap() }

            if series.count > 1 {
                Chart(series) { point in
                    if let value = point.v {
                        AreaMark(
                            x: .value("Время", Date(timeIntervalSince1970: TimeInterval(point.ts))),
                            y: .value(metric.title, value)
                        )
                        .foregroundStyle(
                            LinearGradient(colors: [metric.tint.opacity(0.28), metric.tint.opacity(0.02)],
                                           startPoint: .top, endPoint: .bottom)
                        )
                        LineMark(
                            x: .value("Время", Date(timeIntervalSince1970: TimeInterval(point.ts))),
                            y: .value(metric.title, value)
                        )
                        .foregroundStyle(metric.tint)
                        .lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round))
                        .interpolationMethod(.catmullRom)
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                        AxisValueLabel(format: .dateTime.hour())
                            .font(.system(size: 8))
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                        AxisGridLine().foregroundStyle(Color.primary.opacity(0.06))
                        AxisValueLabel {
                            if let v = value.as(Double.self) {
                                Text("\(Int(v))\(metric.unit)")
                                    .font(.system(size: 8))
                            }
                        }
                    }
                }
                .frame(height: 118)

                HStack(spacing: 10) {
                    stat("мин", stats.min)
                    stat("сред", stats.avg)
                    stat("макс", stats.max)
                    Spacer(minLength: 0)
                    if let hint = tools.metrics?.hint, !hint.isEmpty {
                        Text(hint)
                            .font(.system(size: 8.5))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
            } else {
                HStack(spacing: 6) {
                    ProgressView().scaleEffect(0.6)
                    Text("История копится: точка раз в 5 минут")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 10)
            }
        }
        .glassCard(tint: accent)
        .task {
            if tools.metrics == nil { await tools.loadMetricsHistory() }
        }
    }

    private var latestText: String {
        guard let point = tools.metrics?.points?.last else { return "нет данных" }
        let value: Double?
        switch metric {
        case .routerTemp: value = point.routerTemp
        case .pcTemp: value = point.pcTemp
        case .ram: value = point.ramPct
        case .ssd: value = point.ssdFreeGb
        }
        guard let value else { return "—" }
        return String(format: "%.1f", value) + metric.unit
    }

    private var stats: (min: Double, avg: Double, max: Double) {
        let values = series.compactMap { $0.v }
        guard !values.isEmpty else { return (0, 0, 0) }
        let total = values.reduce(0, +)
        return (values.min() ?? 0, total / Double(values.count), values.max() ?? 0)
    }

    private func stat(_ title: String, _ value: Double) -> some View {
        HStack(spacing: 3) {
            Text(title)
                .font(.system(size: 8.5))
                .foregroundStyle(.tertiary)
            Text(String(format: "%.0f", value) + metric.unit)
                .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}

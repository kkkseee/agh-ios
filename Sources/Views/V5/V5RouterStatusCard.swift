import SwiftUI

// MARK: - v5.1: карточка «Роутер» на «Доме»
//
// Возвращает то, что в v4.2.4 было на экране «Роутер · Статус» и оказалось
// за тремя тапами: свободная RAM и Swap, живой CPU, uptime, точки служб,
// температура ПК и состояние входа с улицы. Источник тот же — `/cgi-bin/router_status`
// (плюс `proxy_doctor` для туннеля). Новых запросов карточка не делает:
// данные уже грузит «Дом».

struct V5RouterStatusCard: View {
    @EnvironmentObject var router: RouterClient
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings

    var onOpen: () -> Void

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }
    private var status: RouterStatus? { router.status }

    var body: some View {
        Button {
            Haptics.tap()
            onOpen()
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                header
                serviceDots
                if let line = tunnelLine { tunnelRow(line) }
                metrics
                ramBar
                pcRow
            }
            .padding(12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .glassCard(corner: 18, tint: accent, padding: 0)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Роутер: \(headerCaption)")
    }

    // MARK: - Шапка

    private var header: some View {
        HStack(spacing: 9) {
            ZStack {
                Circle().fill(accent.opacity(0.14)).frame(width: 30, height: 30)
                Image(systemName: "wifi.router.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accent)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text("Роутер")
                    .font(.system(size: 12.5, weight: .bold))
                Text(headerCaption)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if router.isLoadingStatus { ProgressView().scaleEffect(0.6).frame(width: 14, height: 14) }
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
    }

    /// «Flint 4 · 25 д 22 ч без перезагрузки» или честное «нет ответа».
    private var headerCaption: String {
        guard let status else {
            return route.reachable == false ? "нет связи с роутером" : "спрашиваю роутер…"
        }
        let up = uptimeShort(status)
        return up.isEmpty ? "Flint 4" : "Flint 4 · \(up) без перезагрузки"
    }

    @EnvironmentObject private var route: RouteManager

    // MARK: - Службы

    /// Что роутер реально отдаёт в `router_status.services`. Порядок — как на
    /// старом экране «Роутер»: OpenClash, Xray, AGH, Tailscale, Navidrome.
    /// `cloudflared` службой в `router_status` нет — туннель показывается отдельной
    /// строкой из `proxy_doctor.cf`, чтобы вход с улицы был виден честно.
    private var serviceItems: [ServiceDotRow.Item] {
        let order: [(String, String)] = [("openclash", "OpenClash"), ("xray", "Xray"),
                                         ("adguardhome", "AGH"), ("tailscale", "Tailscale"),
                                         ("navidrome", "Navidrome")]
        let raw = status?.services ?? []
        var items: [ServiceDotRow.Item] = []
        for (id, title) in order {
            if let svc = raw.first(where: { $0.id == id }) {
                items.append(.init(id: id, name: title, running: svc.running == true))
            }
        }
        return items
    }

    private var serviceDots: some View {
        Group {
            if status == nil {
                Text("Службы появятся, когда роутер ответит.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if serviceItems.isEmpty {
                Text("Роутер не прислал список служб.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ServiceDotRow(items: serviceItems)
                    .opacity(0.95)
            }
        }
    }

    // MARK: - Туннель «С улицы»

    private var tunnelLine: (text: String, tint: Color, icon: String)? {
        guard let cf = tools.doctor?.cf else {
            if tools.isLoadingDoctor { return ("Проверяю туннель…", .secondary, "arrow.triangle.2.circlepath") }
            return nil
        }
        if cf.ok == true {
            var parts: [String] = ["туннель жив"]
            if let ms = cf.ms { parts.append("\(ms) мс") }
            if let conn = cf.connections, !conn.isEmpty { parts.append("\(conn) соед.") }
            return (parts.joined(separator: " · "), .green, "cloud.fill")
        }
        let reason = (cf.error ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return (reason.isEmpty ? "туннель не отвечает" : "туннель: \(reason)", .orange, "cloud.slash")
    }

    private func tunnelRow(_ line: (text: String, tint: Color, icon: String)) -> some View {
        HStack(spacing: 5) {
            Image(systemName: line.icon)
                .font(.system(size: 9, weight: .semibold))
            Text("С улицы")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(line.text)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(line.tint)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
    }

    // MARK: - Три цифры

    private var metrics: some View {
        HStack(spacing: 8) {
            figure(title: "Свободно RAM",
                   value: mbText(status?.mem?.available_mb),
                   caption: ramCaption,
                   tint: ramTint)
            figure(title: "Загрузка CPU",
                   value: pctText(status?.cpu?.percent),
                   caption: "сейчас",
                   tint: cpuTint(status?.cpu?.percent))
            figure(title: "Swap",
                   value: mbText(status?.mem?.swap_free_mb),
                   caption: swapCaption,
                   tint: .teal)
        }
    }

    private func figure(title: String, value: String, caption: String,
                        tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(value)
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(caption)
                .font(.system(size: 8.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var ramCaption: String {
        guard let mem = status?.mem, let mb = mem.available_mb else { return "свободно" }
        if let total = mem.total_mb, total > 0 {
            return String(format: "из %.0f · занято %.0f%%", total, mem.used_pct ?? (100 - mb / total * 100))
        }
        return "свободно"
    }

    private var swapCaption: String {
        guard let mem = status?.mem else { return "свободно" }
        if let total = mem.swap_total_mb, total > 0 { return String(format: "из %.0f", total) }
        return "свободно"
    }

    /// ≥500 МБ — зелёный, 300–500 — жёлтый, <300 — красный: то же правило, что в build 41.
    private var ramTint: Color {
        guard let mb = status?.mem?.available_mb else { return .secondary }
        if mb >= 500 { return .green }
        if mb >= 300 { return .yellow }
        return .red
    }

    private func cpuTint(_ percent: Double?) -> Color {
        guard let percent else { return .secondary }
        if percent >= 85 { return .red }
        if percent >= 50 { return .orange }
        return .green
    }

    /// Полоска занятой памяти — чтобы запас читался с одного взгляда.
    private var ramBar: some View {
        Group {
            if let mem = status?.mem, let mb = mem.available_mb, let total = mem.total_mb, total > 0 {
                let used = max(0, min(1, 1 - mb / total))
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.08))
                        Capsule()
                            .fill(ramTint.opacity(0.85))
                            .frame(width: max(3, geo.size.width * used))
                    }
                }
                .frame(height: 4)
            }
        }
    }

    // MARK: - ПК

    private var pcRow: some View {
        HStack(spacing: 5) {
            Image(systemName: (status?.pc_online ?? false) ? "desktopcomputer" : "desktopcomputer.and.arrow.down")
                .font(.system(size: 9, weight: .semibold))
            Text("ПК")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(pcText)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle((status?.pc_online ?? false) ? Color.blue : Color.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            if let temp = status?.router_temp_c {
                Text(String(format: "CPU %.0f °C", temp))
                    .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(tempTint(temp))
            }
        }
    }

    private var pcText: String {
        guard let status else { return "—" }
        // `pc_online` — это «ПК на связи»; `age_sec` — сколько назад был отчёт.
        if status.pc_online == true, let temp = status.pc_temp_c {
            return String(format: "%.0f °C", temp)
        }
        if let age = status.pc_temp_age_sec, age > 0 { return "офлайн · \(ageText(age))" }
        return "офлайн"
    }

    private func tempTint(_ value: Double) -> Color {
        if value >= 80 { return .red }
        if value >= 70 { return .orange }
        return .green
    }

    // MARK: - Мелочи

    private func mbText(_ mb: Double?) -> String {
        guard let mb else { return "—" }
        return String(format: "%.0f МБ", mb)
    }

    private func pctText(_ percent: Double?) -> String {
        guard let percent else { return "—" }
        return String(format: "%.0f%%", percent)
    }

    private func uptimeShort(_ status: RouterStatus) -> String {
        guard let secs = status.router_uptime_sec ?? status.uptime_s else { return "" }
        let total = Int(secs)
        let days = total / 86400
        let hours = (total % 86400) / 3600
        if days > 0 { return "\(days) д \(hours) ч" }
        return "\(hours) ч \((total % 3600) / 60) мин"
    }

    private func ageText(_ seconds: Double) -> String {
        let s = Int(seconds)
        if s < 60 { return "\(s) с назад" }
        if s < 3600 { return "\(s / 60) мин назад" }
        return "\(s / 3600) ч назад"
    }
}

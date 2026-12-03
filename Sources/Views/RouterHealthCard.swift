import SwiftUI

// MARK: - v4.2.0: здоровье Flint 4 — CPU, SSD и индикаторы

/// Компактная карточка на «Обзоре»: температура CPU роутера, температура и износ
/// SSD Kingston XS2000 и переключатель LED на ночь. Любое поле может прийти
/// пустым — тогда показываем «—» и не рисуем ложных тревог.
struct RouterHealthCard: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }
    private var health: RouterHealth? { tools.routerHealth }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "thermometer.medium")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent)
                Text("Flint 4")
                    .font(.system(size: 12, weight: .bold))
                if tools.isLoadingHealth {
                    ProgressView().scaleEffect(0.5).frame(width: 10, height: 10)
                }
                Spacer(minLength: 4)
                ledControl
            }

            HStack(spacing: 8) {
                chip(title: "CPU",
                     value: health?.cpuTemp.map { String(format: "%.0f°C", $0) } ?? "—",
                     caption: cpuCaption,
                     tint: tempColor(health?.cpuTemp, warn: 70, hot: 80),
                     icon: "cpu")
                chip(title: "SSD",
                     value: health?.ssdTemp.map { String(format: "%.0f°C", $0) } ?? "—",
                     caption: health?.ssdTemp == nil ? "нет датчика" : "Kingston",
                     tint: tempColor(health?.ssdTemp, warn: 55, hot: 65),
                     icon: "externaldrive.fill")
                chip(title: "Износ",
                     value: health?.ssdWearPct.map { String(format: "%.0f%%", $0) } ?? "—",
                     caption: wearCaption,
                     tint: wearColor(health?.ssdWearPct),
                     icon: "chart.bar.fill")
            }
        }
        .glassCard(tint: accent)
        .task {
            // Тихий цикл: датчики не меняются каждую секунду, 30 с достаточно.
            while !Task.isCancelled {
                await tools.loadRouterHealth()
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
    }

    // MARK: LED

    private var ledControl: some View {
        HStack(spacing: 5) {
            if tools.ledBusy {
                ProgressView().scaleEffect(0.5).frame(width: 10, height: 10)
            } else {
                Image(systemName: (health?.ledEnabled ?? false) ? "lightbulb.fill" : "lightbulb.slash")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle((health?.ledEnabled ?? false) ? accent : .secondary)
            }
            Text("LED")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            Toggle("", isOn: Binding(
                get: { health?.ledEnabled ?? false },
                set: { value in Task { await tools.setRouterLED(value) } }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
            .tint(accent)
            .disabled(tools.ledBusy || health?.ledEnabled == nil)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .glassPill(tint: accent, active: health?.ledEnabled == true)
    }

    // MARK: Плитки

    private func chip(title: String, value: String, caption: String,
                      tint: Color, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 8.5, weight: .semibold))
                Text(title).font(.system(size: 9, weight: .medium))
            }
            .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(caption)
                .font(.system(size: 8.5))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(Color.primary.opacity(0.04),
                    in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private var cpuCaption: String {
        guard let t = health?.cpuTemp else { return "нет датчика" }
        if t >= 80 { return "горячо" }
        if t >= 70 { return "тепло" }
        return "норма"
    }

    private var wearCaption: String {
        guard let w = health?.ssdWearPct else { return "нет данных" }
        if w < 5 { return "как новый" }
        if w < 20 { return "норма" }
        return "следить"
    }

    private func tempColor(_ value: Double?, warn: Double, hot: Double) -> Color {
        guard let value else { return .secondary }
        if value >= hot { return .red }
        if value >= warn { return .orange }
        return .green
    }

    private func wearColor(_ value: Double?) -> Color {
        guard let value else { return .secondary }
        if value >= 20 { return .orange }
        if value >= 5 { return .green }
        return .secondary
    }
}

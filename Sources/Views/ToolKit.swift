import SwiftUI

// MARK: - Кнопка с подсказкой

/// Кнопка, которая при включённых подсказках сначала объясняет, что делает,
/// и только потом выполняется. Опасные действия подтверждаются всегда.
struct HintedButton<Label: View>: View {
    let title: String
    let explain: String
    var danger: Bool = false
    var confirmTitle: String = "Выполнить"
    let action: () -> Void
    @ViewBuilder var label: () -> Label

    @AppStorage("agh_button_hints") private var hints: Bool = true
    @State private var showing = false

    var body: some View {
        Button {
            if hints || danger {
                showing = true
            } else {
                action()
            }
        } label: {
            label()
        }
        .alert(title, isPresented: $showing) {
            Button(confirmTitle) { action() }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text(explain)
        }
    }
}

// MARK: - Заголовок секции

struct ToolSectionHeader: View {
    let title: String
    var icon: String? = nil
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 6) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(tint)
            }
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
    }
}

// MARK: - Плитка показателя

struct StatTile: View {
    let title: String
    let value: String
    var caption: String? = nil
    var tint: Color = .accentColor
    var icon: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(tint)
                }
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text(value)
                .font(.system(size: 19, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let caption {
                Text(caption)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .glassCard(corner: 14, tint: tint, padding: 0)
    }
}

// MARK: - Строка «ключ — значение»

struct InfoRow: View {
    let name: String
    let value: String
    var tint: Color? = nil
    var mono: Bool = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(name)
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 12.5, weight: .semibold,
                              design: mono ? .monospaced : .default))
                .foregroundStyle(tint ?? Color.primary)
                .multilineTextAlignment(.trailing)
                .lineLimit(3)
        }
    }
}

// MARK: - Карточка модуля

struct ModuleCard: View {
    let title: String
    let subtitle: String
    let icon: String
    var tint: Color = .accentColor
    var badge: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint)
                Spacer(minLength: 0)
                if let badge, !badge.isEmpty {
                    Text(badge)
                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .foregroundStyle(tint)
                        .background(tint.opacity(0.16), in: Capsule())
                }
            }
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Text(subtitle)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
        .padding(11)
        .glassCard(corner: 18, tint: tint, padding: 0)
    }
}

// MARK: - Дата и время

enum ToolFormat {
    static func time(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f.string(from: date)
    }

    static func dayTime(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "dd.MM HH:mm"
        return f.string(from: date)
    }

    static func bytes(_ value: Int) -> String {
        let units = ["Б", "КБ", "МБ", "ГБ", "ТБ"]
        var v = Double(value)
        var i = 0
        while v >= 1024 && i < units.count - 1 {
            v /= 1024
            i += 1
        }
        return i == 0 ? "\(Int(v)) \(units[i])" : String(format: "%.1f %@", v, units[i])
    }

    static func rate(_ bytesPerSec: Int) -> String {
        bytes(bytesPerSec) + "/с"
    }

    static func left(_ seconds: Int) -> String {
        if seconds <= 0 { return "0:00" }
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        let s = seconds % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }
}

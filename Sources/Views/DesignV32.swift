import SwiftUI

// MARK: - v3.2: скелетоны и мелкие детали «как в Apple»

/// Серая заглушка с мягким бликом — пока данные ещё едут.
struct SkeletonRow: View {
    var height: CGFloat = 44
    @State private var phase: CGFloat = -1

    var body: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color.primary.opacity(0.06))
            .frame(height: height)
            .overlay(
                GeometryReader { geo in
                    LinearGradient(
                        colors: [.clear, Color.white.opacity(0.22), .clear],
                        startPoint: .leading, endPoint: .trailing
                    )
                    .frame(width: geo.size.width * 0.45)
                    .offset(x: phase * geo.size.width)
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            )
            .onAppear {
                withAnimation(.linear(duration: 1.25).repeatForever(autoreverses: false)) {
                    phase = 1.15
                }
            }
    }
}

/// Живая точка: пульсирует, когда данные обновляются в реальном времени.
struct PulseDot: View {
    var color: Color = .green
    var size: CGFloat = 7
    @State private var on = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .overlay(
                Circle()
                    .stroke(color.opacity(0.45), lineWidth: 1)
                    .scaleEffect(on ? 2.1 : 1)
                    .opacity(on ? 0 : 1)
            )
            .onAppear {
                withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) {
                    on = true
                }
            }
    }
}

/// Компактная «таблетка» для тумблера в карточке устройства.
struct QuickToggle: View {
    let title: String
    let icon: String
    let on: Bool
    let tint: Color
    var busy: Bool = false
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 4) {
                if busy {
                    ProgressView().scaleEffect(0.55).frame(width: 10, height: 10)
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 9.5, weight: .bold))
                }
                Text(title)
                    .font(.system(size: 9.5, weight: .bold))
                    .lineLimit(1)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3.5)
            .foregroundStyle(on ? tint : Color.secondary)
            .background((on ? tint.opacity(0.16) : Color.primary.opacity(0.06)),
                        in: Capsule())
            .overlay(Capsule().strokeBorder(on ? tint.opacity(0.35) : .clear, lineWidth: 0.8))
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }
}

/// Кнопка-шеврон для сворачивания секции — так же, как в карточках
/// OpenClash и Xray; состояние помнит `@AppStorage` вызывающего экрана.
struct CollapseChevron: View {
    @Binding var collapsed: Bool

    var body: some View {
        Button {
            Haptics.tap()
            withAnimation(.easeInOut(duration: 0.22)) { collapsed.toggle() }
        } label: {
            Image(systemName: collapsed ? "chevron.down" : "chevron.up")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 26)
                .background(Color.primary.opacity(0.07), in: Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(collapsed ? "Развернуть" : "Свернуть")
    }
}

/// Строка-подсказка свёрнутой секции: сколько всего внутри и что она закрыта.
struct CollapsedHint: View {
    let text: String
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "rectangle.compress.vertical")
                .font(.system(size: 10, weight: .semibold))
            Text(text)
                .font(.system(size: 10.5, weight: .medium))
            Spacer(minLength: 0)
            Text("свёрнуто")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
        }
        .foregroundStyle(tint)
        .padding(.vertical, 2)
    }
}

/// Карточка-секция с заголовком и стеклянной подложкой — общий вид экранов v3.2.
struct GlassSection<Content: View>: View {
    let title: String
    var icon: String? = nil
    var tint: Color = .secondary
    var corner: CGFloat = 20
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ToolSectionHeader(title: title, icon: icon, tint: tint)
            content()
        }
        .padding(12)
        .glassCard(corner: corner, padding: 0)
    }
}

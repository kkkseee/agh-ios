import SwiftUI
import UIKit

// MARK: - Тактильный отклик

/// Лёгкий тактильный отклик на важные действия: переключение VPN, пауза блокировки,
/// сброс DNS-кэша, выбор сервера. Вызывается из любых мест, где нужно «щелкнуть».
enum Haptics {
    static func tap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    static func select() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.9)
    }

    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    static func warning() {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }

    static func error() {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }
}

// MARK: - Мягкий фон со свечением

/// Многослойный фон: базовый градиент темы + два мягких световых пятна.
/// Работает и в светлой, и в тёмной теме, не мешает читаемости.
struct AuroraBackground: View {
    var accent: Color = Color(red: 0.41, green: 0.76, blue: 0.49)
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // v3.3.3: без GeometryReader. Фоновый градиент не должен зависеть от
        // размера контейнера — иначе он пересчитывает блики на каждом изменении
        // размера списка и экран дёргается при прокрутке.
        ZStack {
            LinearGradient(
                colors: scheme == .dark
                    ? [Color(red: 0.05, green: 0.06, blue: 0.09),
                       Color(red: 0.09, green: 0.10, blue: 0.14),
                       Color(red: 0.04, green: 0.05, blue: 0.07)]
                    : [Color(red: 0.96, green: 0.97, blue: 0.99),
                       Color(red: 0.92, green: 0.95, blue: 0.98),
                       Color(red: 0.97, green: 0.96, blue: 0.99)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Circle()
                .fill(accent.opacity(scheme == .dark ? 0.30 : 0.20))
                .frame(width: 420, height: 420)
                .blur(radius: 90)
                .offset(x: -110, y: -240)

            Circle()
                .fill(Color(red: 0.36, green: 0.55, blue: 0.98)
                    .opacity(scheme == .dark ? 0.22 : 0.16))
                .frame(width: 380, height: 380)
                .blur(radius: 100)
                .offset(x: 130, y: 250)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        // Один раз растрируем свечение на GPU: блюры больше не пересчитываются каждый кадр.
        .drawingGroup()
        .allowsHitTesting(false)
    }
}

// MARK: - Стеклянная карточка

/// v6.38: статичная «замороженная» подложка стекла вместо живого `.ultraThinMaterial`.
///
/// Материал — это backdrop-блюр, который UIKit пересчитывает на каждом кадре
/// прокрутки: по одному на каждую карточку и капсулу (в приложении 300+ карточек
/// и 160+ капсул). Под ними — плавный градиент Aurora, для которого блюр почти
/// неотличим от полупрозрачной заливки, зато стоит в разы дешевле и держит 120 Гц.
/// Цвет подобран как усреднённый результат прежнего материала поверх Aurora,
/// поэтому светлая/тёмная тема и фирменный «стеклянный» вид сохраняются.
enum GlassFill {
    static func card(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.11, green: 0.12, blue: 0.16).opacity(0.72)
            : Color.white.opacity(0.62)
    }

    static func pill(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.13, green: 0.14, blue: 0.18).opacity(0.78)
            : Color.white.opacity(0.70)
    }
}

struct GlassCardModifier: ViewModifier {
    var corner: CGFloat = 20
    var tint: Color?
    var padding: CGFloat = 14
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        content
            .padding(padding)
            .background {
                ZStack {
                    shape.fill(GlassFill.card(scheme))
                    if let tint {
                        shape.fill(tint.opacity(0.10))
                    }
                    shape.fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.10), Color.white.opacity(0.01)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                }
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.35), Color.primary.opacity(0.12)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
            }
            // v6.38: тень легче (8 вместо 14) — та же мягкая глубина, меньше offscreen-рендера.
            .shadow(color: Color.black.opacity(0.08), radius: 8, x: 0, y: 3)
    }
}

extension View {
    /// Стеклянная полупрозрачная карточка со скруглением 20 и тонкой светящейся обводкой.
    func glassCard(corner: CGFloat = 20, tint: Color? = nil, padding: CGFloat = 14) -> some View {
        modifier(GlassCardModifier(corner: corner, tint: tint, padding: padding))
    }

    /// Стеклянная капсула для чипов и маленьких кнопок.
    func glassPill(tint: Color? = nil, active: Bool = false) -> some View {
        modifier(GlassPillModifier(tint: tint, active: active))
    }

    /// Прозрачный фон списка, чтобы сквозь него было видно свечение.
    func glassListBackground() -> some View {
        scrollContentBackground(.hidden)
    }

    /// 6.12: edge-to-edge фон Aurora в нативном контейнере `NavigationStack`.
    ///
    /// iOS 18+ (включая iOS 26/27 с Liquid Glass): `containerBackground(for: .navigation)`
    /// кладёт градиент в контейнер навигации — он тянется под прозрачную шапку
    /// и до самого края экрана за плавающим Liquid Glass таббаром, остаётся
    /// неподвижным при переходах и не мешает системным барам оставаться
    /// стеклянными (никаких custom toolbar/tabBar background). Обычный
    /// `.background(...)` на `ScrollView`/`List` обрезался по safe area —
    /// отсюда были белые полосы сверху и снизу (IMG_1662).
    @ViewBuilder
    func auroraNavigationBackground(accent: Color, opacity: Double = 0.9, base: Color? = nil) -> some View {
        if #available(iOS 18.0, *) {
            containerBackground(for: .navigation) {
                ZStack {
                    if let base { base }
                    AuroraBackground(accent: accent).opacity(opacity)
                }
            }
        } else {
            background {
                ZStack {
                    if let base { base }
                    AuroraBackground(accent: accent).opacity(opacity)
                }
                .ignoresSafeArea()
            }
        }
    }

    /// 6.12: убрать системную белую подложку контейнера `NavigationStack`,
    /// когда Aurora-фон уже лежит под всем экраном (например, у «Журнала»
    /// над стеком своя шапка). На iOS 17 — прежний `.background`.
    @ViewBuilder
    func auroraNavigationClear(accent: Color, opacity: Double = 0.9) -> some View {
        if #available(iOS 18.0, *) {
            containerBackground(Color.clear, for: .navigation)
        } else {
            background(AuroraBackground(accent: accent).opacity(opacity))
        }
    }

    /// 6.13: мягкий верхний edge-эффект прокрутки в стиле Liquid Glass (iOS 26+).
    /// На iOS 27 система по умолчанию рисует под навигационным заголовком
    /// жёсткую почти белую полосу с резкой границей (IMG_1672, вкладка «Другое»).
    /// Явно выбираем `.soft` — плавное затухание без линии; системный Liquid
    /// Glass баров и таббара не трогаем (никаких toolbarBackground).
    /// На iOS 17–25 такого эффекта нет — возвращаем вид как есть.
    @ViewBuilder
    func softTopScrollEdgeEffect() -> some View {
        if #available(iOS 26.0, *) {
            scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            self
        }
    }

    /// Лёгкая подложка строки списка: без материала и теней — сотни строк
    /// скроллятся плавно на 120 Гц.
    func listRowSurface(corner: CGFloat = 12, tint: Color? = nil, active: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        return self
            .background {
                shape.fill(active ? Color.primary.opacity(0.08) : Color.primary.opacity(0.04))
            }
            .overlay {
                shape.strokeBorder(tint?.opacity(active ? 0.40 : 0.0) ?? Color.primary.opacity(0.05),
                                   lineWidth: 0.7)
            }
    }
}

struct GlassPillModifier: ViewModifier {
    var tint: Color?
    var active: Bool
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let color = tint ?? .accentColor
        content
            .background {
                // v6.38: статичная заливка вместо живого материала (см. GlassFill).
                Capsule().fill(GlassFill.pill(scheme))
                Capsule().fill(color.opacity(active ? 0.24 : 0.08))
            }
            .overlay {
                Capsule().strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.40), color.opacity(active ? 0.45 : 0.18)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
            }
    }
}

// MARK: - Кольцо процента блокировки

struct RingMeter: View {
    var value: Double            // 0…100
    var tint: Color = .green
    var lineWidth: CGFloat = 12
    var size: CGFloat = 116
    var caption: String? = nil
    var detail: String? = nil

    @Environment(\.colorScheme) private var scheme

    private var clamped: Double { min(max(value, 0), 100) }

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: lineWidth)

            Circle()
                .trim(from: 0, to: CGFloat(clamped / 100))
                .stroke(
                    AngularGradient(
                        colors: [tint.opacity(0.55), tint, tint.opacity(0.85)],
                        center: .center
                    ),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .shadow(color: tint.opacity(0.40), radius: 4)
                .animation(.easeInOut(duration: 0.6), value: clamped)

            VStack(spacing: 1) {
                Text(String(format: "%.0f%%", clamped))
                    .font(.system(size: size * 0.26, weight: .bold, design: .rounded))
                    .monospacedDigit()
                if let caption {
                    Text(caption)
                        .font(.system(size: size * 0.10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                if let detail {
                    Text(detail)
                        .font(.system(size: size * 0.09, weight: .semibold))
                        .foregroundStyle(tint)
                        .monospacedDigit()
                }
            }
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Бейдж диапазона Wi-Fi и сила сигнала

struct BandBadge: View {
    let band: String            // "2.4G" | "5G" | "6G" | "LAN"

    private var color: Color {
        switch band.uppercased() {
        case "2.4G": return Color(red: 0.95, green: 0.66, blue: 0.20)
        case "5G": return Color(red: 0.32, green: 0.66, blue: 0.98)
        case "6G": return Color(red: 0.62, green: 0.44, blue: 0.98)
        case "LAN": return Color(red: 0.36, green: 0.72, blue: 0.48)
        default: return .secondary
        }
    }

    var body: some View {
        Text(band)
            .font(.system(size: 9.5, weight: .bold, design: .rounded))
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(color.opacity(0.20), in: Capsule())
            .overlay(Capsule().strokeBorder(color.opacity(0.45), lineWidth: 0.7))
            .foregroundStyle(color)
    }
}

struct SignalBars: View {
    let dbm: Double?            // -30 (отлично) … -90 (плохо)

    private var level: Int {
        guard let dbm else { return 0 }
        switch dbm {
        case let v where v >= -55: return 4
        case let v where v >= -67: return 3
        case let v where v >= -78: return 2
        case let v where v >= -88: return 1
        default: return 0
        }
    }

    private var color: Color {
        switch level {
        case 4: return .green
        case 3: return .green.opacity(0.85)
        case 2: return .orange
        case 1: return .red
        default: return .secondary
        }
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 1.6) {
            ForEach(0..<4, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(i < level ? color : Color.primary.opacity(0.15))
                    .frame(width: 2.6, height: 4 + CGFloat(i) * 2.6)
            }
        }
        .frame(height: 12, alignment: .bottom)
    }
}

// MARK: - Строка статуса служб

struct ServiceDotRow: View {
    struct Item: Identifiable {
        let id: String
        let name: String
        let running: Bool
    }

    let items: [Item]

    var body: some View {
        HStack(spacing: 10) {
            ForEach(items) { item in
                HStack(spacing: 4) {
                    Circle()
                        .fill(item.running ? Color.green : Color.red)
                        .frame(width: 7, height: 7)
                        .shadow(color: (item.running ? Color.green : Color.red).opacity(0.6), radius: 3)
                    Text(item.name)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(item.running ? Color.primary : Color.secondary)
                        .lineLimit(1)
                }
            }
        }
    }
}

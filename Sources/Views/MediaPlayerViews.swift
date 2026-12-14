import AVKit
import AVFoundation
import MediaPlayer
import SwiftUI
import UIKit

// MARK: - AirPlay

/// Системная кнопка AirPlay: в один тап звук/видео уходит на HomePod или Apple TV.
struct AirPlayButton: UIViewRepresentable {
    var tint: UIColor = .white
    var activeTint: UIColor = .systemBlue

    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = tint
        view.activeTintColor = activeTint
        view.prioritizesVideoDevices = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {
        view.tintColor = tint
        view.activeTintColor = activeTint
    }
}

// MARK: - Бейдж качества

struct QualityBadge: View {
    let quality: AudioQuality?
    var tint: Color = .teal
    var compact = false

    var body: some View {
        if let quality, !quality.shortText.isEmpty {
            HStack(spacing: 4) {
                Image(systemName: quality.isHiRes ? "waveform.path.ecg" : "waveform")
                    .font(.system(size: compact ? 8.5 : 10, weight: .bold))
                Text(quality.shortText)
                    .font(.system(size: compact ? 9 : 11.5, weight: .semibold))
                    .lineLimit(1)
                if quality.isHiRes {
                    Text("Hi-Res")
                        .font(.system(size: compact ? 7.5 : 9, weight: .heavy))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Color.yellow.opacity(0.25), in: Capsule())
                }
            }
            .foregroundStyle(tint)
            .padding(.horizontal, compact ? 5 : 8)
            .padding(.vertical, compact ? 2 : 4)
            .background(tint.opacity(0.14), in: Capsule())
            .overlay(Capsule().strokeBorder(tint.opacity(0.3), lineWidth: 0.7))
        }
    }
}

// MARK: - Обложка

/// Обложка трека: реальная картинка из папки или аккуратная заглушка.
struct ArtworkView: View {
    let image: UIImage?
    let tint: Color
    var corner: CGFloat = 20
    var isVideo = false
    var playing = false

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                LinearGradient(colors: [tint.opacity(0.85), tint.opacity(0.35), Color.black.opacity(0.35)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: isVideo ? "film.fill" : "music.note")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .symbolEffect(.pulse, isActive: playing)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.7)
        )
    }
}

// MARK: - Полоса перемотки

struct SeekBar: View {
    let value: Double
    let total: Double
    var tint: Color = .teal
    let onScrub: (Double) -> Void
    @State private var dragValue: Double?

    var body: some View {
        GeometryReader { geo in
            let shown = dragValue ?? value
            let fraction = total > 0 ? max(0, min(1, shown / total)) : 0
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.13))
                    .frame(height: 5)
                Capsule()
                    .fill(tint)
                    .frame(width: max(0, fraction * geo.size.width), height: 5)
                Circle()
                    .fill(Color.white)
                    .frame(width: dragValue == nil ? 11 : 15,
                           height: dragValue == nil ? 11 : 15)
                    .shadow(color: tint.opacity(0.45), radius: 4)
                    .offset(x: max(0, fraction * geo.size.width) - (dragValue == nil ? 5.5 : 7.5))
            }
            .frame(height: 24)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        guard total > 0, geo.size.width > 0 else { return }
                        let part = max(0, min(1, drag.location.x / geo.size.width))
                        dragValue = part * total
                    }
                    .onEnded { drag in
                        guard total > 0, geo.size.width > 0 else { dragValue = nil; return }
                        let part = max(0, min(1, drag.location.x / geo.size.width))
                        dragValue = nil
                        Haptics.select()
                        onScrub(part * total)
                    }
            )
        }
        .frame(height: 24)
    }
}

// MARK: - Мини-плеер

/// Тонкая полоска прогресса мини-плеера — ровно 2 px.
/// У неё свой `@ObservedObject clock`, поэтому тик каждые 0.5 с перерисовывает
/// только её, а не всю плашку с обложкой и кнопками.
struct MiniProgressBar: View {
    @ObservedObject var clock: PlaybackClock
    var tint: Color

    var body: some View {
        GeometryReader { geo in
            let fraction = clock.duration > 0
                ? max(0, min(1, clock.position / clock.duration)) : 0
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.primary.opacity(0.07))
                Rectangle().fill(tint.opacity(0.9))
                    .frame(width: geo.size.width * fraction)
            }
        }
        .frame(height: 2)
    }
}

/// Плавающий мини-плеер: стеклянная капсула с обложкой, названием и двумя
/// кнопками — как в Apple Music. Тап по любой области раскрывает полный
/// плеер; кнопки ловят только свой тап.
struct MiniPlayerBar: View {
    @ObservedObject private var player = MediaPlayer.shared
    @EnvironmentObject var theme: ThemeSettings
    @State private var showPlayer = false
    /// Сколько отступить от низа экрана: 50 pt на вкладках с системным TabView,
    /// 4 pt там, где TabView нет (вкладка «Роутер», файловый менеджер).
    var tabBarInset: CGFloat = 4

    private var tint: Color { theme.button ?? theme.accent ?? Color(red: 0.20, green: 0.66, blue: 0.72) }

    var body: some View {
        if let item = player.current {
            HStack(spacing: 11) {
                ArtworkView(image: player.artwork, tint: tint, corner: 9,
                            isVideo: item.isVideo, playing: player.isPlaying)
                    .frame(width: 38, height: 38)

                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .foregroundStyle(.primary)
                    HStack(spacing: 5) {
                        if player.sleepText != nil {
                            Image(systemName: "moon.zzz.fill")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(tint)
                        }
                        Text(player.sleepText ?? item.subtitleText)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        if item.isAudio, let quality = player.quality,
                           !quality.compactText.isEmpty {
                            Text(quality.compactText)
                                .font(.system(size: 8.5, weight: .bold, design: .rounded))
                                .foregroundStyle(tint)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                }

                Spacer(minLength: 4)

                Button {
                    player.toggle()
                } label: {
                    ZStack {
                        if player.isBuffering {
                            ProgressView().scaleEffect(0.55).frame(width: 30, height: 34)
                        } else {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(.primary)
                                .frame(width: 30, height: 34)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    Haptics.tap()
                    player.next()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.primary.opacity(0.75))
                        .frame(width: 28, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(player.queue.count < 2)
            }
            .padding(.leading, 7)
            .padding(.trailing, 12)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(alignment: .bottom) {
                MiniProgressBar(clock: MediaPlayer.shared.clock, tint: tint)
                    .opacity(0.75)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 1)
                    .allowsHitTesting(false)
            }
            .overlay(
                Capsule().strokeBorder(
                    LinearGradient(colors: [Color.white.opacity(0.35), tint.opacity(0.18)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 0.9)
            )
            .shadow(color: .black.opacity(0.20), radius: 16, y: 8)
            .contentShape(Capsule())
            .onTapGesture {
                Haptics.tap()
                showPlayer = true
            }
            // Остановка плеера целиком — долгим нажатием, чтобы капсула
            // оставалась чистой: обложка, название, пауза и «вперёд».
            .contextMenu {
                Button {
                    Haptics.warning()
                    player.stop()
                } label: { Label("Остановить плеер", systemImage: "stop.fill") }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, tabBarInset)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            // Нативный sheet: смахивание вниз работает в любой точке экрана.
            // Системный индикатор скрыт — у плеера свой аккуратный язычок.
            .sheet(isPresented: $showPlayer) {
                NowPlayingView()
                    .environmentObject(theme)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.hidden)
                    .presentationCornerRadius(28)
                    .presentationBackground { Color.black }
            }
        }
    }
}

// MARK: - Палитра обложки (живой фон плеера)

/// Три цвета текущей обложки: основа и акценты живого фона.
enum ArtworkPalette {
    struct Palette: Equatable {
        var primary: UIColor
        var secondary: UIColor
        var tertiary: UIColor
    }

    /// Палитра обложки. Кэша по ключу трека больше нет: палитра считалась от пустой
    /// или ещё прошлой обложки и потом отдавалась как готовая, поэтому цвета не менялись.
    /// Функция зовётся только на смену трека и на приход обложки (не каждый кадр),
    /// так что 24×24 пикселя считаются заново без какой-либо заметной нагрузки.
    static func palette(for image: UIImage?) -> Palette? {
        guard let image else { return nil }
        return extract(from: image)
    }

    /// Доминирующие цвета обложки: 24×24 пикселя, 12 секторов оттенка.
    static func extract(from image: UIImage) -> Palette? {
        guard let cg = image.cgImage else { return nil }
        let side = 24
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: side, height: side,
                                      bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return nil }
        context.interpolationQuality = .low
        context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
        let pixels = data.bindMemory(to: UInt8.self, capacity: side * side * 4)

        var buckets = [(r: Double, g: Double, b: Double, weight: Double, hue: Double)?](
            repeating: nil, count: 12
        )
        for index in stride(from: 0, to: side * side * 4, by: 4) {
            let r = Double(pixels[index]) / 255
            let g = Double(pixels[index + 1]) / 255
            let b = Double(pixels[index + 2]) / 255
            var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
            UIColor(red: r, green: g, blue: b, alpha: 1)
                .getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
            guard brightness > 0.08 else { continue }
            let weight = Double(saturation) * Double(brightness) + 0.06
            let slot = min(11, max(0, Int(Double(hue) * 12)))
            if let old = buckets[slot] {
                buckets[slot] = (old.r + r, old.g + g, old.b + b, old.weight + weight, old.hue)
            } else {
                buckets[slot] = (r, g, b, weight, Double(hue))
            }
        }

        var scored: [(color: UIColor, hue: Double, score: Double)] = []
        for bucket in buckets {
            guard let bucket, bucket.weight > 0.01 else { continue }
            let color = UIColor(red: bucket.r / bucket.weight,
                                green: bucket.g / bucket.weight,
                                blue: bucket.b / bucket.weight,
                                alpha: 1)
            scored.append((color, bucket.hue, bucket.weight))
        }
        scored.sort { $0.score > $1.score }
        guard let first = scored.first else { return nil }

        // Второй и третий — другие оттенки (не ближе 18°), иначе поворот по кругу.
        var picked: [Double] = [first.hue]
        for candidate in scored.dropFirst() where picked.count < 3 {
            if picked.allSatisfy({ hueDistance($0, candidate.hue) > 0.05 }) {
                picked.append(candidate.hue)
            }
        }
        let colors: [UIColor] = scored.prefix(3).map { $0.color }
        while picked.count < 3 {
            picked.append((picked.last ?? first.hue) + 0.11)
        }
        let base = colors.isEmpty ? [first.color] : colors
        return Palette(primary: glow(base[0], brightness: 0.72),
                       secondary: glow(base.count > 1 ? base[1] : base[0], brightness: 0.62, shift: picked[1]),
                       tertiary: glow(base.count > 2 ? base[2] : base[0], brightness: 0.56, shift: picked[2]))
    }

    private static func hueDistance(_ a: Double, _ b: Double) -> Double {
        let raw = abs(a - b).truncatingRemainder(dividingBy: 1)
        return min(raw, 1 - raw)
    }

    /// Цвет для свечения: не чёрный и не серый, слегка приподнятая яркость.
    private static func glow(_ color: UIColor, brightness: CGFloat, shift: Double? = nil) -> UIColor {
        var hue: CGFloat = 0, saturation: CGFloat = 0, value: CGFloat = 0, alpha: CGFloat = 0
        color.getHue(&hue, saturation: &saturation, brightness: &value, alpha: &alpha)
        let finalHue = shift.map { CGFloat($0.truncatingRemainder(dividingBy: 1)) } ?? hue
        return UIColor(hue: finalHue,
                       saturation: min(0.92, max(0.42, saturation)),
                       brightness: brightness,
                       alpha: 1)
    }
}

/// Живой переливающийся фон: тёмная база, MeshGradient из цветов обложки (iOS 18)
/// и три медленно плывущих пятна. Меняется вместе с треком.
struct PlayerBackdrop: View {
    let palette: ArtworkPalette.Palette?
    let tint: Color
    @State private var drift = false
    @State private var breathe = false

    private var base: Color { Color(red: 0.04, green: 0.045, blue: 0.06) }
    private var primary: Color { palette.map { Color($0.primary) } ?? tint }
    private var secondary: Color { palette.map { Color($0.secondary) } ?? tint.opacity(0.85) }
    private var tertiary: Color {
        palette.map { Color($0.tertiary) } ?? Color(red: 0.28, green: 0.20, blue: 0.52)
    }

    var body: some View {
        ZStack {
            // Сплошная непрозрачная основа: экран под плеером не просвечивает.
            base
            if #available(iOS 18.0, *) {
                mesh
            }
            GeometryReader { geo in
                ZStack {
                    Circle()
                        .fill(primary.opacity(0.52))
                        .frame(width: geo.size.width * 1.15)
                        .blur(radius: 105)
                        .offset(x: geo.size.width * (drift ? -0.34 : -0.10),
                                y: geo.size.height * (drift ? -0.26 : -0.04))
                    Circle()
                        .fill(secondary.opacity(0.40))
                        .frame(width: geo.size.width * 0.95)
                        .blur(radius: 115)
                        .offset(x: geo.size.width * (drift ? 0.34 : 0.14),
                                y: geo.size.height * (drift ? 0.22 : 0.40))
                    Circle()
                        .fill(tertiary.opacity(0.34))
                        .frame(width: geo.size.width * 0.8)
                        .blur(radius: 125)
                        .offset(x: geo.size.width * (drift ? -0.18 : 0.28),
                                y: geo.size.height * (drift ? 0.44 : 0.08))
                    LinearGradient(colors: [.black.opacity(0.10), .black.opacity(0.55)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .opacity(breathe ? 1 : 0.78)
                .animation(.easeInOut(duration: 7.5).repeatForever(autoreverses: true), value: breathe)
                .onAppear {
                    withAnimation(.easeInOut(duration: 16).repeatForever(autoreverses: true)) {
                        drift = true
                    }
                    breathe = true
                }
            }
            .ignoresSafeArea()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        // v4.1.5: смена палитры всегда плавно (0.8 с), даже если картинка пришла
        // посреди трека или трек переключили в открытом плеере.
        .animation(.easeInOut(duration: 0.8), value: palette)
    }

    /// Многоцветная сетка из цветов обложки — половина «переливания». iOS 18+.
    @available(iOS 18.0, *)
    private var mesh: some View {
        MeshGradient(width: 3, height: 3,
                     points: [[0, 0], [0.5, 0], [1, 0],
                              [0, 0.55], [0.5, 0.45], [1, 0.5],
                              [0, 1], [0.5, 1], [1, 1]],
                     colors: [primary, secondary, primary,
                              tertiary, primary, secondary,
                              tertiary, primary, secondary])
            .opacity(breathe ? 0.42 : 0.28)
            .blur(radius: 55)
            .blendMode(.plusLighter)
            .animation(.easeInOut(duration: 9).repeatForever(autoreverses: true), value: breathe)
            .ignoresSafeArea()
    }
}

// MARK: - Бегущая строка названия

/// Название трека в одну строку: короткое стоит на месте, длинное плавно
/// уезжает влево и без рывка возвращается (две копии текста идут друг за
/// другом). Высоту задаёт вызывающий экран, чтобы заголовок не прыгал.
struct MarqueeText: View {
    let text: String
    var font: Font = .system(size: 18, weight: .semibold)
    var color: Color = .white

    @State private var textWidth: CGFloat = 0
    @State private var containerWidth: CGFloat = 0
    @State private var running = false

    private var overflows: Bool { containerWidth > 0 && textWidth > containerWidth + 2 }
    private var gap: CGFloat { 28 }

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: gap) {
                label
                if overflows { label }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .leading)
            .clipped()
            .offset(x: running && overflows ? -(textWidth + gap) : 0)
            .onAppear {
                containerWidth = geo.size.width
                start()
            }
            .onChange(of: geo.size.width) { _, value in
                containerWidth = value
                start()
            }
            .onChange(of: text) { _, _ in start() }
        }
    }

    private var label: some View {
        Text(text)
            .font(font)
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .background(
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { textWidth = proxy.size.width }
                        .onChange(of: proxy.size.width) { _, value in textWidth = value }
                }
            )
    }

    /// Короткое название стоит, длинное едет бесконечно, пока экран открыт.
    private func start() {
        running = false
        guard overflows else { return }
        let distance = Double(textWidth + gap)
        let duration = max(3.5, distance / 26)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
            guard overflows else { return }
            withAnimation(.linear(duration: duration).repeatForever(autoreverses: false)) {
                running = true
            }
        }
    }
}

// MARK: - Системная громкость

/// Ползунок системной громкости iPhone: тот же, что в Пункте управления,
/// поэтому кнопки громкости и ползунок в плеере не расходятся.
struct NativeVolumeSlider: UIViewRepresentable {
    var tint: UIColor = .white

    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView()
        view.showsRouteButton = false
        view.backgroundColor = .clear
        view.tintColor = tint
        apply(to: view)
        return view
    }

    func updateUIView(_ view: MPVolumeView, context: Context) {
        view.tintColor = tint
        apply(to: view)
    }

    private func apply(to view: MPVolumeView) {
        for case let slider as UISlider in view.subviews {
            slider.minimumTrackTintColor = tint
            slider.maximumTrackTintColor = UIColor.white.withAlphaComponent(0.22)
        }
    }
}

// MARK: - Шторка панели плеера

/// «Текст песни» и «Очередь» в стиле Apple Music: тёмная шторка снизу с
/// заголовком и той же панелью, что раньше жила под кнопками.
struct PlayerPanelSheet<Content: View>: View {
    let title: String
    private let content: Content
    @Environment(\.dismiss) private var dismiss

    init(title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 4) {
                HStack(spacing: 10) {
                    Text(title)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                    Spacer(minLength: 0)
                    Button {
                        Haptics.tap()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white.opacity(0.8))
                            .frame(width: 28, height: 28)
                            .background(Color.white.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 6)

                ScrollView {
                    content
                        .padding(.horizontal, 16)
                        .padding(.bottom, 24)
                }
            }
        }
        .presentationBackground(.black)
    }
}

// MARK: - Полноэкранный плеер

struct NowPlayingView: View {
    @ObservedObject private var player = MediaPlayer.shared
    @ObservedObject private var clock = MediaPlayer.shared.clock
    @ObservedObject private var library = MediaLibrary.shared
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss
    @State private var palette: ArtworkPalette.Palette?
    /// Ключ, для которого посчитана текущая палитра (трек + размер обложки).
    @State private var paletteKey: String?
    @State private var showSettings = false
    @State private var showEqualizer = false
    @State private var showOffline = false
    /// Нижняя панель Apple Music: текст песни и очередь — отдельными шторками.
    @State private var showLyrics = false
    @State private var showQueue = false
    @State private var radioNote: String?

    private var tint: Color { theme.button ?? theme.accent ?? Color(red: 0.20, green: 0.66, blue: 0.72) }

    var body: some View {
        ZStack {
            // Сплошная подложка на всю площадь: ни одна кнопка нижнего экрана
            // не просвечивает через плеер, включая нижнюю safe area.
            Color.black.ignoresSafeArea()
            PlayerBackdrop(palette: palette, tint: tint)
            ScrollView {
                VStack(spacing: 22) {
                    VStack(spacing: 18) {
                        artwork
                        titleRow
                    }
                    .contentShape(Rectangle())
                    .simultaneousGesture(dismissDrag)
                    seek
                    controls
                    volumeRow
                }
                .padding(.horizontal, 26)
                .padding(.top, 2)
                .padding(.bottom, 18)
            }
            .scrollIndicators(.hidden)
            // Сверху — только аккуратный язычок: шторка закрывается свайпом
            // вниз, четырёх круглых кнопок больше нет.
            .safeAreaInset(edge: .top, spacing: 0) {
                grabber
            }
            // Снизу — фиксированная панель Apple Music: текст, AirPlay, очередь.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                bottomBar
            }
        }
        .onAppear {
            refreshPalette()
            player.startKaraokeTicker()
        }
        .onDisappear {
            player.stopKaraokeTicker()
        }
        .presentationBackground(.black)
        .presentationDragIndicator(.hidden)
        .onChange(of: player.current?.path) { _, _ in refreshPalette() }
        // v4.1.5: обложка приходит из сети позже трека, и @Published сообщает о ней
        // ещё до записи в свойство — картинку берём из аргумента, а не из player.artwork.
        .onReceive(player.$artwork) { image in applyPalette(with: image) }
        // И страховка на случай, если событие публикатора пришло раньше самой записи:
        // onChange срабатывает уже после обновления, когда player.artwork актуален.
        .onChange(of: player.artworkRevision) { _, _ in refreshPalette() }
        .sheet(isPresented: $showSettings) {
            PlayerSettingsSheet()
                .environmentObject(theme)
        }
        .sheet(isPresented: $showEqualizer) {
            EqualizerView()
                .environmentObject(theme)
        }
        .sheet(isPresented: $showOffline) {
            OfflineCacheView()
                .environmentObject(theme)
        }
        .sheet(isPresented: $showLyrics) {
            PlayerPanelSheet(title: "Текст песни") { lyricsCard }
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showQueue) {
            PlayerPanelSheet(title: "Очередь") { queueCard }
                .presentationDetents([.medium, .large])
        }
    }

    /// Смахнули вниз по верхней зоне (язычок, обложка, название) — плеер
    /// сразу сворачивается. Жест `simultaneous`, поэтому вертикальная прокрутка
    /// текста и очереди не ломается.
    private var dismissDrag: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .local)
            .onEnded { value in
                let vertical = value.translation.height
                guard vertical > 0, abs(vertical) > abs(value.translation.width) else { return }
                if vertical > 70 || value.predictedEndTranslation.height > 140 {
                    Haptics.tap()
                    dismiss()
                }
            }
    }

    /// Палитра по текущему состоянию плеера (смена трека, возврат в плеер).
    private func refreshPalette() {
        applyPalette(with: player.artwork)
    }

    /// Палитра живого фона. Кроме смены трека её обязательно надо пересчитывать
    /// по приходу обложки: раньше палитра считалась один раз в момент смены трека,
    /// когда картинки ещё не было в кэше, оставалась пустой и менялась только
    /// после переоткрытия плеера.
    private func applyPalette(with image: UIImage?) {
        guard let item = player.current else {
            paletteKey = nil
            setPalette(nil)
            return
        }
        let key = MediaPlayer.artKey(item)
        guard let image else {
            // Обложки ещё нет: пока она грузится в сети — оставляем цвета прошлой
            // песни, чтобы фон не мигал цветом темы; если обложки нет вовсе —
            // нейтральный фон цвета темы.
            if ArtworkCache.shared.isMissing(key) {
                paletteKey = nil
                setPalette(nil)
            }
            return
        }
        // Обложка в ключе: палитра всегда посчитана ровно от этой картинки.
        let cacheKey = "\(key):\(Int(image.size.width))x\(Int(image.size.height))"
        guard cacheKey != paletteKey || palette == nil else { return }
        paletteKey = cacheKey
        setPalette(ArtworkPalette.palette(for: image))
    }

    /// Смена цвета — всегда плавно, даже когда картинка пришла посреди трека.
    private func setPalette(_ next: ArtworkPalette.Palette?) {
        guard next != palette else { return }
        withAnimation(.easeInOut(duration: 0.8)) { palette = next }
    }

    /// Чистый центральный язычок вместо полосы из четырёх круглых кнопок.
    private var grabber: some View {
        Capsule()
            .fill(Color.white.opacity(0.32))
            .frame(width: 40, height: 5)
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
            .padding(.bottom, 8)
            .contentShape(Rectangle())
            .simultaneousGesture(dismissDrag)
            .background(
                LinearGradient(colors: [.black.opacity(0.30), .black.opacity(0.0)],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea(edges: .top)
                    .allowsHitTesting(false)
            )
    }

    private var isFavorite: Bool {
        guard let item = player.current else { return false }
        return library.isFavorite(item)
    }

    /// Большая квадратная обложка 1:1 — как в Apple Music: мягкая тень,
    /// плавно уменьшается на паузе и увеличивается при игре.
    private var artwork: some View {
        ArtworkView(image: player.artwork, tint: palette.map { Color($0.primary) } ?? tint, corner: 12,
                    isVideo: player.current?.isVideo ?? false, playing: player.isPlaying)
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .shadow(color: .black.opacity(0.45), radius: 26, y: 16)
            .shadow(color: (palette.map { Color($0.primary) } ?? tint).opacity(0.32), radius: 34, y: 12)
            .scaleEffect(player.isPlaying ? 1 : 0.93)
            .animation(.spring(response: 0.5, dampingFraction: 0.82), value: player.isPlaying)
    }

    /// Под обложкой: слева название бегущей строкой и исполнитель, справа —
    /// две чистые иконки: сердце (избранное) и «•••» (меню плеера).
    private var titleRow: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                MarqueeText(text: player.current?.title ?? "Ничего не играет",
                            font: .system(size: 18, weight: .semibold),
                            color: .white)
                    .frame(height: 24)
                Text(player.current?.subtitleText ?? "")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Button {
                Haptics.select()
                if let item = player.current { library.toggleFavorite(item) }
            } label: {
                Image(systemName: isFavorite ? "heart.fill" : "heart")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(isFavorite ? Color(red: 0.98, green: 0.28, blue: 0.40)
                                                : Color.white.opacity(0.9))
                    .frame(width: 32, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                playerMenu
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: 32, height: 34)
                    .contentShape(Rectangle())
            }
        }
    }

    /// Всё, что раньше было россыпью капсул под кнопками: настройки, эквалайзер,
    /// кэш, офлайн, сон, радио, ±15 секунд и полная остановка плеера.
    @ViewBuilder
    private var playerMenu: some View {
        Button {
            Haptics.select()
            showSettings = true
        } label: { Label("Настройки воспроизведения", systemImage: "slider.horizontal.3") }

        Button {
            showEqualizer = true
        } label: { Label("Эквалайзер", systemImage: "slider.vertical.3") }

        Button {
            showOffline = true
        } label: { Label("Кэш и офлайн", systemImage: "internaldrive") }

        if let item = player.current {
            if library.isOffline(item) {
                Button(role: .destructive) {
                    library.removeOffline(item)
                } label: { Label("Удалить из офлайна", systemImage: "trash") }
            } else {
                Button {
                    library.saveOffline([item])
                } label: { Label("Сохранить в офлайн", systemImage: "arrow.down.circle") }
            }
        }

        Divider()

        Button {
            player.skipBackward(15)
        } label: { Label("Назад на 15 секунд", systemImage: "gobackward.15") }

        Button {
            player.skipForward(15)
        } label: { Label("Вперёд на 15 секунд", systemImage: "goforward.15") }

        Button {
            Task { await player.playRadio() }
        } label: { Label("Радио", systemImage: "dot.radiowaves.left.and.right") }

        Menu {
            Button("Выключить") { player.setSleep(nil) }
            Divider()
            Button("15 минут") { player.setSleep(.minutes(15)) }
            Button("30 минут") { player.setSleep(.minutes(30)) }
            Button("45 минут") { player.setSleep(.minutes(45)) }
            Button("60 минут") { player.setSleep(.minutes(60)) }
            Divider()
            Button("До конца трека") { player.setSleep(.endOfTrack) }
        } label: {
            Label(player.sleepText ?? "Таймер сна",
                  systemImage: player.sleepActive ? "moon.zzz.fill" : "moon")
        }

        Divider()

        Button(role: .destructive) {
            Haptics.warning()
            player.stop()
            dismiss()
        } label: { Label("Остановить плеер", systemImage: "stop.fill") }
    }

    /// Полоса перемотки: слева текущее время, по центру качество или источник,
    /// справа остаток — ровно как в Apple Music.
    private var seek: some View {
        VStack(spacing: 2) {
            SeekBar(value: clock.position, total: clock.duration, tint: .white) { target in
                player.seek(to: target)
            }
            HStack(spacing: 6) {
                Text(Self.clock(clock.position))
                    .frame(width: 54, alignment: .leading)
                Spacer(minLength: 0)
                Text(qualityLine)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 0)
                Text(clock.duration > 0 ? "-" + Self.clock(max(0, clock.duration - clock.position)) : "--:--")
                    .frame(width: 54, alignment: .trailing)
            }
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .foregroundStyle(.white.opacity(0.55))
        }
    }

    /// «FLAC • 1023 кбит/с», «FLAC • 24/96» или источник, если качества ещё нет.
    private var qualityLine: String {
        guard let item = player.current else { return "" }
        if item.isAudio, let quality = player.quality {
            var parts: [String] = []
            if !quality.codec.isEmpty { parts.append(quality.codec) }
            if let kbps = quality.bitrateKbps, kbps > 0 {
                parts.append("\(kbps) кбит/с")
            } else if let bits = quality.bits, bits > 0,
                      let rate = quality.sampleRate, rate > 0 {
                parts.append("\(bits)/\(Int((Double(rate) / 1000).rounded()))")
            }
            if !parts.isEmpty { return parts.joined(separator: " • ") }
        }
        return item.isNavidrome ? "Navidrome" : item.ext.uppercased()
    }

    /// Крупные чистые кнопки без кружков-подложек: перемешивание, назад,
    /// пауза/игра, вперёд и повтор.
    private var controls: some View {
        HStack(spacing: 16) {
            Button {
                player.toggleShuffle()
            } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(player.shuffle ? .white : .white.opacity(0.40))
                    .frame(width: 30, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                Haptics.tap()
                player.previous()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 29, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 50, height: 56)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                player.toggle()
            } label: {
                ZStack {
                    if player.isBuffering {
                        ProgressView()
                            .scaleEffect(1.05)
                            .tint(.white)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 42, weight: .medium))
                            .foregroundStyle(.white)
                            .offset(x: player.isPlaying ? 0 : 2)
                    }
                }
                .frame(width: 70, height: 70)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                Haptics.tap()
                player.next()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 29, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 50, height: 56)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                player.cycleRepeat()
            } label: {
                Image(systemName: player.repeatMode.icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(player.repeatMode.isOn ? .white : .white.opacity(0.40))
                    .frame(width: 30, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
    }

    /// Системный ползунок громкости с динамиками по краям.
    private var volumeRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.45))
            NativeVolumeSlider(tint: UIColor.white.withAlphaComponent(0.92))
                .frame(height: 26)
            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.70))
        }
        .padding(.top, 2)
    }

    /// Фиксированная нижняя панель из трёх иконок: текст песни, AirPlay, очередь.
    private var bottomBar: some View {
        HStack(spacing: 0) {
            Button {
                Haptics.select()
                showLyrics = true
            } label: {
                Image(systemName: "quote.bubble")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            AirPlayButton(tint: .white, activeTint: .white)
                .frame(width: 26, height: 26)
                .frame(maxWidth: .infinity, minHeight: 44)

            Button {
                Haptics.select()
                showQueue = true
            } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 46)
        .padding(.top, 6)
        .padding(.bottom, 4)
        .background(
            LinearGradient(colors: [.black.opacity(0.0), .black.opacity(0.45)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
        )
    }

    // MARK: Караоке

    private var lyricsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Текст песни")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white.opacity(0.6))
                Spacer()
                if !player.lyrics.isEmpty {
                    Text("\(player.lyrics.count) строк · тап — перемотка")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.white.opacity(0.4))
                }
            }

            if !player.lyrics.isEmpty {
                karaoke
            } else if let plain = player.plainLyrics {
                ScrollView {
                    Text(plain)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.85))
                        .lineSpacing(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                }
                .frame(maxHeight: 280)
            } else {
                Text("Текста нет ни в .lrc рядом с треком, ни в тегах файла, ни в LRCLIB.")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.5))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 6)
            }
        }
        .padding(12)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    /// Крупный читаемый текст. Два честных режима (v4.1.6):
    /// • enhanced LRC с `<mm:ss.xx>` у слов — активная строка заливается по словам
    ///   ровно по своим таймкодам;
    /// • обычный построчный `.lrc` — подсветка только по реальному таймкоду строки:
    ///   активная строка целиком становится крупной, белой и со свечением, прошедшие
    ///   приглушены, будущие — тусклее. Слов внутри строки больше не угадываем.
    private var karaoke: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 16) {
                    ForEach(Array(player.lyrics.enumerated()), id: \.element.id) { pair in
                        let index = pair.offset
                        let line = pair.element
                        let nextTime = index + 1 < player.lyrics.count ? player.lyrics[index + 1].time : nil
                        Group {
                            if index == player.lyricIndex,
                               line.words.contains(where: { $0.time != nil }) {
                                // Пословные таймкоды: 120 Гц на ProMotion (на 60 Гц — 60),
                                // раскладка слов кэшируется — на кадре меняется только заливка.
                                TimelineView(.animation(minimumInterval: 1.0 / 120.0,
                                                        paused: !player.isPlaying)) { context in
                                    KaraokeLineView(line: line, nextTime: nextTime,
                                                    position: player.smoothPosition(at: context.date) + player.lyricsOffset,
                                                    phase: .active, tint: tint)
                                }
                            } else {
                                // Обычный LRC: вид строки задаёт только фаза по таймкоду.
                                KaraokeLineView(line: line, nextTime: nextTime,
                                                position: player.position,
                                                phase: index < player.lyricIndex ? .past
                                                    : (index == player.lyricIndex ? .active : .upcoming),
                                                tint: tint)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            Haptics.select()
                            player.seek(to: max(0, line.time))
                        }
                        .id(index)
                    }
                }
                .padding(.vertical, 110)
            }
            .frame(height: 300)
            .onChange(of: player.lyricIndex) { _, value in
                guard value >= 0 else { return }
                withAnimation(.easeInOut(duration: 0.35)) {
                    proxy.scrollTo(value, anchor: .center)
                }
            }
            .onAppear {
                if player.lyricIndex >= 0 {
                    proxy.scrollTo(player.lyricIndex, anchor: .center)
                }
            }
        }
    }

    /// Очередь — ровно то, что реально заиграет дальше: строка 1 = следующий трек.
    private var queueCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Далее · \(player.upNext.count)")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white.opacity(0.6))
                if player.shuffle {
                    Label("перемешано", systemImage: "shuffle")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(tint)
                }
                Spacer()
                Text("Очередь \(player.index + 1)/\(player.queue.count)")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.white.opacity(0.4))
            }

            if let current = player.current {
                queueRow(current, position: player.index, number: nil, isCurrent: true)
            }

            LazyVStack(spacing: 2) {
                ForEach(Array(player.upNext.enumerated()), id: \.offset) { pair in
                    queueRow(pair.element,
                             position: player.index + 1 + pair.offset,
                             number: pair.offset + 1,
                             isCurrent: false)
                }
            }

            if player.repeatMode == .one {
                Label("Повтор текущего трека — он играет снова", systemImage: "repeat.1")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
                    .padding(.top, 2)
            }

            if player.queue.isEmpty {
                Text("Очередь пуста")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.4))
                    .padding(.leading, 8)
            }
        }
        .padding(12)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func queueRow(_ item: MediaItem, position: Int, number: Int?, isCurrent: Bool) -> some View {
        HStack(spacing: 7) {
            if isCurrent {
                Image(systemName: "waveform")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(tint)
                    .symbolEffect(.variableColor.iterative, isActive: player.isPlaying)
                    .frame(width: 16)
            } else {
                Text("\(number ?? 0)")
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.35))
                    .frame(width: 16, alignment: .trailing)
            }

            Button {
                Haptics.select()
                player.play(at: position)
            } label: {
                Text(item.title)
                    .font(.system(size: 11.5, weight: isCurrent ? .bold : .regular))
                    .foregroundStyle(isCurrent ? .white : .white.opacity(0.82))
                    .lineLimit(1)
            }
            .buttonStyle(.plain)

            if isCurrent {
                Text("играет")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(tint.opacity(0.16), in: Capsule())
            }

            Spacer(minLength: 4)

            Text(item.qualityTag?.compactText ?? item.ext.uppercased())
                .font(.system(size: 8, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.45))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            Menu {
                Button {
                    player.play(at: position)
                } label: { Label("Играть сейчас", systemImage: "play.fill") }
                Button {
                    player.moveQueue(from: position, to: max(0, position - 1))
                } label: { Label("Выше", systemImage: "arrow.up") }
                Button {
                    player.moveQueue(from: position, to: min(player.queue.count, position + 2))
                } label: { Label("Ниже", systemImage: "arrow.down") }
                Button(role: .destructive) {
                    player.removeFromQueue(at: position)
                } label: { Label("Убрать из очереди", systemImage: "minus.circle") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white.opacity(0.4))
                    .frame(width: 22, height: 22)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(isCurrent ? Color.white.opacity(0.12) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        // v4.2.4: трек можно перетащить мышью/пальцем на новое место в очереди.
        .draggable(String(position)) {
            Text(item.title)
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
        }
        .dropDestination(for: String.self) { items, _ in
            guard let raw = items.first, let from = Int(raw), from != position else { return false }
            Haptics.select()
            player.moveQueue(from: from, to: position)
            return true
        }
    }

    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }
}

// MARK: - Видео: один экран, два движка

/// Любое видео открывается здесь: MP4/MOV/M4V — AVPlayer с AirPlay,
/// MKV/AVI/TS/WMV/FLV — встроенный KSPlayer (FFmpeg + VideoToolbox + Metal).
/// Если AVPlayer не справился, экран сам переключается на него, поэтому
/// «не запускается» больше не бывает.
// MARK: - Капсулы нижнего ряда плеера

/// Подпись капсулы: иконка в мягком кружке + текст, активное состояние светится.
struct PlayerPillLabel: View {
    let icon: String
    let title: String
    var active = false
    var tint: Color = .white
    var showsChevron = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(active ? tint : .white.opacity(0.85))
                .frame(width: 22, height: 22)
                .background((active ? tint : Color.white).opacity(active ? 0.22 : 0.10), in: Circle())
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(active ? .white : .white.opacity(0.82))
            if showsChevron {
                Image(systemName: "chevron.down")
                    .font(.system(size: 7, weight: .black))
                    .foregroundStyle(.white.opacity(0.4))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Capsule().fill(Color.white.opacity(active ? 0.16 : 0.08)))
        .overlay(
            Capsule().strokeBorder(
                LinearGradient(colors: [.white.opacity(active ? 0.55 : 0.24), .white.opacity(0.05)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 0.8
            )
        )
        .shadow(color: active ? tint.opacity(0.45) : .clear, radius: 9, y: 2)
    }
}

/// Нажимаемая капсула с тактильным отккликом.
struct PlayerPill: View {
    let icon: String
    let title: String
    var active = false
    var tint: Color = .white
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.select()
            action()
        } label: {
            PlayerPillLabel(icon: icon, title: title, active: active, tint: tint)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Караоке по словам

/// Раскладка слов с переносом строк. Каждая строка центрируется по ширине.
struct WordFlowLayout: Layout {
    var spacing: CGFloat = 5
    var lineSpacing: CGFloat = 4
    /// Размер шрифта — часть ключа кэша: активная строка крупнее остальных.
    var fontSize: CGFloat = 15.5

    struct Row {
        var items: [(index: Int, size: CGSize)] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    /// Кэш раскладки: между кадрами меняется только заливка слов, а размеры
    /// и переносы те же. Без кэша каждое слово мерилось заново 60–120 раз в секунду.
    struct Cache {
        var width: CGFloat = .nan
        var count = -1
        var font: CGFloat = .nan
        var rows: [Row] = []
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
        if cache.count != subviews.count || cache.font != fontSize || cache.rows.isEmpty {
            cache.width = .nan
            cache.count = subviews.count
            cache.font = fontSize
            cache.rows = []
        }
    }

    private func rows(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var result: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if row.width > 0, row.width + spacing + size.width > width {
                result.append(row)
                row = Row()
            }
            row.width += (row.items.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.items.append((index, size))
        }
        if !row.items.isEmpty { result.append(row) }
        return result
    }

    private func cachedRows(_ subviews: Subviews, width: CGFloat, cache: inout Cache) -> [Row] {
        if cache.width != width || cache.count != subviews.count
            || cache.font != fontSize || cache.rows.isEmpty {
            cache.rows = rows(subviews, width: width)
            cache.width = width
            cache.count = subviews.count
            cache.font = fontSize
        }
        return cache.rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let width = proposal.width ?? .infinity
        let built = cachedRows(subviews, width: width.isFinite ? width : 10_000, cache: &cache)
        let height = built.reduce(0) { $0 + $1.height }
            + CGFloat(max(0, built.count - 1)) * lineSpacing
        let natural = built.map(\.width).max() ?? 0
        return CGSize(width: width.isFinite ? width : natural, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize,
                       subviews: Subviews, cache: inout Cache) {
        let built = cachedRows(subviews, width: bounds.width, cache: &cache)
        var y = bounds.minY
        for row in built {
            var x = bounds.midX - row.width / 2
            for item in row.items {
                subviews[item.index].place(at: CGPoint(x: x, y: y + (row.height - item.size.height) / 2),
                                           anchor: .topLeading,
                                           proposal: ProposedViewSize(item.size))
                x += item.size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }
}

/// Одна строка караоке. Два честных режима (v4.1.6):
/// • enhanced LRC (`<mm:ss.xx>` у слов) — заливка по точным таймкодам каждого слова;
/// • обычный `.lrc` — подсветка только по реальному таймкоду строки: активная строка
///   целиком крупнее, белее и со свечением, прошедшие приглушены, будущие тусклее.
/// Угадывания слов по количеству букв больше нет.
struct KaraokeLineView: View {
    enum Phase: Equatable { case past, active, upcoming }

    let line: LyricLine
    let nextTime: Double?
    let position: Double
    let phase: Phase
    let tint: Color

    /// Реальные пословные тайминги есть только в enhanced LRC.
    private var hasWordTiming: Bool { line.words.contains { $0.time != nil } }

    private var words: [LyricWord] {
        if !line.words.isEmpty { return line.words }
        return line.text.split(separator: " ").map { LyricWord(text: String($0), time: nil) }
    }

    private var visibleText: String {
        let trimmed = line.text.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? "· · ·" : trimmed
    }

    private var fontSize: CGFloat { phase == .active ? 21 : 15.5 }

    private var font: Font {
        phase == .active ? .system(size: 21, weight: .bold) : .system(size: 15.5, weight: .medium)
    }

    private var baseColor: Color {
        switch phase {
        case .past: return .white.opacity(0.26)
        case .upcoming: return .white.opacity(0.42)
        case .active: return .white
        }
    }

    var body: some View {
        Group {
            if phase == .active && hasWordTiming {
                wordFlow
            } else {
                Text(visibleText)
                    .font(font)
                    .foregroundStyle(baseColor)
                    .multilineTextAlignment(.center)
                    .shadow(color: phase == .active ? tint.opacity(0.55) : .clear,
                            radius: phase == .active ? 9 : 0)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .animation(.easeInOut(duration: 0.22), value: phase)
    }

    /// Пословная заливка — только когда у слов есть настоящие таймкоды.
    private var wordFlow: some View {
        let fills = fractions
        return WordFlowLayout(spacing: 5, lineSpacing: 4, fontSize: fontSize) {
            ForEach(Array(words.enumerated()), id: \.offset) { pair in
                wordView(pair.element.text, fill: fills[pair.offset])
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// Доля заливки каждого слова: 0 — ещё не спето, 1 — спето целиком.
    private var fractions: [Double] {
        words.enumerated().map { index, word in
            guard let start = word.time else { return 0 }
            let end = wordEnd(index) ?? (start + 0.32)
            return min(1, max(0, (position - start) / max(0.08, end - start)))
        }
    }

    /// Конец слова: начало следующего, иначе ~0.075 с на букву, но не больше интервала
    /// до следующей строки — так последнее слово не тянется через проигрыш.
    private func wordEnd(_ index: Int) -> Double? {
        if index + 1 < words.count, let next = words[index + 1].time { return next }
        guard let start = words[index].time else { return nil }
        let natural = start + min(1.6, max(0.35, Double(words[index].text.count) * 0.075))
        if let nextTime, nextTime > start { return min(natural, nextTime) }
        return natural
    }

    private func wordView(_ text: String, fill: Double) -> some View {
        ZStack(alignment: .leading) {
            Text(text)
                .font(font)
                .foregroundStyle(.white.opacity(0.45))
            if fill > 0.01 {
                Text(text)
                    .font(font)
                    .foregroundStyle(.white)
                    .mask(alignment: .leading) { fillMask(fill) }
                    .shadow(color: tint.opacity(0.55), radius: 7)
            }
        }
    }

    private func fillMask(_ fill: Double) -> some View {
        let edge = min(0.995, max(0.005, fill))
        return LinearGradient(
            stops: [
                .init(color: .white, location: 0),
                .init(color: .white, location: edge),
                .init(color: .clear, location: min(1, edge + 0.004)),
                .init(color: .clear, location: 1)
            ],
            startPoint: .leading, endPoint: .trailing
        )
    }
}

struct VideoPlayerScreen: View {
    @ObservedObject private var player = MediaPlayer.shared
    @EnvironmentObject var theme: ThemeSettings
    @State private var useEmbedded = false

    /// KSPlayer — когда файл чужого контейнера, когда смотрели через него вручную
    /// или когда экран сам переключился на него после ошибки AVPlayer.
    private var usesEmbedded: Bool {
        useEmbedded || player.isEmbeddedVideo || (player.current?.isForeignVideo ?? false)
    }

    var body: some View {
        Group {
            if usesEmbedded {
                KSPlayerScreen()
                    .environmentObject(theme)
            } else {
                NativeVideoScreen(switchToEmbedded: { useEmbedded = true })
                    .environmentObject(theme)
            }
        }
        .onChange(of: player.errorText) { _, value in
            if value != nil { useEmbedded = true }
        }
        .onChange(of: useEmbedded) { _, value in
            if value { player.switchToEmbedded() }
        }
        .onDisappear {
            // После закрытия фильма гасим KS-сессию и мёртвую плашку мини-плеера,
            // чтобы музыка потом шла через AVPlayer и звук не пропадал.
            player.endVideoSession()
        }
    }
}

// MARK: - Нативное видео (MP4 / MOV / M4V)

struct PlayerBox: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.showsPlaybackControls = true
        controller.allowsPictureInPicturePlayback = true
        controller.entersFullScreenWhenPlaybackBegins = false
        controller.exitsFullScreenWhenPlaybackEnds = false
        controller.videoGravity = .resizeAspect
        controller.updatesNowPlayingInfoCenter = false
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player { controller.player = player }
    }
}

struct NativeVideoScreen: View {
    @ObservedObject private var player = MediaPlayer.shared
    @ObservedObject private var clock = MediaPlayer.shared.clock
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss
    @State private var rate: Float = 1

    var switchToEmbedded: () -> Void = {}

    private var tint: Color { theme.button ?? theme.accent ?? Color(red: 0.20, green: 0.66, blue: 0.72) }

    private var remaining: Double { max(0, clock.duration - clock.position) }

    private var showNext: Bool {
        player.nextVideo != nil && clock.duration > 0 && remaining < 45
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            PlayerBox(player: player.player)
                .ignoresSafeArea()
            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    Button {
                        player.pause()
                        if let item = player.current { player.savePosition(clock.position, for: item.path) }
                        dismiss()
                        player.endVideoSession()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .frame(width: 30, height: 30)
                            .foregroundStyle(.white)
                            .background(.black.opacity(0.45), in: Circle())
                    }
                    .buttonStyle(.plain)

                    Text(player.current?.title ?? "")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(.black.opacity(0.45), in: Capsule())

                    Spacer(minLength: 2)

                    Button {
                        switchToEmbedded()
                    } label: {
                        Text("KS")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(height: 30)
                            .padding(.horizontal, 9)
                            .background(.black.opacity(0.45), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Menu {
                        ForEach([1.0, 1.25, 1.5, 2.0], id: \.self) { value in
                            Button {
                                rate = Float(value)
                                player.setRate(Float(value))
                            } label: {
                                Label(Self.rateName(value),
                                      systemImage: abs(rate - Float(value)) < 0.01 ? "checkmark" : "speedometer")
                            }
                        }
                        Button("Обычная скорость") {
                            rate = 1
                            player.setRate(1)
                        }
                    } label: {
                        Text(Self.rateName(Double(rate)))
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(height: 30)
                            .padding(.horizontal, 9)
                            .background(.black.opacity(0.45), in: Capsule())
                    }

                    AirPlayButton(tint: .white, activeTint: UIColor(tint))
                        .frame(width: 28, height: 28)
                        .padding(1)
                        .background(.black.opacity(0.45), in: Circle())
                }
                .padding(.horizontal, 12)
                .padding(.top, 6)

                Spacer()

                if showNext, let next = player.nextVideo {
                    Button {
                        Haptics.select()
                        player.savePosition(clock.position, for: player.current?.path ?? "")
                        player.play(at: player.index + 1)
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: "forward.end.alt.fill")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(tint)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Следующая серия")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.7))
                                Text(next.title)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 6)
                            Image(systemName: "play.fill")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(.black)
                                .frame(width: 26, height: 26)
                                .background(tint, in: Circle())
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(tint.opacity(0.4), lineWidth: 0.8)
                        )
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 46)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .animation(.easeInOut(duration: 0.25), value: showNext)
        .onAppear {
            rate = 1
            player.setRate(1)
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            if let item = player.current {
                player.savePosition(clock.position, for: item.path)
            }
        }
    }

    static func rateName(_ value: Double) -> String {
        String(format: "%gx", value)
    }
}

// MARK: - KSPlayer: MKV / AVI / TS / WMV / FLV, HDR и всё остальное

struct KSPlayerScreen: View {
    @ObservedObject private var player = MediaPlayer.shared
    @ObservedObject private var clock = MediaPlayer.shared.clock
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss
    @StateObject private var engine = KSVideoEngine()
    @State private var rate: Float = 1
    @State private var loadedPath = ""
    @State private var showNext = false
    @State private var locked = false
    @State private var subtitleDelay = 0
    @State private var audioDelay = 0
    @State private var holdRate: Float = 1

    private var tint: Color { theme.button ?? theme.accent ?? Color(red: 0.20, green: 0.66, blue: 0.72) }

    private var remaining: Double { max(0, engine.duration - engine.position) }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            KSVideoSurface(engine: engine)
                .ignoresSafeArea()

            PlayerGestureLayer(position: engine.position,
                               duration: engine.duration,
                               onSeek: { engine.seek(to: $0) },
                               onHold: { active in
                                   if active {
                                       holdRate = rate
                                       engine.setRate(2)
                                   } else {
                                       engine.setRate(holdRate)
                                   }
                               },
                               locked: $locked)
                .ignoresSafeArea()

            if engine.isPreparing {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
            }

            KSSubtitleOverlay(parts: engine.subtitleParts)
                .ignoresSafeArea()

            if let error = engine.errorText {
                VStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 22, weight: .semibold))
                    Text(error)
                        .font(.system(size: 12.5, weight: .semibold))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(.white)
                .padding(16)
                .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.horizontal, 32)
            }

            VStack {
                topRow
                Spacer()
                bottomBar
            }
        }
        .onAppear { loadCurrent(from: player.savedPosition(for: player.current?.path ?? "")) }
        .onChange(of: player.current?.path) { _, _ in
            guard let item = player.current else {
                engine.stop()
                dismiss()
                return
            }
            // Очередь перешла на музыку или нативное видео — экран KSPlayer закрывается,
            // иначе звук пошёл бы дважды (AVPlayer + KSPlayer).
            if !item.isForeignVideo && !player.isEmbeddedVideo {
                engine.stop()
                dismiss()
                return
            }
            loadCurrent(from: player.savedPosition(for: item.path))
        }
        .onChange(of: Int(engine.position)) { _, value in
            guard value > 0, value % 5 == 0, let item = player.current else { return }
            player.savePosition(Double(value), for: item.path)
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            if let item = player.current, engine.position > 3 {
                player.savePosition(engine.position, for: item.path)
            }
            engine.stop()
        }
        .statusBarHidden()
    }

    private var topRow: some View {
        HStack(spacing: 8) {
            Button {
                engine.pause()
                if let item = player.current { player.savePosition(engine.position, for: item.path) }
                engine.stop()
                dismiss()
                player.endVideoSession()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .frame(width: 32, height: 32)
                    .foregroundStyle(.white)
                    .background(.black.opacity(0.5), in: Circle())
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 0) {
                Text(player.current?.title ?? "")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("KS · " + (player.current?.ext.uppercased() ?? ""))
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(.black.opacity(0.45), in: Capsule())

            Spacer(minLength: 2)

            Button {
                Haptics.tap()
                engine.togglePip()
            } label: {
                Image(systemName: engine.isPipActive ? "pip.exit" : "pip.enter")
                    .font(.system(size: 12, weight: .bold))
                    .frame(width: 32, height: 32)
                    .foregroundStyle(.white)
                    .background(.black.opacity(0.5), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(!engine.canUsePiP)

            Button {
                Haptics.tap()
                locked.toggle()
            } label: {
                Image(systemName: locked ? "lock.fill" : "lock.open")
                    .font(.system(size: 12, weight: .bold))
                    .frame(width: 32, height: 32)
                    .foregroundStyle(locked ? .yellow : .white)
                    .background(.black.opacity(0.5), in: Circle())
            }
            .buttonStyle(.plain)

            tracksMenu

            Menu {
                ForEach([1.0, 1.25, 1.5, 2.0], id: \.self) { value in
                    Button {
                        rate = Float(value)
                        engine.setRate(Float(value))
                    } label: {
                        Label(NativeVideoScreen.rateName(value),
                              systemImage: abs(rate - Float(value)) < 0.01 ? "checkmark" : "speedometer")
                    }
                }
            } label: {
                Text(NativeVideoScreen.rateName(Double(rate)))
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(height: 30)
                    .padding(.horizontal, 9)
                    .background(.black.opacity(0.45), in: Capsule())
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }

    private var tracksMenu: some View {
        Menu {
            if engine.audioTracks.isEmpty && engine.subtitleTracks.isEmpty {
                Text("Дорожки появятся после старта")
            }
            if !engine.audioTracks.isEmpty {
                Section("Звук") {
                    ForEach(Array(engine.audioTracks.enumerated()), id: \.offset) { pair in
                        Button {
                            engine.selectAudio(engine.audioIndexes.indices.contains(pair.offset)
                                               ? engine.audioIndexes[pair.offset] : Int32(pair.offset))
                        } label: {
                            Label(pair.element,
                                  systemImage: engine.selectedAudio == (engine.audioIndexes.indices.contains(pair.offset)
                                                                       ? engine.audioIndexes[pair.offset] : -1)
                                    ? "checkmark" : "speaker.wave.2")
                        }
                    }
                }
            }
            if !engine.subtitleTracks.isEmpty {
                Section("Субтитры") {
                    Button {
                        engine.selectSubtitle(-1)
                    } label: {
                        Label("Выключены", systemImage: engine.selectedSubtitle == -1 ? "checkmark" : "captions.bubble")
                    }
                    ForEach(Array(engine.subtitleTracks.enumerated()), id: \.offset) { pair in
                        Button {
                            engine.selectSubtitle(engine.subtitleIndexes.indices.contains(pair.offset)
                                                  ? engine.subtitleIndexes[pair.offset] : Int32(pair.offset))
                        } label: {
                            Label(pair.element,
                                  systemImage: engine.selectedSubtitle == (engine.subtitleIndexes.indices.contains(pair.offset)
                                                                          ? engine.subtitleIndexes[pair.offset] : -2)
                                    ? "checkmark" : "captions.bubble")
                        }
                    }
                }
            }
            Section("Сдвиг звука") {
                Button {
                    audioDelay -= 250
                    engine.setAudioDelay(audioDelay)
                } label: { Label("Звук раньше на 0,25 с", systemImage: "speaker.minus") }
                Button {
                    audioDelay += 250
                    engine.setAudioDelay(audioDelay)
                } label: { Label("Звук позже на 0,25 с", systemImage: "speaker.plus") }
                Button {
                    audioDelay = 0
                    engine.setAudioDelay(0)
                } label: { Label("Звук: сбросить (\(audioDelay) мс)", systemImage: "arrow.uturn.backward") }
            }
            Section("Сдвиг субтитров") {
                Button {
                    subtitleDelay -= 250
                    engine.setSubtitleDelay(subtitleDelay)
                } label: { Label("Субтитры раньше на 0,25 с", systemImage: "minus") }
                Button {
                    subtitleDelay += 250
                    engine.setSubtitleDelay(subtitleDelay)
                } label: { Label("Субтитры позже на 0,25 с", systemImage: "plus") }
                Button {
                    subtitleDelay = 0
                    engine.setSubtitleDelay(0)
                } label: { Label("Субтитры: сбросить (\(subtitleDelay) мс)", systemImage: "arrow.uturn.backward") }
            }
        } label: {
            Image(systemName: "captions.bubble")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 30)
                .background(.black.opacity(0.45), in: Capsule())
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 10) {
            if showNext, let next = player.nextVideo {
                Button {
                    Haptics.select()
                    player.savePosition(engine.position, for: player.current?.path ?? "")
                    player.play(at: player.index + 1)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "forward.end.alt.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(tint)
                        Text("Следующая: " + next.title)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(.black.opacity(0.6), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            SeekBar(value: engine.position, total: engine.duration, tint: .white) { target in
                engine.seek(to: target)
            }
            HStack {
                Text(NowPlayingView.clock(engine.position))
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.7))
                Spacer()
                Text(engine.duration > 0 ? "-" + NowPlayingView.clock(remaining) : "--:--")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.7))
            }
            .padding(.horizontal, 4)

            HStack(spacing: 34) {
                Button {
                    engine.skip(-15)
                } label: {
                    Image(systemName: "gobackward.15")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)

                Button {
                    engine.toggle()
                } label: {
                    ZStack {
                        Circle().fill(.white).frame(width: 58, height: 58)
                        if engine.isPreparing {
                            ProgressView().tint(.black)
                        } else {
                            Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 23, weight: .bold))
                                .foregroundStyle(.black)
                        }
                    }
                }
                .buttonStyle(.plain)

                Button {
                    engine.skip(15)
                } label: {
                    Image(systemName: "goforward.15")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
            .padding(.bottom, 4)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(
            LinearGradient(colors: [.clear, .black.opacity(0.75)],
                           startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea(edges: .bottom)
        )
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            showNext = false
        }
        .onChange(of: Int(remaining)) { _, _ in
            showNext = player.nextVideo != nil && engine.duration > 0 && remaining < 45
        }
    }

    private func loadCurrent(from seconds: Double) {
        guard let item = player.current else { return }
        guard loadedPath != item.path else { return }
        loadedPath = item.path
        showNext = false
        rate = 1
        engine.setRate(1)
        let url = MediaLibrary.shared.localURL(for: item) ?? player.streamURL(item)
        guard let url else {
            engine.errorText = "Неверный адрес файла"
            return
        }
        engine.onFinished = {
            if player.nextVideo != nil {
                player.play(at: player.index + 1)
            } else {
                player.savePosition(0, for: item.path)
            }
        }
        engine.load(url: url, startAt: seconds > 3 ? seconds : 0)
    }
}

// MARK: - Внешний плеер (MKV / AVI / TS / WMV)

/// MKV/AVI/TS/WMV внутри не проигрываются. Даём живую ссылку потока и три пути в SenPlayer/VLC.
struct ExternalPlayerSheet: View {
    let item: MediaItem
    @ObservedObject private var player = MediaPlayer.shared
    @ObservedObject private var library = MediaLibrary.shared
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss
    @State private var toast: String?

    private var tint: Color { theme.button ?? theme.accent ?? Color(red: 0.85, green: 0.55, blue: 0.25) }

    var body: some View {
        NavigationStack {
            ZStack {
                AuroraBackground(accent: tint).ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        header
                        if let link = player.streamURL(item)?.absoluteString {
                            linkCard(link)
                        }
                        actions
                        hint
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Внешний плеер")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .overlay(alignment: .bottom) {
                if let toast {
                    Text(toast)
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .glassPill(tint: tint, active: true)
                        .padding(.bottom, 18)
                }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Image(systemName: "film")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(tint)
                Text(item.title)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(2)
            }
            Text("\(item.ext.uppercased()) · \(item.sizeText) · \(item.folder)")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            Text("Этот контейнер iPhone не открывает. Поток с роутера идёт в оригинальном качестве — его примет SenPlayer или VLC.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .glassCard(corner: 16, padding: 0)
    }

    private func linkCard(_ link: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Ссылка потока")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.secondary)
            Text(link)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .lineLimit(3)
            HStack(spacing: 8) {
                Button {
                    UIPasteboard.general.string = link
                    Haptics.success()
                    toast = "Ссылка скопирована"
                } label: {
                    Label("Скопировать", systemImage: "doc.on.doc")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .foregroundStyle(tint)
                        .glassPill(tint: tint)
                }
                .buttonStyle(.plain)
                Button {
                    UIPasteboard.general.url = URL(string: link)
                    toast = "Ссылка-URL скопирована"
                } label: {
                    Label("Как URL", systemImage: "link")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .foregroundStyle(.secondary)
                        .glassPill(tint: tint)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .glassCard(corner: 16, tint: tint, padding: 0)
    }

    private var actions: some View {
        VStack(spacing: 8) {
            actionRow(title: "Открыть в SenPlayer", subtitle: "senplayer:// с этой ссылкой",
                      icon: "play.rectangle.fill", tint: .green) {
                openApp(scheme: "senplayer://", link: currentLink)
            }
            actionRow(title: "Открыть в VLC", subtitle: "vlc-x-callback://stream",
                      icon: "cone.fill", tint: .orange) {
                openVLC()
            }
            actionRow(title: "Поделиться ссылкой", subtitle: "системный лист: VLC, SenPlayer, «Файлы»",
                      icon: "square.and.arrow.up", tint: .blue) {
                share(currentLink)
            }
            actionRow(title: library.isOffline(item) ? "Уже в офлайне" : "Сохранить в офлайн",
                      subtitle: library.isOffline(item)
                        ? "Файл лежит в приложении и не требует роутера"
                        : "Скачать на iPhone для поездки",
                      icon: "arrow.down.circle", tint: .purple) {
                if library.isOffline(item) {
                    library.removeOffline(item)
                } else {
                    library.saveOffline([item])
                    toast = "Качаю в офлайн-кэш…"
                }
            }
        }
    }

    private var hint: some View {
        Text("Если приложение не открылось — оно не установлено или не понимает ссылку: скопируйте её и вставьте в плеере в «Открыть по ссылке / Network stream».")
            .font(.system(size: 10))
            .foregroundStyle(.tertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func actionRow(title: String, subtitle: String, icon: String, tint color: Color,
                           action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(color)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .glassCard(corner: 14, padding: 0)
        }
        .buttonStyle(.plain)
    }

    private var currentLink: String {
        player.current == item ? player.streamLink
            : (player.streamURL(item)?.absoluteString ?? "")
    }

    private func openApp(scheme: String, link: String) {
        guard !link.isEmpty else { return }
        let encoded = link.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? link
        guard let url = URL(string: scheme + encoded) else {
            toast = "Не получилось собрать ссылку"
            return
        }
        UIApplication.shared.open(url, options: [:]) { ok in
            if !ok { toast = "Приложение не открылось — скопируйте ссылку" }
        }
    }

    private func openVLC() {
        guard !currentLink.isEmpty else { return }
        let encoded = currentLink.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? currentLink
        if let url = URL(string: "vlc-x-callback://x-callback-url/stream?url=" + encoded),
           UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
            return
        }
        if let url = URL(string: "vlc://" + currentLink),
           UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
            return
        }
        toast = "VLC не найден — ссылка уже в буфере"
        UIPasteboard.general.string = currentLink
    }

    private func share(_ link: String) {
        guard !link.isEmpty, let url = URL(string: link) else { return }
        let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
           let root = scene.keyWindow?.rootViewController {
            var top = root
            while let presented = top.presentedViewController { top = presented }
            activity.popoverPresentationController?.sourceView = top.view
            top.present(activity, animated: true)
        }
    }
}

// MARK: - Офлайн-кэш

/// Экран «Офлайн-кэш»: что сохранено, сколько занимает и как очистить.
struct OfflineCacheView: View {
    @ObservedObject private var library = MediaLibrary.shared
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss
    @State private var confirmClear = false

    private var tint: Color { theme.button ?? theme.accent ?? Color(red: 0.20, green: 0.66, blue: 0.72) }

    var body: some View {
        NavigationStack {
            ZStack {
                AuroraBackground(accent: tint).ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 10) {
                        summary
                        if library.offlineItems().isEmpty {
                            Text("Пока ничего не сохранено. В файлах SSD у трека или фильма выберите «Сохранить в офлайн».")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .padding(.top, 20)
                                .padding(.horizontal, 12)
                        }
                        ForEach(library.offlineItems()) { item in
                            row(item)
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Офлайн-кэш")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .destructive) {
                        confirmClear = true
                    } label: {
                        Image(systemName: "trash")
                    }
                    .disabled(library.offlineItems().isEmpty)
                }
            }
            .confirmationDialog("Очистить офлайн-кэш?", isPresented: $confirmClear,
                                titleVisibility: .visible) {
                Button("Удалить всё", role: .destructive) { library.clearOffline() }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Файлы удалятся с телефона. На роутере они останутся.")
            }
            .task { library.refreshOfflineBytes() }
        }
    }

    private var summary: some View {
        HStack(spacing: 8) {
            StatTile(title: "Офлайн", value: library.offlineText(),
                     caption: "\(library.offlineItems().count) файлов", tint: tint, icon: "arrow.down.circle")
            StatTile(title: "Играет без", value: "Wi-Fi",
                     caption: "с SSD в приложении", tint: .green, icon: "wifi.slash")
        }
    }

    private func row(_ item: MediaItem) -> some View {
        HStack(spacing: 10) {
            Image(systemName: MediaKind.isVideo(item.ext) ? "film" : "music.note")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Text(item.path)
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                Haptics.select()
                MediaPlayer.shared.play(items: [item], startingAt: item)
            } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 28, height: 28)
                    .foregroundStyle(tint)
                    .background(tint.opacity(0.12), in: Circle())
            }
            .buttonStyle(.plain)
            Button(role: .destructive) {
                library.removeOffline(item)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.red.opacity(0.8))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .glassCard(corner: 14, padding: 0)
    }
}

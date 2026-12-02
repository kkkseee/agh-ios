import AVKit
import AVFoundation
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

/// Полоска под экраном: играет поверх всех вкладок и поверх списка файлов SSD.
/// Прогресс берётся из отдельного `clock`, поэтому тик не перерисовывает списки.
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
            VStack(spacing: 0) {
                MiniProgressBar(clock: MediaPlayer.shared.clock, tint: tint)

                HStack(spacing: 9) {
                    Button {
                        Haptics.tap()
                        showPlayer = true
                    } label: {
                        HStack(spacing: 9) {
                            ArtworkView(image: player.artwork, tint: tint, corner: 8,
                                        isVideo: item.isVideo, playing: player.isPlaying)
                                .frame(width: 34, height: 34)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.title)
                                    .font(.system(size: 12, weight: .semibold))
                                    .lineLimit(1)
                                    .foregroundStyle(.primary)
                                HStack(spacing: 5) {
                                    if player.sleepText != nil {
                                        Image(systemName: "moon.zzz.fill")
                                            .font(.system(size: 8, weight: .bold))
                                            .foregroundStyle(tint)
                                    }
                                    Text(player.sleepText ?? item.subtitleText)
                                        .font(.system(size: 9.5))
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
                        }
                    }
                    .buttonStyle(.plain)

                    Spacer(minLength: 2)

                    Button {
                        player.skipBackward(15)
                    } label: {
                        Image(systemName: "gobackward.15")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 26, height: 30)
                            .foregroundStyle(.secondary)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        player.toggle()
                    } label: {
                        ZStack {
                            if player.isBuffering {
                                ProgressView().scaleEffect(0.55).frame(width: 28, height: 30)
                            } else {
                                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(tint)
                                    .frame(width: 28, height: 30)
                            }
                        }
                    }
                    .buttonStyle(.plain)

                    Button {
                        Haptics.tap()
                        player.next()
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.system(size: 13, weight: .bold))
                            .frame(width: 24, height: 30)
                            .foregroundStyle(.secondary)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(player.queue.count < 2)

                    // Полное закрытие плеера: останавливает звук и убирает плашку.
                    Button {
                        Haptics.warning()
                        player.stop()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .frame(width: 26, height: 30)
                            .foregroundStyle(.secondary)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(tint.opacity(0.20), lineWidth: 0.8)
            )
            .padding(.horizontal, 10)
            .padding(.bottom, tabBarInset)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            // v3.3.3: нативный sheet вместо fullScreenCover — смахивание вниз
            // работает в любой точке экрана и с любой высоты прокрутки.
            .sheet(isPresented: $showPlayer) {
                NowPlayingView()
                    .environmentObject(theme)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
                    .presentationCornerRadius(28)
                    // Непрозрачный фон шторки: с `Color.clear` под нижней safe area
                    // просвечивали кнопки экрана под плеером («Открытые порты»).
                    .presentationBackground { Color.black }
            }
        }
    }
}

// MARK: - Палитра обложки (живой фон плеера)

enum ArtworkPalette {
    /// Средний цвет обложки: из него собирается «дорогой» градиент фона.
    static func average(_ image: UIImage?) -> UIColor? {
        guard let image else { return nil }
        let side: CGFloat = 8
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
        let small = renderer.image { _ in
            image.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        guard let cg = small.cgImage,
              let data = cg.dataProvider?.data,
              let bytes = CFDataGetBytePtr(data) else { return nil }
        let length = CFDataGetLength(data)
        let bpp = max(1, cg.bitsPerPixel / 8)
        var r = 0.0, g = 0.0, b = 0.0, n = 0.0
        var index = 0
        while index + bpp <= length {
            r += Double(bytes[index])
            if bpp > 2 {
                g += Double(bytes[index + 1])
                b += Double(bytes[index + 2])
            }
            n += 1
            index += bpp
        }
        guard n > 0 else { return nil }
        return UIColor(red: r / n / 255, green: g / n / 255, blue: b / n / 255, alpha: 1)
    }
}

/// Фон полноэкранного плеера: тёмная база и два мягких пятна цвета обложки.
struct PlayerBackdrop: View {
    let artColor: UIColor?
    let tint: Color

    private var base: Color { Color(red: 0.05, green: 0.05, blue: 0.07) }
    private var glow: Color { artColor.map { Color($0) } ?? tint }

    var body: some View {
        // Сплошная непрозрачная основа — самый нижний слой, на всю площадь
        // с safe area: ни один пиксель экрана под плеером не просвечивает.
        base
            .ignoresSafeArea()
            .overlay {
                GeometryReader { geo in
                    ZStack {
                        Circle()
                            .fill(glow.opacity(0.55))
                            .frame(width: geo.size.width * 1.1)
                            .blur(radius: 120)
                            .offset(x: -geo.size.width * 0.25, y: -geo.size.height * 0.22)
                        Circle()
                            .fill((artColor.map { Color($0) } ?? tint).opacity(0.30))
                            .frame(width: geo.size.width * 0.9)
                            .blur(radius: 140)
                            .offset(x: geo.size.width * 0.32, y: geo.size.height * 0.30)
                        LinearGradient(colors: [.clear, .black.opacity(0.55)],
                                       startPoint: .center, endPoint: .bottom)
                    }
                }
            }
            .ignoresSafeArea()
            .drawingGroup()
            .allowsHitTesting(false)
    }
}

// MARK: - Полноэкранный плеер

private enum PlayerPanel: String, CaseIterable, Identifiable {
    case lyrics = "Текст"
    case queue = "Очередь"

    var id: String { rawValue }
}

struct NowPlayingView: View {
    @ObservedObject private var player = MediaPlayer.shared
    @ObservedObject private var clock = MediaPlayer.shared.clock
    @ObservedObject private var library = MediaLibrary.shared
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss
    @State private var panel: PlayerPanel = .lyrics
    @State private var artColor: UIColor?
    @State private var showSettings = false
    @State private var showEqualizer = false
    @State private var radioNote: String?

    private var tint: Color { theme.button ?? theme.accent ?? Color(red: 0.20, green: 0.66, blue: 0.72) }

    var body: some View {
        ZStack {
            // Сплошная подложка на всю площадь: ни одна кнопка нижнего экрана
            // не просвечивает через плеер, включая нижнюю safe area.
            Color.black.ignoresSafeArea()
            PlayerBackdrop(artColor: artColor, tint: tint)
            ScrollView {
                VStack(spacing: 16) {
                    VStack(spacing: 16) {
                        artwork
                        titles
                    }
                    .contentShape(Rectangle())
                    .simultaneousGesture(dismissDrag)
                    seek
                    controls
                    extras
                    panelPicker
                    panelBody
                }
                .padding(.horizontal, 22)
                .padding(.top, 6)
                .padding(.bottom, 30)
            }
            .scrollIndicators(.hidden)

            VStack(spacing: 0) {
                topBar
                Spacer()
            }
        }
        .onAppear {
            refreshPalette()
        }
        .presentationBackground(.black)
        .onChange(of: player.current?.path) { _, _ in refreshPalette() }
        .onReceive(player.$artwork) { _ in refreshPalette() }
        .sheet(isPresented: $showSettings) {
            PlayerSettingsSheet()
                .environmentObject(theme)
        }
        .sheet(isPresented: $showEqualizer) {
            EqualizerView()
                .environmentObject(theme)
        }
    }

    /// Смахнули вниз по верхней зоне (обложка + название) — плеер сразу сворачивается.
    /// Жест `simultaneous`, поэтому вертикальная прокрутка текста и очереди не ломается;
    /// основное закрытие в нативном sheet делают индикатор и системный жест.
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

    private func refreshPalette() {
        let color = ArtworkPalette.average(player.artwork)
        withAnimation(.easeInOut(duration: 0.6)) { artColor = color }
    }

    private var topBar: some View {
        HStack {
            Button {
                Haptics.tap()
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(.white.opacity(0.14), in: Circle())
            }
            .buttonStyle(.plain)

            Spacer()

            Text(player.current?.isVideo == true ? "Видео" : "Музыка")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.6))

            Spacer()

            Button {
                Haptics.select()
                showSettings = true
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: 34, height: 34)
                    .background(.white.opacity(0.14), in: Circle())
            }
            .buttonStyle(.plain)

            Button {
                Haptics.select()
                if let item = player.current { library.toggleFavorite(item) }
            } label: {
                Image(systemName: isFavorite ? "star.fill" : "star")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(isFavorite ? .yellow : .white.opacity(0.85))
                    .frame(width: 34, height: 34)
                    .background(.white.opacity(0.14), in: Circle())
            }
            .buttonStyle(.plain)

            // Остановить и закрыть плеер целиком.
            Button {
                Haptics.warning()
                player.stop()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: 34, height: 34)
                    .background(.white.opacity(0.14), in: Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
    }

    private var isFavorite: Bool {
        guard let item = player.current else { return false }
        return library.isFavorite(item)
    }

    /// Большая квадратная обложка 1:1 — как в Apple Music.
    private var artwork: some View {
        ArtworkView(image: player.artwork, tint: tint, corner: 22,
                    isVideo: player.current?.isVideo ?? false, playing: player.isPlaying)
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .shadow(color: (artColor.map { Color($0) } ?? tint).opacity(0.55), radius: 30, y: 14)
            .scaleEffect(player.isPlaying ? 1 : 0.94)
            .animation(.spring(response: 0.45, dampingFraction: 0.8), value: player.isPlaying)
            .padding(.top, 64)
    }

    private var titles: some View {
        VStack(spacing: 4) {
            Text(player.current?.title ?? "Ничего не играет")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineLimit(2)
            // Артист, а не название сервера: на месте «Navidrome» — живой исполнитель.
            Text(player.current?.subtitleText ?? "")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(1)
            HStack(spacing: 6) {
                QualityBadge(quality: player.current?.isAudio == true ? player.quality : nil, tint: .white)
                if let quality = player.current?.isAudio == true ? player.quality : nil,
                   !quality.detailText.isEmpty {
                    Text(quality.detailText)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1)
                }
            }
            .padding(.top, 2)
        }
    }

    private var seek: some View {
        VStack(spacing: 0) {
            SeekBar(value: clock.position, total: clock.duration, tint: .white) { target in
                player.seek(to: target)
            }
            HStack {
                Text(Self.clock(clock.position))
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.55))
                Spacer()
                Text(clock.duration > 0 ? "-" + Self.clock(max(0, clock.duration - clock.position)) : "--:--")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .padding(.top, -2)
        }
    }

    private var controls: some View {
        VStack(spacing: 12) {
            HStack(spacing: 30) {
                Button {
                    player.toggleShuffle()
                } label: {
                    Image(systemName: "shuffle")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(player.shuffle ? .white : .white.opacity(0.45))
                }
                .buttonStyle(.plain)

                Button {
                    Haptics.tap()
                    player.previous()
                } label: {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)

                Button {
                    player.toggle()
                } label: {
                    ZStack {
                        Circle().fill(.white).frame(width: 68, height: 68)
                        if player.isBuffering {
                            ProgressView()
                                .scaleEffect(0.95)
                                .tint(.black)
                        } else {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 27, weight: .bold))
                                .foregroundStyle(.black)
                                .offset(x: player.isPlaying ? 0 : 2)
                        }
                    }
                    .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
                }
                .buttonStyle(.plain)

                Button {
                    Haptics.tap()
                    player.next()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)

                Button {
                    player.cycleRepeat()
                } label: {
                    Image(systemName: player.repeatMode.icon)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(player.repeatMode.isOn ? .white : .white.opacity(0.45))
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 26) {
                Button {
                    player.skipBackward(15)
                } label: {
                    Image(systemName: "gobackward.15")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                }
                .buttonStyle(.plain)

                Button {
                    player.skipForward(15)
                } label: {
                    Image(systemName: "goforward.15")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 2)
        }
    }

    private var extras: some View {
        // v4.1.3: горизонтальная прокрутка вместо сжатия — пилюли никогда
        // не переносятся на вторую строку («Эквалайзе/р» больше не бывает).
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    AirPlayButton(tint: .white, activeTint: .white)
                        .frame(width: 22, height: 22)
                    Text("AirPlay")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.white.opacity(0.12), in: Capsule())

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
                    Label(player.sleepText ?? "Сон", systemImage: "moon.zzz.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(player.sleepActive ? .white : .white.opacity(0.75))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.white.opacity(player.sleepActive ? 0.22 : 0.12), in: Capsule())
                }

                if let item = player.current {
                    Menu {
                        if library.isOffline(item) {
                            Button(role: .destructive) {
                                library.removeOffline(item)
                            } label: { Label("Удалить из офлайна", systemImage: "trash") }
                        } else {
                            Button {
                                library.saveOffline([item])
                            } label: { Label("Сохранить в офлайн", systemImage: "arrow.down.circle") }
                        }
                        Button {
                            Haptics.select()
                            showSettings = true
                        } label: { Label("Настройки воспроизведения", systemImage: "slider.horizontal.3") }
                        Button(role: .destructive) {
                            player.stop()
                            dismiss()
                        } label: { Label("Остановить", systemImage: "stop.fill") }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white.opacity(0.8))
                            .frame(width: 34, height: 30)
                            .background(.white.opacity(0.12), in: Capsule())
                    }
                }

                Button {
                    Haptics.select()
                    showEqualizer = true
                } label: {
                    Label("Эквалайзер", systemImage: "slider.vertical.3")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(AudioEqualizer.shared.enabled ? .white : .white.opacity(0.75))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.white.opacity(AudioEqualizer.shared.enabled ? 0.22 : 0.12), in: Capsule())
                }

                Button {
                    Haptics.select()
                    Task { await player.playRadio() }
                } label: {
                    Label("Радио", systemImage: "dot.radiowaves.left.and.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.white.opacity(0.12), in: Capsule())
                }
            }
            .padding(.vertical, 1)
        }
        .scrollClipDisabled()
    }

    private var panelPicker: some View {
        Picker("Панель", selection: $panel) {
            ForEach(PlayerPanel.allCases) { value in
                Text(value.rawValue).tag(value)
            }
        }
        .pickerStyle(.segmented)
        .padding(.top, 4)
    }

    @ViewBuilder
    private var panelBody: some View {
        switch panel {
        case .lyrics:
            lyricsCard
        case .queue:
            queueCard
        }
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

    /// Крупный читаемый текст: текущая строка подсвечена и сама едет в центр.
    private var karaoke: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 14) {
                    ForEach(Array(player.lyrics.enumerated()), id: \.element.id) { pair in
                        let current = pair.offset == player.lyricIndex
                        Text(pair.element.text.isEmpty ? "· · ·" : pair.element.text)
                            .font(.system(size: current ? 20 : 15,
                                          weight: current ? .bold : .medium))
                            .foregroundStyle(current ? .white : .white.opacity(0.45))
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .id(pair.offset)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                Haptics.select()
                                player.seek(to: max(0, pair.element.time))
                            }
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

    private var queueCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Далее · \(player.upNext.count)")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white.opacity(0.6))
                Spacer()
                Text("Очередь \(player.index + 1)/\(player.queue.count)")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.white.opacity(0.4))
            }
            LazyVStack(spacing: 2) {
                ForEach(Array(player.queue.enumerated()), id: \.element.id) { pair in
                    let position = pair.offset
                    let item = pair.element
                    HStack(spacing: 7) {
                        if position == player.index {
                            Image(systemName: "waveform")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                                .symbolEffect(.variableColor.iterative, isActive: player.isPlaying)
                                .frame(width: 14)
                        } else {
                            Text("\(position + 1)")
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.35))
                                .frame(width: 14, alignment: .trailing)
                        }
                        Button {
                            Haptics.select()
                            player.play(at: position)
                        } label: {
                            Text(item.title)
                                .font(.system(size: 11.5, weight: position == player.index ? .semibold : .regular))
                                .foregroundStyle(position == player.index ? .white : .white.opacity(0.8))
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)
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
                    .background(position == player.index ? Color.white.opacity(0.12) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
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

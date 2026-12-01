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
                        onScrub(part * total)
                    }
            )
        }
        .frame(height: 24)
    }
}

// MARK: - Мини-плеер

/// Полоска под экраном: играет поверх всех вкладок, звук не прерывается.
struct MiniPlayerBar: View {
    @ObservedObject private var player = MediaPlayer.shared
    @EnvironmentObject var theme: ThemeSettings
    @State private var showPlayer = false

    private var tint: Color { theme.button ?? theme.accent ?? Color(red: 0.20, green: 0.66, blue: 0.72) }

    var body: some View {
        if let item = player.current {
            VStack(spacing: 0) {
                GeometryReader { geo in
                    let fraction = player.duration > 0
                        ? max(0, min(1, player.position / player.duration)) : 0
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Color.primary.opacity(0.07))
                        Rectangle().fill(tint.opacity(0.85))
                            .frame(width: geo.size.width * fraction)
                    }
                }
                .frame(height: 2)

                HStack(spacing: 9) {
                    Button {
                        Haptics.tap()
                        showPlayer = true
                    } label: {
                        HStack(spacing: 9) {
                            ArtworkView(image: player.artwork, tint: tint, corner: 9,
                                        isVideo: item.isVideo, playing: player.isPlaying)
                                .frame(width: 36, height: 36)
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
                                    Text(player.sleepText ?? item.folder)
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    if let quality = player.quality {
                                        QualityBadge(quality: quality, tint: tint, compact: true)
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
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 15, weight: .bold))
                            .frame(width: 28, height: 30)
                            .foregroundStyle(tint)
                            .contentShape(Rectangle())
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
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .strokeBorder(tint.opacity(0.22), lineWidth: 0.8)
            )
            .shadow(color: Color.black.opacity(0.16), radius: 12, y: 4)
            .padding(.horizontal, 10)
            .padding(.bottom, 4)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .fullScreenCover(isPresented: $showPlayer) {
                NowPlayingView()
                    .environmentObject(theme)
            }
        }
    }
}

// MARK: - Полноэкранный плеер

private enum PlayerPanel: String, CaseIterable, Identifiable {
    case queue = "Очередь"
    case lyrics = "Текст"

    var id: String { rawValue }
}

struct NowPlayingView: View {
    @ObservedObject private var player = MediaPlayer.shared
    @ObservedObject private var library = MediaLibrary.shared
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss
    @State private var panel: PlayerPanel = .queue
    @State private var showSleep = false

    private var tint: Color { theme.button ?? theme.accent ?? Color(red: 0.20, green: 0.66, blue: 0.72) }

    var body: some View {
        NavigationStack {
            ZStack {
                AuroraBackground(accent: tint).ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 14) {
                        artwork
                        titles
                        seek
                        controls
                        extras
                        panelPicker
                        panelBody
                    }
                    .padding(.horizontal, 22)
                    .padding(.bottom, 26)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 15, weight: .bold))
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        if let item = player.current { library.toggleFavorite(item) }
                    } label: {
                        Image(systemName: isFavorite ? "star.fill" : "star")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(isFavorite ? .yellow : Color.secondary)
                    }
                }
            }
        }
        .presentationDragIndicator(.visible)
    }

    private var isFavorite: Bool {
        guard let item = player.current else { return false }
        return library.isFavorite(item)
    }

    private var artwork: some View {
        ArtworkView(image: player.artwork, tint: tint, corner: 32,
                    isVideo: player.current?.isVideo ?? false, playing: player.isPlaying)
            .frame(maxWidth: .infinity)
            .frame(height: 250)
            .shadow(color: tint.opacity(0.35), radius: 26, y: 10)
            .padding(.top, 6)
    }

    private var titles: some View {
        VStack(spacing: 5) {
            Text(player.current?.title ?? "Ничего не играет")
                .font(.system(size: 19, weight: .bold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
            Text(player.current?.folder ?? "")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                QualityBadge(quality: player.quality, tint: tint)
                if let quality = player.quality, !quality.detailText.isEmpty {
                    Text(quality.detailText)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 2)
        }
    }

    private var seek: some View {
        VStack(spacing: 2) {
            SeekBar(value: player.position, total: player.duration, tint: tint) { target in
                player.seek(to: target)
            }
            HStack {
                Text(Self.clock(player.position))
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(player.duration > 0 ? "-" + Self.clock(max(0, player.duration - player.position)) : "--:--")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 26) {
                Button {
                    player.toggleShuffle()
                } label: {
                    Image(systemName: "shuffle")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(player.shuffle ? tint : Color.secondary)
                }
                .buttonStyle(.plain)

                Button {
                    Haptics.tap()
                    player.previous()
                } label: {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 22, weight: .semibold))
                }
                .buttonStyle(.plain)

                Button {
                    player.toggle()
                } label: {
                    ZStack {
                        Circle().fill(tint.opacity(0.16)).frame(width: 64, height: 64)
                        if player.isBuffering && player.isPlaying {
                            ProgressView().scaleEffect(0.9)
                        } else {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 25, weight: .bold))
                                .foregroundStyle(tint)
                        }
                    }
                }
                .buttonStyle(.plain)

                Button {
                    Haptics.tap()
                    player.next()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 22, weight: .semibold))
                }
                .buttonStyle(.plain)

                Button {
                    player.cycleRepeat()
                } label: {
                    Image(systemName: player.repeatMode.icon)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(player.repeatMode.isOn ? tint : Color.secondary)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 12) {
                Button {
                    player.skipBackward(15)
                } label: {
                    Label("15", systemImage: "gobackward.15")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .glassPill(tint: tint)
                }
                .buttonStyle(.plain)

                Text("± 15 сек")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)

                Button {
                    player.skipForward(15)
                } label: {
                    Label("15", systemImage: "goforward.15")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .glassPill(tint: tint)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 2)
    }

    private var extras: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                AirPlayButton(tint: .secondaryLabel, activeTint: UIColor(tint))
                    .frame(width: 24, height: 24)
                Text("AirPlay")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .glassPill(tint: tint)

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
                    .foregroundStyle(player.sleepActive ? tint : Color.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .glassPill(tint: tint, active: player.sleepActive)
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
                    Button(role: .destructive) {
                        player.stop()
                        dismiss()
                    } label: { Label("Остановить", systemImage: "stop.fill") }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .glassPill(tint: tint)
                }
            }

            Spacer()
        }
    }

    private var panelPicker: some View {
        HStack {
            Picker("Панель", selection: $panel) {
                ForEach(PlayerPanel.allCases) { value in
                    Text(value.rawValue).tag(value)
                }
            }
            .pickerStyle(.segmented)
            .padding(.top, 4)
        }
    }

    @ViewBuilder
    private var panelBody: some View {
        switch panel {
        case .queue:
            queueCard
        case .lyrics:
            lyricsCard
        }
    }

    private var queueCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Далее · \(player.upNext.count)")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("Очередь \(player.index + 1)/\(player.queue.count)")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
            }
            ForEach(Array(player.queue.enumerated()), id: \.element.id) { pair in
                let position = pair.offset
                let item = pair.element
                HStack(spacing: 7) {
                    if position == player.index {
                        Image(systemName: "waveform")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(tint)
                            .symbolEffect(.variableColor.iterative, isActive: player.isPlaying)
                            .frame(width: 14)
                    } else {
                        Text("\(position + 1)")
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .frame(width: 14, alignment: .trailing)
                    }
                    Button {
                        Haptics.select()
                        player.play(at: position)
                    } label: {
                        Text(item.title)
                            .font(.system(size: 11.5, weight: position == player.index ? .semibold : .regular))
                            .foregroundStyle(position == player.index ? tint : Color.primary)
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                    Spacer(minLength: 4)
                    Text(item.ext.uppercased())
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.tertiary)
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
                            .foregroundStyle(.tertiary)
                            .frame(width: 20, height: 20)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(position == player.index ? tint.opacity(0.10) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            if player.queue.isEmpty {
                Text("Очередь пуста")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .padding(.leading, 8)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: tint, padding: 0)
    }

    private var lyricsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Текст песни")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !player.lyrics.isEmpty {
                    Text("\(player.lyrics.count) строк")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                }
            }
            if player.lyrics.isEmpty {
                Text("Рядом с треком нет файла .lrc — в папке на SSD нужен файл с тем же именем, что и трек.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 7) {
                            ForEach(Array(player.lyrics.enumerated()), id: \.element.id) { pair in
                                Text(pair.element.text.isEmpty ? "· · ·" : pair.element.text)
                                    .font(.system(size: 13,
                                                  weight: pair.offset == player.lyricIndex ? .semibold : .regular))
                                    .foregroundStyle(pair.offset == player.lyricIndex ? tint : Color.primary.opacity(0.75))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .id(pair.offset)
                                    .onTapGesture {
                                        player.seek(to: max(0, pair.element.time))
                                    }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .frame(maxHeight: 260)
                    .onChange(of: player.lyricIndex) { _, value in
                        guard value >= 0 else { return }
                        withAnimation(.easeInOut(duration: 0.25)) {
                            proxy.scrollTo(value, anchor: .center)
                        }
                    }
                }
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: tint, padding: 0)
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

// MARK: - Видео (MP4 / MOV / M4V)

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

/// Встроенный видеоплеер: скорость, AirPlay, субтитры и звуковые дорожки — системные,
/// плюс баннер «Следующая серия» для видео из той же папки.
struct VideoPlayerScreen: View {
    @ObservedObject private var player = MediaPlayer.shared
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss
    @State private var rate: Float = 1

    private var tint: Color { theme.button ?? theme.accent ?? Color(red: 0.20, green: 0.66, blue: 0.72) }

    private var remaining: Double {
        max(0, player.duration - player.position)
    }

    private var showNext: Bool {
        player.nextVideo != nil && player.duration > 0 && remaining < 45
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
                        if let item = player.current { player.savePosition(player.position, for: item.path) }
                        dismiss()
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
                        player.savePosition(player.position, for: player.current?.path ?? "")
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
                player.savePosition(player.position, for: item.path)
            }
        }
    }

    static func rateName(_ value: Double) -> String {
        String(format: "%gx", value)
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

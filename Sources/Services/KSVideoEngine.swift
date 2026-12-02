import AVFoundation
import Combine
import Foundation
import KSPlayer
import SwiftUI
import UIKit

// MARK: - Видеодвижок на KSPlayer

/// Проигрывает ЛЮБОЙ контейнер (MKV, AVI, TS, WMV, FLV, WebM и т.д.) прямо в приложении:
/// FFmpeg разбирает файл, VideoToolbox декодирует, Metal рисует кадр (HDR10 / Dolby Vision),
/// а субтитры (PGS, ASS, SRT) рисуются поверх видео SwiftUI-слоем.
@MainActor
final class KSVideoEngine: ObservableObject {

    @Published private(set) var isPlaying = false
    @Published private(set) var isPreparing = true
    @Published private(set) var duration: Double = 0
    @Published private(set) var position: Double = 0
    @Published private(set) var audioTracks: [String] = []
    @Published private(set) var audioIndexes: [Int32] = []
    @Published private(set) var subtitleTracks: [String] = []
    @Published private(set) var subtitleIndexes: [Int32] = []
    @Published private(set) var selectedAudio: Int32 = -1
    @Published private(set) var selectedSubtitle: Int32 = -1
    @Published private(set) var rate: Float = 1
    @Published private(set) var subtitleParts: [SubtitlePart] = []
    @Published private(set) var isPipActive = false
    @Published var errorText: String?

    /// Колбэк «файл доиграл до конца» — экран предлагает следующую серию.
    var onFinished: (() -> Void)?

    private(set) var layer: KSPlayerLayer?
    let options = KSOptions()
    let subtitleModel = SubtitleModel()

    private weak var surface: UIView?
    private var cancellables = Set<AnyCancellable>()
    private var tracksLoaded = false
    private var subtitleSourceLoaded = false

    init() {
        // Субтитры рисуем сами: забираем готовые части из SubtitleModel.
        subtitleModel.$parts
            .receive(on: DispatchQueue.main)
            .sink { [weak self] parts in
                Task { @MainActor in self?.subtitleParts = parts }
            }
            .store(in: &cancellables)
    }

    var canUsePiP: Bool { layer?.player.pipController != nil }

    // MARK: Управление

    func load(url: URL, startAt seconds: Double = 0) {
        cleanup()
        tracksLoaded = false
        subtitleSourceLoaded = false
        position = max(0, seconds)
        duration = 0
        isPreparing = true
        isPlaying = false
        rate = 1
        errorText = nil
        subtitleParts = []
        audioTracks = []
        audioIndexes = []
        subtitleTracks = []
        subtitleIndexes = []
        selectedAudio = -1
        selectedSubtitle = -1
        subtitleModel.selectedSubtitleInfo = nil
        subtitleModel.subtitleDelay = 0
        // Заодно подтягивает внешние субтитры, лежащие рядом с файлом на SSD.
        subtitleModel.url = url

        options.startPlayTime = max(0, seconds)
        options.startPlayRate = 1
        options.isSeekedAutoPlay = true
        options.autoSelectEmbedSubtitle = true
        options.canStartPictureInPictureAutomaticallyFromInline = true
        options.hardwareDecode = true
        options.isLoopPlay = false
        // Свои кнопки «плей/пауза» в системе не нужны — не дублируем пульт приложения.
        options.registerRemoteControll = false
        options.videoDelay = 0

        let layer = KSPlayerLayer(url: url, isAutoPlay: true, options: options, delegate: self)
        self.layer = layer
        attach(to: surface)
        isPlaying = true
    }

    func stop() {
        cleanup()
        isPlaying = false
        isPreparing = false
    }

    /// Вкладывает видео-вью KSPlayer в контейнер экрана.
    func attach(to container: UIView?) {
        guard let container else { return }
        surface = container
        guard let view = layer?.player.view, view.superview !== container else { return }
        view.frame = container.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(view)
    }

    func toggle() {
        if isPlaying { pause() } else { play() }
    }

    func play() {
        layer?.play()
        isPlaying = true
    }

    func pause() {
        layer?.pause()
        isPlaying = false
    }

    func seek(to seconds: Double) {
        guard let layer, duration > 0 else { return }
        let target = max(0, min(seconds, duration))
        position = target
        layer.seek(time: target, autoPlay: true) { _ in }
    }

    func skip(_ delta: Double) {
        seek(to: position + delta)
    }

    func setRate(_ value: Float) {
        rate = value
        layer?.player.playbackRate = value
    }

    // MARK: Дорожки

    func selectAudio(_ index: Int32) {
        guard let layer else { return }
        guard let track = layer.player.tracks(mediaType: .audio).first(where: { $0.trackID == index }) else { return }
        layer.player.select(track: track)
        selectedAudio = index
    }

    func selectSubtitle(_ index: Int32) {
        guard let layer else { return }
        if index < 0 {
            subtitleModel.selectedSubtitleInfo = nil
            selectedSubtitle = -1
            return
        }
        if let track = layer.player.tracks(mediaType: .subtitle).first(where: { $0.trackID == index }) {
            layer.player.select(track: track)
        }
        if let info = layer.player.subtitleDataSouce?.infos.first(where: { $0.subtitleID == String(index) }) {
            subtitleModel.selectedSubtitleInfo = info
        }
        selectedSubtitle = index
    }

    /// Сдвиг субтитров: плюс — раньше, минус — позже.
    func setSubtitleDelay(_ milliseconds: Int) {
        subtitleModel.subtitleDelay = Double(milliseconds) / 1000.0
    }

    /// Сдвиг звука: плюс — звук позже (видео идёт на столько же раньше).
    func setAudioDelay(_ milliseconds: Int) {
        options.videoDelay = -Double(milliseconds) / 1000.0
    }

    // MARK: PiP

    func togglePip() {
        guard let layer else { return }
        layer.isPipActive.toggle()
        isPipActive = layer.isPipActive
    }

    // MARK: Служебное

    private func cleanup() {
        layer?.delegate = nil
        layer?.stop()
        layer?.player.view?.removeFromSuperview()
        layer = nil
    }

    private func refreshTracks() {
        guard let layer else { return }
        let audio = layer.player.tracks(mediaType: .audio)
        audioIndexes = audio.map { $0.trackID }
        audioTracks = audio.enumerated().map { index, track in
            Self.title(for: track, fallback: "Звук \(index + 1)")
        }
        if let enabled = audio.first(where: { $0.isEnabled }) {
            selectedAudio = enabled.trackID
        } else if selectedAudio == -1, let first = audio.first {
            selectedAudio = first.trackID
        }

        let subs = layer.player.tracks(mediaType: .subtitle)
        subtitleIndexes = subs.map { $0.trackID }
        subtitleTracks = subs.enumerated().map { index, track in
            Self.title(for: track, fallback: "Субтитры \(index + 1)")
        }
    }

    private func refreshSubtitleSource() -> Bool {
        guard let layer, let source = layer.player.subtitleDataSouce else { return false }
        subtitleModel.addSubtitle(dataSouce: source)
        let infos = source.infos
        guard !infos.isEmpty else { return false }
        if subtitleModel.selectedSubtitleInfo == nil,
           let info = infos.first(where: { $0.isEnabled }) {
            subtitleModel.selectedSubtitleInfo = info
            selectedSubtitle = Int32(info.subtitleID) ?? -1
        }
        return true
    }

    private static func title(for track: MediaPlayerTrack, fallback: String) -> String {
        let name = track.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let language = track.languageCode?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !name.isEmpty, !language.isEmpty, name.lowercased() != language.lowercased() {
            return "\(name) · \(language)"
        }
        if !name.isEmpty { return name }
        if !language.isEmpty { return language }
        return fallback
    }
}

// MARK: - KSPlayerLayerDelegate

extension KSVideoEngine: KSPlayerLayerDelegate {

    func player(layer: KSPlayerLayer, state: KSPlayerState) {
        switch state {
        case .readyToPlay:
            isPreparing = false
            isPlaying = layer.player.isPlaying
            refreshTracks()
            tracksLoaded = true
            // Встроенные субтитры иногда появляются чуть позже готовности —
            // добираем их в тике ниже, пока список дорожек не появится.
            subtitleSourceLoaded = refreshSubtitleSource()
        case .buffering, .preparing:
            if position < 0.5 { isPreparing = true }
        case .bufferFinished:
            isPlaying = true
            isPreparing = false
        case .paused:
            isPlaying = false
        case .playedToTheEnd:
            isPlaying = false
        case .error:
            isPreparing = false
            isPlaying = false
            if errorText == nil { errorText = "Не удалось открыть видео" }
        case .initialized:
            break
        }
    }

    func player(layer: KSPlayerLayer, currentTime: TimeInterval, totalTime: TimeInterval) {
        if totalTime.isFinite, totalTime > 0, abs(totalTime - duration) > 0.3 {
            duration = totalTime
        }
        if currentTime.isFinite, currentTime >= 0 {
            position = currentTime
        }
        _ = subtitleModel.subtitle(currentTime: currentTime)
        if !tracksLoaded, layer.player.isReadyToPlay {
            refreshTracks()
            tracksLoaded = true
        }
        if !subtitleSourceLoaded, layer.player.isReadyToPlay {
            subtitleSourceLoaded = refreshSubtitleSource()
        }
    }

    func player(layer: KSPlayerLayer, finish error: Error?) {
        if let error {
            isPlaying = false
            isPreparing = false
            if errorText == nil { errorText = error.localizedDescription }
            return
        }
        isPlaying = false
        onFinished?()
    }

    func player(layer: KSPlayerLayer, bufferedCount: Int, consumeTime: TimeInterval) {
        // Прогресс буфера не показываем: экран рисует свою «крутилку».
    }
}

// MARK: - Слой видео

/// UIView-контейнер, в который KSPlayer выводит картинку.
struct KSVideoSurface: UIViewRepresentable {
    let engine: KSVideoEngine

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .black
        engine.attach(to: view)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        engine.attach(to: uiView)
    }
}

// MARK: - Субтитры поверх видео

/// Рисует текущие субтитры: текст (SRT/ASS) или картинку (PGS/DVD).
struct KSSubtitleOverlay: View {
    let parts: [SubtitlePart]

    var body: some View {
        VStack {
            Spacer()
            ForEach(parts) { part in
                if let image = part.image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .padding(.horizontal, 12)
                } else if let text = part.text {
                    Text(AttributedString(text))
                        .font(.system(size: SubtitleModel.textFontSize, weight: SubtitleModel.textBold ? .bold : .regular))
                        .foregroundStyle(SubtitleModel.textColor)
                        .multilineTextAlignment(.center)
                        .shadow(color: .black.opacity(0.9), radius: 1, x: 1, y: 1)
                        .padding(.horizontal, 24)
                }
            }
            .padding(.bottom, 96)
        }
        .allowsHitTesting(false)
    }
}

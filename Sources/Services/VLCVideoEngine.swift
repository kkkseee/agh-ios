import AVFoundation
import Foundation
import SwiftUI
import UIKit
import MobileVLCKit

// MARK: - Встроенный движок VLCKit

/// Проигрывает ЛЮБОЙ контейнер (MKV, AVI, TS, WMV, FLV, WebM и т.д.) прямо в приложении:
/// картинка рисуется в `UIView`, звук идёт через AVAudioSession VLC, дорожки переключаются.
final class VLCVideoEngine: NSObject, ObservableObject, VLCMediaPlayerDelegate {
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
    @Published var errorText: String?

    /// Колбэк «файл доиграл до конца» — экран предлагает следующую серию.
    var onFinished: (() -> Void)?

    let player = VLCMediaPlayer(options: [])
    private var ticker: Timer?
    private var pendingStart: Double = 0
    private var loadedPath: String = ""

    var drawable: UIView? {
        didSet {
            if let drawable {
                drawable.backgroundColor = .black
                player.drawable = drawable
            }
        }
    }

    override init() {
        super.init()
        player.delegate = self
        activateAudioSession()
    }

    deinit {
        ticker?.invalidate()
    }

    private func activateAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [])
        try? session.setActive(true)
    }

    // MARK: Управление

    func load(url: URL, startAt seconds: Double = 0) {
        loadedPath = url.absoluteString
        pendingStart = max(0, seconds)
        position = pendingStart
        duration = 0
        isPreparing = true
        errorText = nil
        let media = VLCMedia(url: url)
        media.addOption(":network-caching=1200")
        player.media = media
        if let drawable { player.drawable = drawable }
        player.play()
        isPlaying = true
        startTicker()
    }

    func stop() {
        ticker?.invalidate()
        ticker = nil
        player.stop()
        isPlaying = false
    }

    func toggle() {
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            player.play()
            isPlaying = true
        }
    }

    func play() {
        player.play()
        isPlaying = true
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func seek(to seconds: Double) {
        guard duration > 0 else { return }
        let target = max(0, min(seconds, duration))
        position = target
        player.position = Float(target / duration)
    }

    func skip(_ delta: Double) {
        seek(to: position + delta)
    }

    func setRate(_ value: Float) {
        rate = value
        player.rate = value
    }

    func selectAudio(_ index: Int32) {
        player.currentAudioTrackIndex = index
        selectedAudio = index
    }

    func selectSubtitle(_ index: Int32) {
        player.currentVideoSubTitleIndex = index
        selectedSubtitle = index
    }

    /// Как вписывать картинку: «вписать» целиком или заполнить экран с обрезкой.
    func setFit(_ fill: Bool) {
        player.videoFitMode = fill ? .larger : .smaller
    }

    /// Принудительное соотношение сторон (16:9, 4:3); nil — как в файле.
    func setAspect(_ ratio: String?) {
        player.videoAspectRatio = ratio
    }

    /// Сдвиг субтитров в миллисекундах (VLCKit хранит микросекунды).
    func setSubtitleDelay(_ milliseconds: Int) {
        player.currentVideoSubTitleDelay = milliseconds * 1000
    }

    /// Сдвиг звуковой дорожки в миллисекундах.
    func setAudioDelay(_ milliseconds: Int) {
        player.currentAudioPlaybackDelay = milliseconds * 1000
    }

    // MARK: Служебное

    private func startTicker() {
        ticker?.invalidate()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.syncTime()
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func syncTime() {
        let total = Double(player.media?.length.intValue ?? 0) / 1000.0
        if total > 0, abs(total - duration) > 0.3 { duration = total }
        let ms = Double(player.time.intValue)
        if ms >= 0, duration > 0 {
            position = min(duration, ms / 1000.0)
        }
        syncTracksIfNeeded()
        if pendingStart > 1, duration > 0 {
            let target = pendingStart
            pendingStart = 0
            player.position = Float(min(target, duration) / duration)
        }
    }

    private var tracksSynced = false

    private func syncTracksIfNeeded() {
        guard !tracksSynced else { return }
        let names = player.audioTrackNames as? [String] ?? []
        let indexes = (player.audioTrackIndexes as? [NSNumber] ?? []).map { $0.int32Value }
        let subNames = player.videoSubTitlesNames as? [String] ?? []
        let subIndexes = (player.videoSubTitlesIndexes as? [NSNumber] ?? []).map { $0.int32Value }
        guard !names.isEmpty || !subNames.isEmpty else { return }
        audioTracks = names
        audioIndexes = indexes
        subtitleTracks = subNames
        subtitleIndexes = subIndexes
        selectedAudio = player.currentAudioTrackIndex
        selectedSubtitle = player.currentVideoSubTitleIndex
        tracksSynced = true
    }

    // MARK: VLCMediaPlayerDelegate

    func mediaPlayerStateChanged(_ aNotification: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            switch self.player.state {
            case .playing:
                self.isPlaying = true
                self.isPreparing = false
            case .paused, .stopped:
                self.isPlaying = false
                if self.player.state == .stopped, self.isPreparing == false, self.position > 1 {
                    self.onFinished?()
                }
            case .error:
                self.isPlaying = false
                self.isPreparing = false
                self.errorText = "VLC не смог открыть файл"
            case .buffering, .opening, .esAdded:
                if self.position < 0.5 { self.isPreparing = true }
            default:
                break
            }
            self.syncTime()
        }
    }

    func mediaPlayerTimeChanged(_ aNotification: Notification) {
        DispatchQueue.main.async { [weak self] in self?.syncTime() }
    }
}

// MARK: - Слой видео

/// UIView, в который VLCKit выводит картинку.
struct VLCVideoSurface: UIViewRepresentable {
    let engine: VLCVideoEngine

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .black
        engine.drawable = view
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        if engine.drawable !== uiView { engine.drawable = uiView }
    }
}

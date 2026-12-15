import AVFoundation
import Foundation
import MediaToolbox
import SwiftUI

// MARK: - Настройки эквалайзера (читаются аудиопотоком)

/// Снимок настроек, который читает аудиопоток. Обновляется с главного потока
/// под замком: на блок аудио берётся один снимок, а не 10 значений на семпл.
final class EQSettings {
    static let bands: [Float] = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]

    private let lock = NSLock()
    private var _gains: [Float] = Array(repeating: 0, count: 10)
    private var _normalize = false

    var gains: [Float] {
        lock.lock(); defer { lock.unlock() }
        return _gains
    }

    var normalize: Bool {
        lock.lock(); defer { lock.unlock() }
        return _normalize
    }

    func update(gains: [Float], normalize: Bool) {
        lock.lock()
        _gains = gains
        _normalize = normalize
        lock.unlock()
    }
}

// MARK: - Biquad

/// Одна полоса эквалайзера: peaking-фильтр по формулам Audio EQ Cookbook.
struct EQBiquad {
    var b0: Float = 1
    var b1: Float = 0
    var b2: Float = 0
    var a1: Float = 0
    var a2: Float = 0
    var z1: Float = 0
    var z2: Float = 0

    mutating func reset() { z1 = 0; z2 = 0 }

    @inline(__always)
    mutating func process(_ x: Float) -> Float {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }

    static func peaking(frequency: Float, gainDB: Float, sampleRate: Float) -> EQBiquad {
        var filter = EQBiquad()
        guard abs(gainDB) > 0.05, frequency > 10, frequency < sampleRate / 2 else { return filter }
        let a = pow(10, gainDB / 40)
        let w0 = 2 * Float.pi * frequency / sampleRate
        let cosW = cos(w0)
        let alpha = sin(w0) / (2 * 1.4)
        let a0 = 1 + alpha / a
        filter.b0 = (1 + alpha * a) / a0
        filter.b1 = (-2 * cosW) / a0
        filter.b2 = (1 - alpha * a) / a0
        filter.a1 = (-2 * cosW) / a0
        filter.a2 = (1 - alpha / a) / a0
        return filter
    }
}

/// Обработчик аудио: 10 полос + мягкое выравнивание громкости.
final class EQTapProcessor {
    private let settings: EQSettings
    private var filters: [[EQBiquad]] = [[], []]
    private var gains: [Float] = Array(repeating: 0, count: 10)
    private var normalize = false
    private var sampleRate: Float = 44100
    private var channels = 2
    private var agc: Float = 1
    private var framesProcessed = 0

    init(settings: EQSettings) {
        self.settings = settings
    }

    func prepare(format: AudioStreamBasicDescription) {
        sampleRate = Float(format.mSampleRate > 0 ? format.mSampleRate : 44100)
        channels = max(1, Int(format.mChannelsPerFrame))
        filters = Array(repeating: [], count: max(2, channels))
        rebuild()
    }

    private func rebuild() {
        let snapshot = settings.gains
        gains = snapshot
        for channel in 0..<channels {
            filters[channel] = EQSettings.bands.enumerated().map { index, frequency in
                EQBiquad.peaking(frequency: frequency,
                                 gainDB: index < snapshot.count ? snapshot[index] : 0,
                                 sampleRate: sampleRate)
            }
        }
    }

    func process(_ list: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
        let requested = settings.gains
        if requested != gains { rebuild() }
        normalize = settings.normalize

        let buffers = UnsafeMutableAudioBufferListPointer(list)
        guard !buffers.isEmpty else { return }

        for index in 0..<buffers.count {
            guard let data = buffers[index].mData else { continue }
            let sampleCount = Int(buffers[index].mDataByteSize) / MemoryLayout<Float>.size
            guard sampleCount > 0 else { continue }
            let samples = data.bindMemory(to: Float.self, capacity: sampleCount)
            let channelCount = max(1, Int(buffers[index].mNumberChannels))

            if channelCount == 1 {
                // Один канал в буфере: у каждого буфера свой набор фильтров.
                let channel = min(index, filters.count - 1)
                let bandCount = filters[channel].count
                for i in 0..<sampleCount {
                    var value = samples[i]
                    for band in 0..<bandCount {
                        value = filters[channel][band].process(value)
                    }
                    samples[i] = value
                }
            } else {
                // Интерлив: L R L R…, для каждого канала — свои фильтры.
                let usable = sampleCount - (sampleCount % channelCount)
                for i in stride(from: 0, to: usable, by: channelCount) {
                    for channel in 0..<channelCount {
                        let slot = min(channel, filters.count - 1)
                        let bandCount = filters[slot].count
                        var value = samples[i + channel]
                        for band in 0..<bandCount {
                            value = filters[slot][band].process(value)
                        }
                        samples[i + channel] = value
                    }
                }
            }
        }

        if normalize {
            applyNormalization(buffers)
        }
        framesProcessed += frames
    }

    /// Мягкое выравнивание: если блок тихий — поднимаем, если клиппит — прижимаем.
    private func applyNormalization(_ buffers: UnsafeMutableAudioBufferListPointer) {
        var peak: Float = 0
        for index in 0..<buffers.count {
            guard let data = buffers[index].mData else { continue }
            let count = Int(buffers[index].mDataByteSize) / MemoryLayout<Float>.size
            let samples = data.bindMemory(to: Float.self, capacity: count)
            for i in 0..<count {
                peak = max(peak, abs(samples[i]))
            }
        }
        guard peak > 0.0001 else { return }
        let target: Float = peak > 0.9 ? 0.9 / peak : (peak < 0.08 ? min(2.2, 0.25 / peak) : 1)
        agc += (target - agc) * 0.08
        agc = max(0.5, min(2.2, agc))
        guard abs(agc - 1) > 0.002 else { return }
        for index in 0..<buffers.count {
            guard let data = buffers[index].mData else { continue }
            let count = Int(buffers[index].mDataByteSize) / MemoryLayout<Float>.size
            let samples = data.bindMemory(to: Float.self, capacity: count)
            for i in 0..<count {
                samples[i] = max(-0.999, min(0.999, samples[i] * agc))
            }
        }
    }
}

// MARK: - C-колбэки MTAudioProcessingTap

private func eqTapInit(tap: MTAudioProcessingTap,
                       clientInfo: UnsafeMutableRawPointer?,
                       tapStorageOut: UnsafeMutablePointer<UnsafeMutableRawPointer?>) {
    tapStorageOut.pointee = clientInfo
}

private func eqTapFinalize(tap: MTAudioProcessingTap) {
    let storage = MTAudioProcessingTapGetStorage(tap)
    Unmanaged<EQTapProcessor>.fromOpaque(storage).release()
}

private func eqTapPrepare(tap: MTAudioProcessingTap,
                          maxFrames: CMItemCount,
                          processingFormat: UnsafePointer<AudioStreamBasicDescription>) {
    let storage = MTAudioProcessingTapGetStorage(tap)
    let processor = Unmanaged<EQTapProcessor>.fromOpaque(storage).takeUnretainedValue()
    processor.prepare(format: processingFormat.pointee)
}

private func eqTapUnprepare(tap: MTAudioProcessingTap) {
    _ = tap
}

private func eqTapProcess(tap: MTAudioProcessingTap,
                          numberFrames: CMItemCount,
                          flags: MTAudioProcessingTapFlags,
                          bufferListInOut: UnsafeMutablePointer<AudioBufferList>,
                          numberFramesOut: UnsafeMutablePointer<CMItemCount>,
                          flagsOut: UnsafeMutablePointer<MTAudioProcessingTapFlags>) {
    let status = MTAudioProcessingTapGetSourceAudio(tap, numberFrames, bufferListInOut,
                                                    flagsOut, nil, numberFramesOut)
    guard status == noErr else { return }
    let storage = MTAudioProcessingTapGetStorage(tap)
    let processor = Unmanaged<EQTapProcessor>.fromOpaque(storage).takeUnretainedValue()
    processor.process(bufferListInOut, frames: Int(numberFramesOut.pointee))
}

// MARK: - Эквалайзер приложения

/// 10-полосный эквалайзер и выравнивание громкости для музыки.
///
/// Звук идёт через `AVPlayer` → `MTAudioProcessingTap` (эффекты после декодера),
/// поэтому эквалайзер работает и для FLAC с SSD, и для потока Navidrome.
@MainActor
final class AudioEqualizer: ObservableObject {
    static let shared = AudioEqualizer()

    enum Preset: String, CaseIterable, Identifiable {
        case flat = "По умолчанию"
        case bass = "Bass Boost"
        case rock = "Рок"
        case electronic = "Электроника"
        case vocal = "Вокал"
        case custom = "Свой"

        var id: String { rawValue }
    }

    static let bands: [Float] = EQSettings.bands

    let settings = EQSettings()

    @Published var enabled: Bool {
        didSet { UserDefaults.standard.set(enabled, forKey: Keys.enabled); onChange?() }
    }
    @Published var preset: Preset {
        didSet {
            UserDefaults.standard.set(preset.rawValue, forKey: Keys.preset)
            if preset != .custom {
                gains = Self.values(for: preset)
            }
            onChange?()
        }
    }
    @Published var gains: [Float] {
        didSet {
            UserDefaults.standard.set(gains, forKey: Keys.gains)
            settings.update(gains: gains, normalize: normalize)
            if !applying { onChange?() }
        }
    }
    @Published var normalize: Bool {
        didSet {
            UserDefaults.standard.set(normalize, forKey: Keys.normalize)
            settings.update(gains: gains, normalize: normalize)
            onChange?()
        }
    }

    /// Плеер подписывается, чтобы перезапустить текущий трек с новыми настройками.
    var onChange: (() -> Void)?

    private var applying = false

    private enum Keys {
        static let enabled = "eq.enabled"
        static let preset = "eq.preset"
        static let gains = "eq.gains"
        static let normalize = "eq.normalize"
    }

    private init() {
        enabled = UserDefaults.standard.bool(forKey: Keys.enabled)
        let storedPreset = UserDefaults.standard.string(forKey: Keys.preset) ?? Preset.flat.rawValue
        let restoredPreset = Preset(rawValue: storedPreset) ?? .flat
        preset = restoredPreset
        let stored = UserDefaults.standard.array(forKey: Keys.gains) as? [Float]
        if let stored, stored.count == 10 {
            gains = stored
        } else {
            gains = Self.values(for: restoredPreset)
        }
        normalize = UserDefaults.standard.bool(forKey: Keys.normalize)
        settings.update(gains: gains, normalize: normalize)
    }

    static func values(for preset: Preset) -> [Float] {
        switch preset {
        case .flat, .custom:
            return Array(repeating: 0, count: 10)
        case .bass:
            return [9, 8, 6, 3, 0, -1, -1, 0, 1, 2]
        case .rock:
            return [5, 3, 1, -1, -2, 0, 2, 4, 5, 5]
        case .electronic:
            return [6, 4, 1, 0, -2, 2, 1, 2, 5, 6]
        case .vocal:
            return [-3, -2, 0, 2, 4, 5, 4, 2, 0, -1]
        }
    }

    func setGain(_ value: Float, at index: Int) {
        guard gains.indices.contains(index) else { return }
        applying = true
        gains[index] = max(-12, min(12, value))
        applying = false
        if preset != .custom {
            preset = .custom
        }
        settings.update(gains: gains, normalize: normalize)
        onChange?()
    }

    func reset() {
        gains = Array(repeating: 0, count: 10)
        preset = .flat
    }

    /// Микс с обработчиком для AVPlayerItem. `nil` — эквалайзер выключен.
    func makeMix(asset: AVAsset) -> AVAudioMix? {
        guard enabled else { return nil }
        // tracks(withMediaType:) синхронный: нужен до старта воспроизведения.
        guard let track = asset.tracks(withMediaType: .audio).first else { return nil }
        let processor = EQTapProcessor(settings: settings)
        let pointer = Unmanaged.passRetained(processor).toOpaque()

        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: pointer,
            init: eqTapInit,
            finalize: eqTapFinalize,
            prepare: eqTapPrepare,
            unprepare: eqTapUnprepare,
            process: eqTapProcess
        )
        // В Xcode 26 (Swift 6.2) последний параметр MTAudioProcessingTapCreate помечен
        // CF_RETURNS_RETAINED (CM_RETURNS_RETAINED_PARAMETER) и импортируется как
        // MTAudioProcessingTap?, без обёртки Unmanaged. На старых Xcode — наоборот.
        #if compiler(>=6.2)
        var tap: MTAudioProcessingTap?
        #else
        var tap: Unmanaged<MTAudioProcessingTap>?
        #endif
        let status = MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks,
                                                kMTAudioProcessingTapCreationFlag_PostEffects,
                                                &tap)
        #if compiler(>=6.2)
        let createdTap = tap
        #else
        let createdTap = tap?.takeRetainedValue()
        #endif
        guard status == noErr, let tapObject = createdTap else {
            Unmanaged<EQTapProcessor>.fromOpaque(pointer).release()
            return nil
        }
        let parameters = AVMutableAudioMixInputParameters(track: track)
        parameters.audioTapProcessor = tapObject
        let mix = AVMutableAudioMix()
        mix.inputParameters = [parameters]
        return mix
    }
}

import AVFoundation
import AudioToolbox
import Combine
import MediaPlayer
import SwiftUI
import UIKit

/// Ключ UserDefaults для сдвига текста: вынесен на уровень файла, чтобы читаться
/// в инициализаторе @Published-свойства без обращений к @MainActor-статике класса.
private let lyricsOffsetDefaultsKey = "agh.lyricsOffset"

// MARK: - Модели медиа

/// Расширения, которые AVPlayer проигрывает нативно (без внешнего плеера).
enum MediaKind {
    static let audio: Set<String> = ["flac", "alac", "m4a", "mp3", "wav", "aac", "aif", "aiff", "ogg", "opus"]
    static let nativeVideo: Set<String> = ["mp4", "m4v", "mov"]
    /// Всё, что AVPlayer не открывает, а встроенный движок KSPlayer (FFmpeg) — открывает.
    static let foreignVideo: Set<String> = ["mkv", "avi", "ts", "wmv", "webm", "flv", "m2ts", "mpg", "mpeg", "3gp", "ogv"]

    static func isAudio(_ ext: String) -> Bool { audio.contains(ext.lowercased()) }
    static func isNativeVideo(_ ext: String) -> Bool { nativeVideo.contains(ext.lowercased()) }
    static func isForeignVideo(_ ext: String) -> Bool { foreignVideo.contains(ext.lowercased()) }
    static func isVideo(_ ext: String) -> Bool { isNativeVideo(ext) || isForeignVideo(ext) }
    /// С v4.1.1 в приложении есть KSPlayer (FFmpeg + VideoToolbox + Metal), поэтому играется любое видео.
    static func isPlayable(_ ext: String) -> Bool { isAudio(ext) || isVideo(ext) }
}

/// Один файл в очереди плеера.
struct MediaItem: Identifiable, Hashable, Codable {
    let path: String
    let name: String
    let size: Int
    let ext: String
    /// Подпись под названием (артист для треков Navidrome).
    var subtitle: String? = nil
    /// id трека в Navidrome: по нему строятся поток, обложка, текст и скробблинг.
    var navidromeID: String? = nil
    /// Качество из метаданных Navidrome (suffix, битность, частота, битрейт):
    /// бейдж «FLAC · 24 бит · 96 кГц» появляется сразу, без зонда потока.
    var qualityTag: AudioQuality? = nil
    /// Длительность трека в секундах, если её знает источник (каталог Navidrome).
    /// v4.1.6: уходит параметром `duration` в LRCLIB — так подтягивается текст именно
    /// этой версии песни, а не Radio Edit / live с другим временем.
    var duration: Int? = nil

    var id: String { path }
    /// «ABBA - Dancing Queen» — имя без расширения.
    var title: String { (name as NSString).deletingPathExtension }
    /// Папка файла: «Music» или «2020».
    var folder: String {
        if isNavidrome { return "Navidrome" }
        let last = (folderPath as NSString).lastPathComponent
        return last.isEmpty ? "SSD" : last
    }
    /// Подпись под названием в плеере: настоящий артист трека.
    /// Название сервера («Navidrome») в плеере не показываем — на его месте качество.
    var subtitleText: String {
        if let subtitle, !subtitle.trimmingCharacters(in: .whitespaces).isEmpty {
            return subtitle
        }
        return isNavidrome ? "Музыка" : folder
    }
    /// Полный путь папки внутри SSD: «Music/ABBA».
    var folderPath: String { (path as NSString).deletingLastPathComponent }
    var isAudio: Bool { MediaKind.isAudio(ext) }
    var isVideo: Bool { MediaKind.isVideo(ext) }
    var isNativeVideo: Bool { MediaKind.isNativeVideo(ext) }
    var isForeignVideo: Bool { MediaKind.isForeignVideo(ext) }
    var isPlayable: Bool { MediaKind.isPlayable(ext) }
    var isLossless: Bool { ["flac", "alac", "wav", "aif", "aiff"].contains(ext.lowercased()) }

    var sizeText: String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f.string(fromByteCount: Int64(size))
    }
}

extension FileEntry {
    /// Файл из списка SSD как элемент очереди плеера.
    var media: MediaItem {
        MediaItem(path: path, name: name, size: size, ext: ext)
    }
}

/// Бейдж качества: «FLAC · 24 бит · 96 кГц» или «MP3 · 320 кбит/с».
struct AudioQuality: Codable, Equatable, Hashable {
    var codec: String = ""
    var bits: Int?
    var sampleRate: Int?
    var channels: Int?
    /// Битрейт в битах в секунду (Navidrome отдаёт кбит/с — переводим при разборе).
    var bitrate: Int?

    var isHiRes: Bool { (sampleRate ?? 0) > 48000 || (bits ?? 0) > 16 }

    /// Lossless: важны битность и частота. У lossy главное — битрейт.
    var isLossless: Bool {
        ["FLAC", "ALAC", "WAV", "PCM", "AIFF", "AIF", "APE", "DSF", "DFF"]
            .contains(codec.uppercased())
    }

    /// Битрейт для показа в кбит/с; значения ниже 15 000 считаем уже килобитами.
    var bitrateKbps: Int? {
        guard let bitrate, bitrate > 0 else { return nil }
        return bitrate < 15_000 ? bitrate : (bitrate / 1000)
    }

    var shortText: String {
        var parts: [String] = []
        if !codec.isEmpty { parts.append(codec) }
        if isLossless {
            if let bits, bits > 0 { parts.append("\(bits) бит") }
            if let rate = sampleRate, rate > 0 { parts.append(Self.rateText(rate)) }
            if parts.count == 1, let kbps = bitrateKbps { parts.append("\(kbps) кбит/с") }
        } else if let kbps = bitrateKbps {
            parts.append("\(kbps) кбит/с")
        } else if let rate = sampleRate, rate > 0 {
            parts.append(Self.rateText(rate))
        }
        return parts.joined(separator: " · ")
    }

    /// Короткая подпись для строки списка: «FLAC 24/96» или «MP3 320».
    var compactText: String {
        guard !codec.isEmpty else { return "" }
        if isLossless, let bits, bits > 0, let rate = sampleRate, rate > 0 {
            return "\(codec) \(bits)/\(Int((Double(rate) / 1000).rounded()))"
        }
        if let kbps = bitrateKbps { return "\(codec) \(kbps)" }
        if isLossless, let bits, bits > 0 { return "\(codec) \(bits) бит" }
        if let rate = sampleRate, rate > 0 { return "\(codec) \(Self.rateText(rate))" }
        return codec
    }

    /// Достаточно ли данных для полноценного бейджа: либо битность + частота,
    /// либо битрейт. Если нет — включается точный зонд потока.
    var hasDetails: Bool {
        if !codec.isEmpty, (bits ?? 0) > 0, (sampleRate ?? 0) > 0 { return true }
        return bitrateKbps != nil
    }

    var detailText: String {
        var parts: [String] = []
        if let channels {
            parts.append(channels == 1 ? "моно" : (channels == 2 ? "стерео" : "\(channels) кан."))
        }
        if !isLossless, let rate = sampleRate, rate > 0 {
            parts.append(Self.rateText(rate))
        }
        if isLossless, let kbps = bitrateKbps { parts.append("\(kbps) кбит/с") }
        return parts.joined(separator: " · ")
    }

    static func rateText(_ hz: Int) -> String {
        let value = Double(hz) / 1000.0
        if abs(value.rounded() - value) < 0.01 {
            return "\(Int(value.rounded())) кГц"
        }
        let text = String(format: "%.1f", value).replacingOccurrences(of: ".", with: ",")
        return "\(text) кГц"
    }
}

enum RepeatMode: String {
    case off, all, one

    var icon: String {
        switch self {
        case .off, .all: return "repeat"
        case .one: return "repeat.1"
        }
    }

    var isOn: Bool { self != .off }
}

// MARK: - Быстрые часы воспроизведения

/// Отдельный лёгкий объект для позиции и длительности: тик каждые 0.5 с обновляет
/// только полоски прогресса, а не весь экран со списком из 400 строк (120 Гц).
@MainActor
final class PlaybackClock: ObservableObject {
    @Published var position: Double = 0 {
        didSet { touchedAt = Date() }
    }
    @Published var duration: Double = 0
    /// Когда позиция обновилась в последний раз: караоке сглаживает между тиками (0.5 с).
    var touchedAt = Date()
}

// MARK: - Плеер

/// Единый плеер приложения: музыка с SSD в оригинальном качестве, видео в AVPlayer,
/// фоновое воспроизведение, экран блокировки, мини-плеер и AirPlay.
@MainActor
final class MediaPlayer: ObservableObject {
    static let shared = MediaPlayer()

    // Состояние
    @Published private(set) var current: MediaItem?
    @Published private(set) var queue: [MediaItem] = []
    @Published private(set) var index = 0
    @Published private(set) var isPlaying = false
    /// Крутилка только до первого кадра: как только трек пошёл — всегда чёткая кнопка.
    @Published private(set) var isBuffering = false
    /// Прогресс вынесен в отдельный объект, чтобы тик не перерисовывал списки.
    let clock = PlaybackClock()
    var position: Double {
        get { clock.position }
        set { clock.position = newValue }
    }
    var duration: Double {
        get { clock.duration }
        set { clock.duration = newValue }
    }
    /// true, когда видео играет встроенный KSPlayer, а не AVPlayer.
    @Published private(set) var isEmbeddedVideo = false
    @Published private(set) var quality: AudioQuality?
    @Published var shuffle = false
    @Published var repeatMode: RepeatMode = .off
    @Published var errorText: String?
    /// Прежний порядок очереди до включения shuffle — чтобы выключение вернуло его.
    private var shuffleBackup: (queue: [MediaItem], index: Int)?
    /// Токен потоков, если на роутере заведён /root/ghm/media_token.
    @Published var mediaToken: String = UserDefaults.standard.string(forKey: "agh_media_token") ?? "" {
        didSet { UserDefaults.standard.set(mediaToken, forKey: "agh_media_token") }
    }

    // v3.3: обложка, текст, таймер сна и очередь
    @Published private(set) var artwork: UIImage? {
        // v4.1.5: счётчик смен обложки — для вьюх, которым нужно узнать о приходе
        // картинки уже после записи свойства (см. artworkRevision).
        didSet { artworkRevision &+= 1 }
    }
    /// Сколько раз менялась обложка. `@Published` рассылает событие в willSet, то есть
    /// до записи в `artwork`: читать `player.artwork` прямо в `.onReceive(player.$artwork)`
    /// нельзя — там ещё старая картинка (чаще всего `nil` у трека, который только начал
    /// грузить обложку). Плеер слушает этот счётчик и получает уже актуальное значение.
    @Published private(set) var artworkRevision = 0
    @Published private(set) var lyrics: [LyricLine] = []
    /// Простой текст без таймкодов (из тегов или LRCLIB) — когда синхронного текста нет.
    @Published private(set) var plainLyrics: String?
    @Published private(set) var lyricIndex = -1
    private var hasStartedPlayback = false
    /// Начали смотреть через KSPlayer — дальше вся очередь идёт там же (без двойного звука).
    /// Действует только пока играет текущее видео: музыка всегда возвращается в AVPlayer.
    private var embeddedSession = false
    /// Наблюдение за статусом элемента AVPlayer: ошибка сразу уходит в журнал.
    private var statusObservation: NSKeyValueObservation?
    /// Звёздочка на экране блокировки повторяет избранное приложения.
    private var favoritesSink: AnyCancellable?
    @Published private(set) var sleepEndDate: Date?
    @Published private(set) var sleepRemaining: Int?
    @Published private(set) var sleepAtEnd = false

    // MARK: Настройки воспроизведения (v4.0)
    // Хранятся в UserDefaults: экран настроек, плеер и мини-плеер читают одно и то же.
    @Published var gapless: Bool = UserDefaults.standard.bool(forKey: "agh.gapless") {
        didSet { UserDefaults.standard.set(gapless, forKey: "agh.gapless") }
    }
    @Published var automix: Bool = UserDefaults.standard.bool(forKey: "agh.automix") {
        didSet { UserDefaults.standard.set(automix, forKey: "agh.automix") }
    }
    @Published var crossfadeSeconds: Int = UserDefaults.standard.integer(forKey: "agh.crossfade") {
        didSet {
            let clamped = max(0, min(12, crossfadeSeconds))
            if clamped != crossfadeSeconds { crossfadeSeconds = clamped; return }
            UserDefaults.standard.set(clamped, forKey: "agh.crossfade")
        }
    }
    @Published var nonStop: Bool = UserDefaults.standard.bool(forKey: "agh.nonstop") {
        didSet { UserDefaults.standard.set(nonStop, forKey: "agh.nonstop") }
    }
    @Published var soundFeedback: Bool = UserDefaults.standard.bool(forKey: "agh.soundfeedback") {
        didSet { UserDefaults.standard.set(soundFeedback, forKey: "agh.soundfeedback") }
    }

    /// Кроссфейд: второй AVPlayer плавно вводит следующий трек и глушит текущий.
    private var fadePlayer: AVPlayer?
    private var fadeTimer: Timer?
    private var fadeNextIndex: Int?
    private var isCrossfading = false
    private var crossfadeStartedFor: String?
    /// Предзагрузка следующего трека для перехода без паузы.
    private var preloadedItem: AVPlayerItem?
    private var preloadedIndex: Int?
    private var extendingQueue = false
    /// Трек, по которому уже отправили «прослушано» в Navidrome (один раз на трек).
    private var scrobbledPath: String?
    /// Трек, уже учтённый в «Итогах» (перезапуск из-за эквалайзера не добавляет прослушивание).
    private var countedPath: String?
    private var equalizerWired = false

    /// Основной плеер. При кроссфейде ссылка меняется на уже играющий новый
    /// плеер — поэтому `var`, а не `let`.
    private(set) var player = AVPlayer()
    /// Адрес роутера без порта, например http://192.168.8.1.
    var baseURL: String = "http://192.168.8.1"

    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var failObserver: NSObjectProtocol?
    private var interruptionsObserver: NSObjectProtocol?
    private var wired = false
    private var wasPlayingBeforeInterruption = false
    private var pendingSeek: Double?
    private var metaCache: [String: RemoteMeta] = [:]
    private var lyricsCache: [String: (lines: [LyricLine], plain: String?)] = [:]
    private var lrclibMisses: [String: Bool] = [:]

    private init() {
        player.actionAtItemEnd = .pause
        player.allowsExternalPlayback = true
        player.automaticallyWaitsToMinimizeStalling = true
        wire()
        wireEqualizer()
    }

    // MARK: Адреса

    func streamURL(_ item: MediaItem) -> URL? {
        // Трек Navidrome: поток отдаёт Subsonic API (/rest/stream), с токен-авторизацией.
        if item.isNavidrome, let id = item.navidromeID {
            return NavidromeClient.shared.streamURL(songID: id)
        }
        let base = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        // Медиа-сервер на роутере (:8095) умеет Range/206 — по нему AVPlayer перематывает.
        var link = "\(base):8095/media/\(MediaPlayer.encodePath(item.path))"
        let token = mediaToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty {
            let t = token.addingPercentEncoding(withAllowedCharacters: MediaPlayer.querySet) ?? ""
            link += "?t=\(t)"
        }
        // v6.8: `?token=` рядом с `t=` — его ждёт медиасервер в паре с ключом приложения.
        return URL(string: AGHTokenStore.shared.appendingToken(to: link))
    }

    static let querySet: CharacterSet = {
        var set = CharacterSet.urlQueryAllowed
        set.remove(charactersIn: "&+=?")
        return set
    }()

    /// Кодирует путь по компонентам: пробелы и кириллица не ломают URL.
    static func encodePath(_ path: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#%")
        return path.split(separator: "/", omittingEmptySubsequences: false)
            .map { String($0).addingPercentEncoding(withAllowedCharacters: allowed) ?? "" }
            .joined(separator: "/")
    }

    var streamLink: String { current.flatMap { streamURL($0)?.absoluteString } ?? "" }

    /// Заголовки для AVURLAsset: токен уходит заголовком, а не в открытом URL.
    var streamHeaders: [String: String] {
        var out: [String: String] = [:]
        let token = mediaToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty { out["X-Media-Token"] = token }
        if let agh = AGHTokenStore.shared.queryToken { out["X-AGH-Token"] = agh }
        return out
    }

    private func asset(for item: MediaItem) -> AVURLAsset? {
        // Офлайн-копия на телефоне всегда приоритетнее: играет без Wi-Fi.
        if let local = MediaLibrary.shared.localURL(for: item) {
            return AVURLAsset(url: local)
        }
        guard let url = streamURL(item) else { return nil }
        let headers = streamHeaders
        if headers.isEmpty {
            return AVURLAsset(url: url)
        }
        return AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
    }

    // MARK: Управление

    /// Включить папку: играет с выбранного трека и дальше по порядку.
    func play(items: [MediaItem], startingAt item: MediaItem) {
        guard item.isPlayable else { return }
        queue = items.filter { $0.isPlayable }
        index = queue.firstIndex(of: item) ?? 0
        // При включённом shuffle хвост очереди сразу перемешивается: список в плеере
        // и реальное воспроизведение — один и тот же порядок.
        if shuffle {
            shuffleBackup = nil
            reshuffleTail()
        }
        startCurrent()
    }

    func play(_ item: MediaItem) {
        play(items: [item], startingAt: item)
    }

    /// Видео с запомненного места: перемотка применяется, как только файл готов.
    func playVideo(_ item: MediaItem, from seconds: Double = 0) {
        play(items: [item], startingAt: item)
        if seconds > 1 {
            pendingSeek = seconds
        }
    }

    /// Перемотка, которая дождётся готовности элемента (для потокового видео).
    func setPendingSeek(_ seconds: Double) {
        if seconds > 1 { pendingSeek = seconds }
    }

    private func startCurrent(prepared: AVPlayerItem? = nil) {
        guard index >= 0, index < queue.count else { return }
        let item = queue[index]
        preloadedItem = nil
        preloadedIndex = nil
        crossfadeStartedFor = nil
        isCrossfading = false
        fadeTimer?.invalidate()
        fadePlayer?.pause()
        fadePlayer = nil
        player.volume = 1
        if let old = current, old.isVideo, old.path != item.path {
            clearPosition(for: old.path)
        }
        if let old = current, old.isAudio, old.path != item.path, duration > 600 {
            savePosition(position, for: old.path)
        }
        current = item
        if item.isAudio, countedPath != item.path {
            countedPath = item.path
            PlayStats.shared.note(item, artist: item.subtitle ?? (metaCache[item.path]?.artist ?? ""))
        }
        quality = item.qualityTag
        duration = 0
        position = 0
        errorText = nil
        hasStartedPlayback = false
        isBuffering = item.isAudio
        artwork = ArtworkCache.shared.image(for: Self.artKey(item))
        lyrics = []
        plainLyrics = nil
        lyricIndex = -1
        // KSPlayer — только для текущей видео-сессии: MKV/AVI/TS и видео, которое уже
        // смотрели через KSPlayer. Музыка (и обычное видео без ручного переключения) всегда
        // идёт через AVPlayer, иначе после фильма оставался захваченный KSPlayer звук.
        if item.isForeignVideo || (item.isVideo && embeddedSession) {
            // MKV/AVI/TS/WMV/FLV — встроенный KSPlayer, AVPlayer трогать не нужно.
            if item.isForeignVideo { embeddedSession = true }
            isEmbeddedVideo = true
            player.pause()
            player.replaceCurrentItem(with: nil)
            isPlaying = false
            updateNowPlaying()
            Task { await loadExtras(for: item) }
            return
        }
        // Запускается музыка или нативное видео — KS-сессия закрывается полностью.
        embeddedSession = false
        isEmbeddedVideo = false
        guard let asset = asset(for: item) else {
            errorText = "Неверный адрес файла"
            isBuffering = false
            return
        }
        let playerItem = prepared ?? AVPlayerItem(asset: asset)
        playerItem.preferredForwardBufferDuration = 6
        // 10-полосный эквалайзер: обработка звука после декодера (FLAC с SSD и Navidrome).
        if item.isAudio, let mix = AudioEqualizer.shared.makeMix(asset: asset) {
            playerItem.audioMix = mix
        }
        player.replaceCurrentItem(with: playerItem)
        observeStatus(of: playerItem, item: item)
        activateAudioSession()
        player.play()
        isPlaying = true
        // аудио длиннее 10 минут продолжаем с места остановки
        if item.isAudio {
            let saved = savedPosition(for: item.path)
            if saved > 30 { pendingSeek = saved }
        }
        updateNowPlaying()
        if let id = item.navidromeID {
            scrobbledPath = nil
            Task { await NavidromeClient.shared.scrobble(songID: id, submission: false) }
        }
        if !item.isNavidrome || !(item.qualityTag?.hasDetails ?? false) {
            Task { await probeQuality(item: item, asset: asset) }
        }
        Task { await loadExtras(for: item) }
        if item.isAudio, prepared == nil { playTrackChangeSound() }
    }

    /// Перевести текущее видео (даже MP4) на встроенный KSPlayer: AVPlayer замолкает.
    func switchToEmbedded() {
        guard let item = current, item.isVideo else { return }
        embeddedSession = true
        isEmbeddedVideo = true
        player.pause()
        player.replaceCurrentItem(with: nil)
        isPlaying = false
        isBuffering = false
        updateNowPlaying()
    }

    /// Закрыли экран видео: гасим KS-сессию и мёртвую плашку мини-плеера.
    /// После фильма музыка снова открывается в AVPlayer, как обычный трек.
    func endVideoSession() {
        embeddedSession = false
        isEmbeddedVideo = false
        if current?.isVideo == true {
            stop()
        }
    }

    func toggle() {
        guard current != nil else { return }
        if isEmbeddedVideo { return }  // видео в KSPlayer управляет свой экран
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            activateAudioSession()
            player.play()
            isPlaying = true
        }
        updateNowPlaying()
        Haptics.tap()
    }

    func pause() {
        if isCrossfading { resetCrossfade() }
        player.pause()
        isPlaying = false
        updateNowPlaying()
    }

    func resume() {
        guard current != nil else { return }
        activateAudioSession()
        player.play()
        isPlaying = true
        updateNowPlaying()
    }

    /// «Радио по треку»: очередь из похожих песен Navidrome (getSimilarSongs2).
    func playRadio(from item: MediaItem? = nil) async {
        guard let source = item ?? current else { return }
        var seedID: String?
        if let id = source.navidromeID {
            seedID = id
        } else {
            let pair = identity(for: source, meta: metaCache[source.path])
            let search = await NavidromeClient.shared.search([pair.artist, pair.title].joined(separator: " "))
            seedID = search.songs.first?.id
        }
        guard let seedID else {
            errorText = "Navidrome не нашёл этот трек — радио не собрать"
            return
        }
        let similar = await NavidromeClient.shared.similarSongs(songID: seedID, count: 40)
        let items = similar.map { $0.mediaItem }
        guard !items.isEmpty else {
            errorText = "Похожих треков в медиатеке не нашлось"
            return
        }
        queue = items
        index = 0
        startCurrent()
    }

    func next() {
        guard !queue.isEmpty else { return }
        if index + 1 < queue.count {
            let prepared = (preloadedIndex == index + 1) ? preloadedItem : nil
            index += 1
            startCurrent(prepared: prepared)
        } else if repeatMode == .all {
            if shuffle {
                // Круг закончился — новый случайный круг без текущего трека.
                let playing = current
                var rest = queue
                if let playing { rest.removeAll { $0 == playing } }
                rest.shuffle()
                queue = playing.map { rest + [$0] } ?? rest
                index = 0
            } else {
                index = 0
            }
            startCurrent()
        } else if nonStop {
            // Музыка нон-стоп: папка кончилась — добираем похожие треки с SSD.
            isPlaying = true
            Task {
                await extendQueueNonStop()
                if index + 1 < queue.count {
                    index += 1
                    startCurrent()
                }
            }
        } else {
            player.pause()
            isPlaying = false
            updateNowPlaying()
        }
    }

    func previous() {
        guard !queue.isEmpty else { return }
        if position > 4 {
            seek(to: 0)
            return
        }
        if index > 0 {
            index -= 1
            startCurrent()
        } else if repeatMode == .all {
            index = max(0, queue.count - 1)
            startCurrent()
        } else {
            seek(to: 0)
        }
    }

    func play(at newIndex: Int) {
        guard newIndex >= 0, newIndex < queue.count else { return }
        index = newIndex
        startCurrent()
    }

    func seek(to seconds: Double) {
        let upper = duration > 0 ? duration : seconds
        let target = max(0, min(seconds, upper))
        position = target
        let time = CMTime(seconds: target, preferredTimescale: 600)
        player.seek(to: time, toleranceBefore: .zero,
                    toleranceAfter: CMTime(seconds: 0.15, preferredTimescale: 600))
        updateNowPlaying()
    }

    func toggleShuffle() {
        if shuffle {
            shuffle = false
            // Выключили — очередь возвращается к исходному порядку трека.
            if let backup = shuffleBackup, let item = current,
               let restored = backup.queue.firstIndex(of: item) {
                queue = backup.queue
                index = restored
            }
            shuffleBackup = nil
        } else {
            shuffle = true
            shuffleBackup = (queue, index)
            reshuffleTail()
        }
        Haptics.select()
    }

    /// Перемешивает только то, что ещё не сыграно: текущий трек остаётся на месте.
    private func reshuffleTail() {
        guard shuffle, queue.count > 1, index >= 0, index < queue.count else { return }
        let head = Array(queue[..<index])
        var tail = Array(queue[index...])
        let currentItem = tail.removeFirst()
        tail.shuffle()
        queue = head + [currentItem] + tail
        index = head.count
    }

    func cycleRepeat() {
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        }
        Haptics.select()
    }

    func stop() {
        resetCrossfade()
        player.pause()
        player.replaceCurrentItem(with: nil)
        current = nil
        queue = []
        index = 0
        shuffleBackup = nil
        isPlaying = false
        isBuffering = false
        isEmbeddedVideo = false
        embeddedSession = false
        statusObservation?.invalidate()
        statusObservation = nil
        position = 0
        duration = 0
        quality = nil
        artwork = nil
        lyrics = []
        plainLyrics = nil
        lyricIndex = -1
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    /// Скорость видео: 1x / 1.25x / 1.5x / 2x.
    func setRate(_ rate: Float) {
        player.rate = rate
        if rate > 0 { isPlaying = true }
        updateNowPlaying()
    }

    var rate: Float { player.rate }

    // MARK: - ±15 секунд

    func skipForward(_ seconds: Double = 15) {
        seek(to: position + seconds)
    }

    func skipBackward(_ seconds: Double = 15) {
        seek(to: max(0, position - seconds))
    }

    // MARK: - Очередь

    var upNext: [MediaItem] {
        guard index + 1 < queue.count else { return [] }
        return Array(queue[(index + 1)...])
    }

    /// Позиция между тиками: караоке подсвечивает слова плавно, а не рывками раз в 0.5 с.
    func smoothPosition(at date: Date) -> Double {
        guard isPlaying, !isEmbeddedVideo else { return position }
        let extra = date.timeIntervalSince(clock.touchedAt)
        guard extra.isFinite, extra > 0 else { return position }
        let value = position + min(0.6, extra)
        if duration > 0 { return min(duration, value) }
        return value
    }

    /// Следующая серия: следующее видео в папке, если текущее — видео.
    var nextVideo: MediaItem? {
        guard let item = current, item.isVideo, index + 1 < queue.count else { return nil }
        let next = queue[index + 1]
        return next.isVideo ? next : nil
    }

    func playNext(_ item: MediaItem) {
        guard item.isPlayable else { return }
        if let existing = queue.firstIndex(of: item) {
            if existing == index { return }
            let moved = queue.remove(at: existing)
            if existing < index { index -= 1 }
            queue.insert(moved, at: min(index + 1, queue.count))
        } else {
            if queue.isEmpty {
                queue = [item]
                index = 0
                startCurrent()
                return
            }
            queue.insert(item, at: min(index + 1, queue.count))
        }
        Haptics.select()
    }

    func addToQueue(_ items: [MediaItem]) {
        let fresh = items.filter { $0.isPlayable && !queue.contains($0) }
        guard !fresh.isEmpty else { return }
        if queue.isEmpty {
            queue = fresh
            index = 0
            startCurrent()
            return
        }
        queue.append(contentsOf: fresh)
        Haptics.select()
    }

    func removeFromQueue(at position: Int) {
        guard position >= 0, position < queue.count else { return }
        if position == index {
            queue.remove(at: position)
            if queue.isEmpty {
                stop()
                return
            }
            index = min(index, queue.count - 1)
            startCurrent()
            return
        }
        queue.remove(at: position)
        if position < index { index -= 1 }
    }

    func moveQueue(from: Int, to: Int) {
        guard from >= 0, from < queue.count else { return }
        let item = queue.remove(at: from)
        var target = to
        if target > from { target -= 1 }
        target = max(0, min(queue.count, target))
        queue.insert(item, at: target)
        if from == index {
            index = target
        } else if from < index && target >= index {
            index -= 1
        } else if from > index && target <= index {
            index += 1
        }
    }

    // MARK: - Таймер сна

    enum SleepOption {
        case minutes(Int)
        case endOfTrack
    }

    var sleepActive: Bool { sleepEndDate != nil || sleepAtEnd }

    func setSleep(_ option: SleepOption?) {
        switch option {
        case .none:
            sleepEndDate = nil
            sleepAtEnd = false
            sleepRemaining = nil
            player.volume = 1
        case .some(.endOfTrack):
            sleepEndDate = nil
            sleepAtEnd = true
            sleepRemaining = nil
            player.volume = 1
        case .some(.minutes(let minutes)):
            sleepAtEnd = false
            sleepEndDate = Date().addingTimeInterval(Double(minutes) * 60)
            sleepRemaining = minutes * 60
            player.volume = 1
        }
        Haptics.tap()
    }

    private func tickSleep() {
        guard let end = sleepEndDate else { return }
        let left = end.timeIntervalSinceNow
        sleepRemaining = max(0, Int(left.rounded()))
        if left <= 0 {
            sleepEndDate = nil
            sleepRemaining = nil
            player.volume = 1
            player.pause()
            isPlaying = false
            updateNowPlaying()
            Haptics.warning()
        } else if left <= 3 {
            player.volume = Float(max(0.02, left / 3.0))
        }
    }

    var sleepText: String? {
        if sleepAtEnd { return "до конца трека" }
        guard let left = sleepRemaining else { return nil }
        let m = left / 60
        let s = left % 60
        return String(format: "%d:%02d", m, s)
    }

    // MARK: - Обложка и текст песни

    /// v4.1.6: ручная подстройка синхронизации текста в секундах.
    /// `0` — строго по таймкодам `.lrc`; `+` — текст звучит позже (когда файл спешит),
    /// `−` — раньше (когда отстаёт). Хранится в UserDefaults и применяется и к выбору
    /// активной строки, и к пословной заливке enhanced LRC.
    @Published var lyricsOffset: Double = UserDefaults.standard.double(forKey: lyricsOffsetDefaultsKey) {
        didSet {
            let clamped = max(-3, min(3, (lyricsOffset * 10).rounded() / 10))
            if abs(clamped - lyricsOffset) > 0.0001 {
                lyricsOffset = clamped
                return
            }
            UserDefaults.standard.set(clamped, forKey: lyricsOffsetDefaultsKey)
            setLyricIndex(at: position)
        }
    }

    /// Шаг подстройки 0,1 с в пределах −3…+3 с.
    func nudgeLyrics(by delta: Double) {
        lyricsOffset = (max(-3, min(3, lyricsOffset + delta)) * 10).rounded() / 10
    }

    func resetLyricsOffset() {
        lyricsOffset = 0
    }

    private func tickLyrics() {
        guard !lyrics.isEmpty else { return }
        setLyricIndex(at: position)
    }

    /// Активная строка для позиции: одна и та же правда и для 0.5-секундного
    /// наблюдателя AVPlayer, и для быстрого тика караоке. Искусственного опережения
    /// больше нет (v4.1.6) — сдвиг задаёт только пользователь через `lyricsOffset`.
    private func setLyricIndex(at seconds: Double) {
        var current = -1
        let moment = seconds + lyricsOffset
        for (offset, line) in lyrics.enumerated() where line.time <= moment {
            current = offset
        }
        if current != lyricIndex { lyricIndex = current }
    }

    // MARK: - Быстрый тик караоке (v4.1.5)

    /// Позиция от AVPlayer приходит раз в 0.5 с — из-за этого активная строка
    /// переключалась с задержкой до полусекунды, а караоке и так отстаёт от голоса.
    /// Пока открыт плеер, считаем строку по сглаженной позиции 30 раз в секунду.
    /// Меняем `lyricIndex` только когда он реально меняется, — перерисовок не больше,
    /// чем раньше.
    private var karaokeTimer: Timer?

    func startKaraokeTicker() {
        guard karaokeTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.karaokeTick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        karaokeTimer = timer
    }

    func stopKaraokeTicker() {
        karaokeTimer?.invalidate()
        karaokeTimer = nil
    }

    private func karaokeTick() {
        guard !lyrics.isEmpty, isPlaying, !isEmbeddedVideo else { return }
        setLyricIndex(at: smoothPosition(at: Date()))
    }

    private func loadExtras(for item: MediaItem) async {
        async let art: Void = loadArtwork(for: item)
        async let song: Void = loadLyrics(for: item)
        _ = await (art, song)
    }

    static func artKey(_ item: MediaItem) -> String { "art:" + item.path }

    /// Обложка: теги в файле (роутер) → cover.jpg в папке → iTunes. Всё в памяти.
    private func loadArtwork(for item: MediaItem) async {
        let key = Self.artKey(item)
        if let cached = ArtworkCache.shared.image(for: key) {
            if current?.path == item.path { artwork = cached }
            return
        }
        if ArtworkCache.shared.isMissing(key) { return }
        var image: UIImage?
        if let url = coverURL(for: item),
           let (data, response) = try? await URLSession.shared.data(from: url),
           (response as? HTTPURLResponse)?.statusCode == 200,
           let loaded = UIImage(data: data) {
            image = loaded
        }
        if image == nil { image = await folderArtwork(for: item) }
        if image == nil { image = await iTunesArtwork(for: item) }
        guard let image else {
            ArtworkCache.shared.markMissing(key)
            // Сказать плееру, что обложки нет: иначе живой фон до конца трека
            // оставался бы цветами прошлой песни.
            if current?.path == item.path { artwork = nil }
            return
        }
        ArtworkCache.shared.store(image, for: key)
        if current?.path == item.path {
            artwork = image
            updateNowPlaying()
        }
    }

    /// GET /cover/<путь> — обложка прямо из FLAC/MP3/M4A (медиа-сервер v3.3.1).
    /// Для треков Navidrome — штатная обложка альбома из /rest/getCoverArt.
    func coverURL(for item: MediaItem) -> URL? {
        if item.isNavidrome, let id = item.navidromeID {
            return NavidromeClient.shared.coverURL(id: id, size: 600)
        }
        return routerURL(kind: "cover", item: item)
    }

    private func routerURL(kind: String, item: MediaItem) -> URL? {
        let base = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        var link = "\(base):8095/\(kind)/\(MediaPlayer.encodePath(item.path))"
        let token = mediaToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty {
            let t = token.addingPercentEncoding(withAllowedCharacters: MediaPlayer.querySet) ?? ""
            link += "?t=\(t)"
        }
        return URL(string: AGHTokenStore.shared.appendingToken(to: link))
    }

    /// Обложка из папки: cover.jpg / folder.jpg / front.png и похожие.
    private func folderArtwork(for item: MediaItem) async -> UIImage? {
        let folder = item.folderPath
        let key = "folder:" + folder
        if let cached = ArtworkCache.shared.image(for: key) { return cached }
        guard let listing = await folderEntries(folder),
              let cover = MediaArtwork.find(in: listing),
              let url = downloadURL(path: cover.path),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let image = UIImage(data: data) else { return nil }
        ArtworkCache.shared.store(image, for: key)
        return image
    }

    // MARK: - Метаданные из файла

    struct RemoteMeta {
        var title = ""
        var artist = ""
        var album = ""
        var lyrics = ""
        var hasCover = false
        /// Длительность из тегов файла, если медиа-сервер её отдаёт (необязательно).
        var duration: Int? = nil
    }

    /// GET /meta/<путь>: title, artist, album, lyrics из тегов самого файла.
    func remoteMeta(for item: MediaItem) async -> RemoteMeta? {
        if item.isNavidrome {
            var meta = RemoteMeta()
            meta.artist = item.subtitle ?? ""
            meta.title = item.title
            return meta
        }
        if let cached = metaCache[item.path] { return cached }
        guard let url = routerURL(kind: "meta", item: item),
              let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        var meta = RemoteMeta()
        meta.title = (object["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        meta.artist = (object["artist"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        meta.album = (object["album"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        meta.lyrics = object["lyrics"] as? String ?? ""
        meta.hasCover = object["has_cover"] as? Bool ?? false
        if let value = object["duration"] as? NSNumber, value.intValue > 0 {
            meta.duration = value.intValue
        }
        metaCache[item.path] = meta
        if current?.path == item.path { updateNowPlaying() }
        return meta
    }

    /// «Artist - Title.flac» → артист и название, если в тегах пусто.
    private func identity(for item: MediaItem, meta: RemoteMeta?) -> (artist: String, title: String) {
        if item.isNavidrome {
            return (item.subtitle ?? "", item.title)
        }
        var artist = meta?.artist ?? ""
        var title = meta?.title ?? ""
        let base = item.title.trimmingCharacters(in: .whitespaces)
        if let dash = base.range(of: " - ") {
            let left = String(base[..<dash.lowerBound]).trimmingCharacters(in: .whitespaces)
            let right = String(base[dash.upperBound...]).trimmingCharacters(in: .whitespaces)
            if artist.isEmpty { artist = left }
            if title.isEmpty { title = right }
        } else if title.isEmpty {
            title = base
        }
        return (artist, title)
    }

    /// Обложка из iTunes Search API (600×600), если в файле и папке её нет.
    private func iTunesArtwork(for item: MediaItem) async -> UIImage? {
        let meta = await remoteMeta(for: item)
        let pair = identity(for: item, meta: meta)
        guard !pair.title.isEmpty else { return nil }
        var components = URLComponents(string: "https://itunes.apple.com/search")
        components?.queryItems = [
            URLQueryItem(name: "term", value: (pair.artist + " " + pair.title)
                .trimmingCharacters(in: .whitespaces)),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "1")
        ]
        guard let url = components?.url,
              let (data, _) = try? await URLSession.shared.data(from: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = root["results"] as? [[String: Any]],
              let first = results.first,
              let small = first["artworkUrl100"] as? String,
              let big = URL(string: small.replacingOccurrences(of: "100x100bb", with: "600x600bb")),
              let (imageData, _) = try? await URLSession.shared.data(from: big)
        else { return nil }
        return UIImage(data: imageData)
    }

    // MARK: - Текст песни

    private func loadLyrics(for item: MediaItem) async {
        guard item.isAudio else { return }
        if let cached = lyricsCache[item.path] {
            if current?.path == item.path {
                lyrics = cached.lines
                plainLyrics = cached.plain
                lyricIndex = -1
            }
            return
        }
        // 0. Navidrome: OpenSubsonic getLyricsBySongId (синхронный .lrc из медиатеки)
        if item.isNavidrome, let id = item.navidromeID,
           let found = await NavidromeClient.shared.lyrics(songID: id) {
            if !found.lines.isEmpty {
                store(found.lines, plain: found.plain, for: item)
                return
            }
        }
        // 1. файл .lrc рядом с треком
        if let text = await lrcFile(for: item) {
            let parsed = LyricsParser.parse(text)
            if !parsed.isEmpty {
                store(parsed, plain: nil, for: item)
                return
            }
        }
        // 2. текст в тегах самого файла (VORBIS_COMMENT / USLT / ©lyr)
        if let meta = await remoteMeta(for: item), !meta.lyrics.isEmpty {
            let parsed = LyricsParser.parse(meta.lyrics)
            if !parsed.isEmpty {
                store(parsed, plain: nil, for: item)
            } else {
                store([], plain: meta.lyrics, for: item)
            }
            return
        }
        // 3. LRCLIB — общая база синхронных текстов
        if let found = await lrclib(for: item) {
            let parsed = found.synced.isEmpty ? [] : LyricsParser.parse(found.synced)
            store(parsed, plain: found.plain, for: item)
        }
    }

    private func store(_ lines: [LyricLine], plain: String?, for item: MediaItem) {
        lyricsCache[item.path] = (lines, plain)
        guard current?.path == item.path else { return }
        lyrics = lines
        plainLyrics = plain?.isEmpty == true ? nil : plain
        lyricIndex = -1
    }

    private func lrcFile(for item: MediaItem) async -> String? {
        let folder = item.folderPath
        guard let listing = await folderEntries(folder) else { return nil }
        let base = (item.name as NSString).deletingPathExtension.lowercased()
        guard let lrc = listing.first(where: {
            !$0.dir && $0.ext.lowercased() == "lrc"
                && ($0.name as NSString).deletingPathExtension.lowercased() == base
        }), let url = downloadURL(path: lrc.path),
              let (data, _) = try? await URLSession.shared.data(from: url)
        else { return nil }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }

    /// Сколько длится трек, если это можно узнать без угадывания: каталог Navidrome
    /// (`item.duration`), теги с роутера (`meta.duration`), уже известная длительность
    /// текущего трека или заголовок потока AVAsset. Нужно для параметра `duration`
    /// в LRCLIB: сервер ищет текст только при совпадении длительности (допуск ±2 с).
    private func trackSeconds(for item: MediaItem) async -> Double {
        if let known = item.duration, known > 0 { return Double(known) }
        if let known = metaCache[item.path]?.duration, known > 0 { return Double(known) }
        if current?.path == item.path, duration.isFinite, duration > 1 { return duration }
        if let asset = asset(for: item), let value = try? await asset.load(.duration) {
            let seconds = value.seconds
            if seconds.isFinite, seconds > 1 { return seconds }
        }
        return 0
    }

    private struct LrclibRecord {
        var synced: String
        var plain: String?
        var duration: Double
    }

    /// LRCLIB: syncedLyrics в формате LRC, plainLyrics как обычный текст.
    /// v4.1.6: сначала ищем по сигнатуре с `duration` — иначе LRCLIB мог отдать текст
    /// другой версии (Radio Edit / live) со сдвигом на несколько секунд. Если точного
    /// совпадения нет — безопасный фолбэк: без `duration` с проверкой длительности,
    /// затем `/api/search` с выбором записи с ближайшей длительностью.
    private func lrclib(for item: MediaItem) async -> (synced: String, plain: String?)? {
        guard lrclibMisses[item.path] == nil else { return nil }
        let meta = await remoteMeta(for: item)
        let pair = identity(for: item, meta: meta)
        guard !pair.title.isEmpty else { return nil }
        let seconds = await trackSeconds(for: item)
        let rounded = (seconds >= 1 && seconds <= 3600) ? Int(seconds.rounded()) : nil

        // 1. Точное совпадение: артист, название и длительность.
        if rounded != nil, !pair.artist.isEmpty,
           let found = await lrclibGet(artist: pair.artist, title: pair.title, duration: rounded) {
            return (found.synced, found.plain)
        }
        // 2. Без duration — только если длительность записи совпадает с нашей.
        if !pair.artist.isEmpty,
           let found = await lrclibGet(artist: pair.artist, title: pair.title, duration: nil),
           isClose(found.duration, seconds) {
            return (found.synced, found.plain)
        }
        // 3. Поиск по названию: ближайшая по длительности запись с синхронным текстом.
        if let found = await lrclibSearch(artist: pair.artist, title: pair.title, seconds: seconds) {
            return (found.synced, found.plain)
        }
        lrclibMisses[item.path] = true
        return nil
    }

    /// ±3 с — запас на округление длительности в каталогах и разбег в тегах.
    private func isClose(_ record: Double, _ seconds: Double) -> Bool {
        guard seconds > 1, record > 1 else { return false }
        return abs(record - seconds) <= 3
    }

    /// Запрос к LRCLIB с представлением клиента: в документации сервис просит
    /// указывать User-Agent — иначе ниже лимит и грубее подбор.
    private func lrclibJSON(_ components: URLComponents) async -> Any? {
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "4.1.6"
        request.setValue("AdGuardHomeManager/\(version) (https://github.com/kkkseee/agh-ios)",
                         forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let object = try? JSONSerialization.jsonObject(with: data)
        else { return nil }
        return object
    }

    private func lrclibRecord(from object: Any) -> LrclibRecord? {
        guard let root = object as? [String: Any] else { return nil }
        let synced = root["syncedLyrics"] as? String ?? ""
        let plain = root["plainLyrics"] as? String
        if synced.isEmpty && (plain ?? "").isEmpty { return nil }
        return LrclibRecord(synced: synced, plain: plain,
                            duration: (root["duration"] as? NSNumber)?.doubleValue ?? 0)
    }

    private func lrclibGet(artist: String, title: String, duration: Int?) async -> LrclibRecord? {
        var components = URLComponents(string: "https://lrclib.net/api/get")
        var items = [
            URLQueryItem(name: "artist_name", value: artist),
            URLQueryItem(name: "track_name", value: title)
        ]
        if let duration {
            items.append(URLQueryItem(name: "duration", value: String(max(1, min(3600, duration)))))
        }
        components?.queryItems = items
        guard let components, let object = await lrclibJSON(components) else { return nil }
        return lrclibRecord(from: object)
    }

    private func lrclibSearch(artist: String, title: String, seconds: Double) async -> LrclibRecord? {
        var components = URLComponents(string: "https://lrclib.net/api/search")
        if artist.isEmpty {
            components?.queryItems = [URLQueryItem(name: "q", value: title)]
        } else {
            components?.queryItems = [
                URLQueryItem(name: "track_name", value: title),
                URLQueryItem(name: "artist_name", value: artist)
            ]
        }
        guard let components, let object = await lrclibJSON(components),
              let list = object as? [[String: Any]] else { return nil }
        // Без таймкодов караоке не построить — берём только записи с синхронным текстом.
        let synced = list.compactMap { lrclibRecord(from: $0) }.filter { !$0.synced.isEmpty }
        guard !synced.isEmpty else { return nil }
        if seconds > 1 {
            let close = synced.filter { abs($0.duration - seconds) <= 5 }
            guard !close.isEmpty else { return nil }
            return close.min { abs($0.duration - seconds) < abs($1.duration - seconds) }
        }
        return synced.first
    }

    private func folderEntries(_ folder: String) async -> [FileEntry]? {
        let base = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let enc = folder.addingPercentEncoding(withAllowedCharacters: MediaPlayer.querySet) ?? ""
        guard let url0 = URL(string: "\(base):8089/cgi-bin/files?path=\(enc)") else { return nil }
        let url = AGHTokenStore.shared.urlWithToken(url0)
        guard let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return (try? decoder.decode(FileListing.self, from: data))?.entries
    }

    func downloadURL(path: String) -> URL? {
        let base = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let enc = path.addingPercentEncoding(withAllowedCharacters: MediaPlayer.querySet) ?? ""
        var link = "\(base):8089/cgi-bin/files?action=download&path=\(enc)"
        let token = mediaToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty {
            let t = token.addingPercentEncoding(withAllowedCharacters: MediaPlayer.querySet) ?? ""
            link += "&t=\(t)"
        }
        return URL(string: AGHTokenStore.shared.appendingToken(to: link))
    }

    // MARK: Позиция для видео

    private func resumeKey(_ path: String) -> String { "media.resume." + path }

    func savedPosition(for path: String) -> Double {
        UserDefaults.standard.double(forKey: resumeKey(path))
    }

    func savePosition(_ seconds: Double, for path: String) {
        if seconds > 5 {
            UserDefaults.standard.set(seconds, forKey: resumeKey(path))
        } else {
            UserDefaults.standard.removeObject(forKey: resumeKey(path))
        }
    }

    func clearPosition(for path: String) {
        UserDefaults.standard.removeObject(forKey: resumeKey(path))
    }

    // MARK: Переходы между треками (v4.0)

    /// Итоговая длительность перехода: «Автомикс» даёт минимум 2 секунды.
    var effectiveFade: Double {
        let base = Double(max(0, min(12, crossfadeSeconds)))
        return automix ? max(2, base) : base
    }

    private func maybeAdvanceSeam() {
        guard current?.isAudio == true, isPlaying, !isEmbeddedVideo, !isCrossfading else { return }
        guard duration > 8, position.isFinite, position > 0 else { return }
        let remaining = duration - position
        guard remaining.isFinite, remaining > 0, remaining < 30 else { return }
        let fade = effectiveFade
        if fade > 0, remaining <= fade + 0.45, crossfadeStartedFor != current?.path {
            startCrossfade(seconds: fade)
        } else if fade == 0, gapless, remaining <= 2.0 {
            preloadNextItem()
        }
    }

    private func preloadNextItem() {
        guard preloadedItem == nil, let next = nextIndex(nil), next != index else { return }
        let item = queue[next]
        guard item.isAudio, let asset = asset(for: item) else { return }
        let prepared = AVPlayerItem(asset: asset)
        prepared.preferredForwardBufferDuration = 8
        preloadedItem = prepared
        preloadedIndex = next
    }

    private func nextIndex(_ skip: Int?) -> Int? {
        // Порядок очереди уже учитывает shuffle — следующий всегда index + 1.
        if index + 1 < queue.count { return index + 1 }
        if repeatMode == .all { return 0 }
        return nil
    }

    /// Плавный переход: следующий трек стартует во втором плеере с нулевой громкостью.
    private func startCrossfade(seconds: Double) {
        guard let next = nextIndex(nil), next != index else { return }
        let item = queue[next]
        guard item.isAudio, let asset = asset(for: item) else { return }
        crossfadeStartedFor = current?.path
        isCrossfading = true
        fadeNextIndex = next

        // Следующий трек готовим так же, как основной: буфер и эквалайзер сразу,
        // чтобы в конце перехода этот плеер стал главным без единой пересборки.
        let incomingItem = AVPlayerItem(asset: asset)
        incomingItem.preferredForwardBufferDuration = 8
        if let mix = AudioEqualizer.shared.makeMix(asset: asset) {
            incomingItem.audioMix = mix
        }
        let fade = AVPlayer(playerItem: incomingItem)
        fade.actionAtItemEnd = .pause
        fade.allowsExternalPlayback = true
        fade.automaticallyWaitsToMinimizeStalling = true
        fade.volume = 0
        fade.play()
        fadePlayer = fade
        // Экран блокировки показывает следующий трек уже в начале перехода,
        // а не в момент, когда старый дозвучал.
        pushUpcomingNowPlaying(item)
        let started = Date()
        fadeTimer?.invalidate()
        fadeTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] timer in
            Task { @MainActor in
                guard let self else { timer.invalidate(); return }
                guard self.fadePlayer != nil else { timer.invalidate(); return }
                let progress = min(1, Date().timeIntervalSince(started) / max(0.8, seconds))
                self.fadePlayer?.volume = Float(progress)
                self.player.volume = Float(1 - progress)
                if progress >= 1 {
                    timer.invalidate()
                    self.finishCrossfade(offset: seconds)
                }
            }
        }
    }

    /// Довели кроссфейд: затухающий плеер уже играет следующий трек на полной
    /// громкости — просто делаем его основным. Ни `replaceCurrentItem`, ни `seek`,
    /// ни повторной настройки аудиосессии и эквалайзера: новый звук не прерывается
    /// ни на кадр (раньше здесь была микропауза на 4-й секунде трека).
    private func finishCrossfade(offset: Double) {
        guard let next = fadeNextIndex, next >= 0, next < queue.count,
              let incoming = fadePlayer else {
            resetCrossfade()
            return
        }
        let item = queue[next]
        if let old = current, old.isAudio, duration > 600 {
            savePosition(position, for: old.path)
        }

        // Старый трек гасим отдельно от нового: он уже на нулевой громкости.
        let outgoing = player
        outgoing.volume = 0
        outgoing.pause()

        detachTimeObserver()
        player = incoming
        player.volume = 1
        attachTimeObserver(to: player)

        fadeTimer?.invalidate()
        fadeTimer = nil
        fadePlayer = nil
        fadeNextIndex = nil
        isCrossfading = false
        crossfadeStartedFor = nil

        index = next
        current = item
        quality = item.qualityTag
        let actual = player.currentTime().seconds
        position = actual.isFinite && actual > 0 ? actual : offset
        let total = player.currentItem?.duration.seconds ?? 0
        duration = total.isFinite && total > 0 ? total : 0
        errorText = nil
        hasStartedPlayback = true
        isBuffering = false
        artwork = ArtworkCache.shared.image(for: Self.artKey(item))
        lyrics = []
        plainLyrics = nil
        lyricIndex = -1
        embeddedSession = false
        isEmbeddedVideo = false
        if let playerItem = player.currentItem {
            observeStatus(of: playerItem, item: item)
        }
        updateNowPlaying()
        if let id = item.navidromeID {
            scrobbledPath = nil
            Task { await NavidromeClient.shared.scrobble(songID: id, submission: false) }
        }
        if !item.isNavidrome || !(item.qualityTag?.hasDetails ?? false),
           let asset = player.currentItem?.asset as? AVURLAsset {
            Task { await probeQuality(item: item, asset: asset) }
        }
        Task { await loadExtras(for: item) }

        // Отпускаем старый плеер уже после перехода: его остановка и очистка
        // не должны попадать в момент, когда зазвучал новый трек.
        let stale = outgoing
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 600_000_000)
            stale.pause()
            stale.replaceCurrentItem(with: nil)
        }
    }

    /// Экран блокировки и пункт управления получают следующий трек в начале перехода.
    private func pushUpcomingNowPlaying(_ item: MediaItem) {
        let meta = metaCache[item.path]
        let pair = identity(for: item, meta: meta)
        let title = pair.title.isEmpty ? item.title : pair.title
        let artist = pair.artist.isEmpty ? "SSD · Flint 4" : pair.artist
        let album = item.isNavidrome
            ? (item.qualityTag?.shortText ?? "")
            : ((meta?.album.isEmpty == false) ? (meta?.album ?? "") : item.subtitleText)
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyAlbumTitle: album,
            MPMediaItemPropertyArtist: artist,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: 0.0,
            MPNowPlayingInfoPropertyPlaybackRate: 1.0,
        ]
        if let image = ArtworkCache.shared.image(for: Self.artKey(item)) {
            info[MPMediaItemPropertyArtwork] = Self.artworkInfo(image, item: item)
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func resetCrossfade() {
        fadeTimer?.invalidate()
        fadePlayer?.pause()
        fadePlayer = nil
        fadeNextIndex = nil
        player.volume = 1
        isCrossfading = false
        crossfadeStartedFor = nil
        // Переход отменили — на экране блокировки снова играющий трек.
        if current != nil { updateNowPlaying() }
    }

    /// «Музыка нон-стоп»: подбираем ещё треки из других папок библиотеки SSD.
    private func extendQueueNonStop() async {
        guard nonStop, !extendingQueue else { return }
        extendingQueue = true
        defer { extendingQueue = false }
        guard let root = await folderEntries("Music") else { return }
        let folders = root.filter { $0.dir && !$0.name.hasPrefix(".") }.shuffled().prefix(4)
        var fresh: [MediaItem] = []
        let existing = Set(queue.map { $0.path })
        for folder in folders {
            guard let listing = await folderEntries(folder.path) else { continue }
            let tracks = listing.filter { !$0.dir && MediaKind.isAudio($0.ext) }
                .map { $0.media }
                .filter { !existing.contains($0.path) }
                .shuffled()
                .prefix(6)
            fresh.append(contentsOf: tracks)
        }
        if !fresh.isEmpty {
            queue.append(contentsOf: fresh)
        }
    }

    /// Мягкий сигнал при переключении трека — только когда надеты наушники.
    private func playTrackChangeSound() {
        guard soundFeedback, headphonesConnected else { return }
        AudioServicesPlaySystemSound(1103)
    }

    private var headphonesConnected: Bool {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        let wired: Set<AVAudioSession.Port> = [.headphones, .usbAudio, .bluetoothA2DP,
                                               .bluetoothHFP, .bluetoothLE, .carAudio]
        return outputs.contains { wired.contains($0.portType) }
    }

    // MARK: Служебное

    private func wire() {
        guard !wired else { return }
        wired = true
        attachTimeObserver(to: player)
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main
        ) { [weak self] note in
            Task { @MainActor in
                guard let self, let item = self.current else { return }
                if self.isCrossfading { return }
                if self.player.currentItem !== (note.object as? AVPlayerItem) { return }
                if item.isVideo { self.clearPosition(for: item.path) }
                if item.isAudio, self.duration > 600 { self.clearPosition(for: item.path) }
                if self.sleepAtEnd {
                    self.sleepAtEnd = false
                    self.player.pause()
                    self.isPlaying = false
                    self.sleepRemaining = nil
                    self.updateNowPlaying()
                    return
                }
                if self.repeatMode == .one {
                    self.seek(to: 0)
                    self.player.play()
                    self.isPlaying = true
                    return
                }
                if self.repeatMode == .off && self.index + 1 >= self.queue.count {
                    self.isPlaying = false
                }
                self.next()
            }
        }
        failObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime, object: nil, queue: .main
        ) { [weak self] note in
            Task { @MainActor in
                guard let self else { return }
                let error = (note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)
                self.errorText = error?.localizedDescription ?? "Файл не проигрался"
                self.isPlaying = false
            }
        }
        interruptionsObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            Task { @MainActor in
                guard let self,
                      let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
                switch type {
                case .began:
                    self.wasPlayingBeforeInterruption = self.isPlaying
                    self.player.pause()
                    self.isPlaying = false
                case .ended:
                    if self.wasPlayingBeforeInterruption {
                        self.resume()
                    }
                @unknown default:
                    break
                }
            }
        }
        configureRemoteCommands()
    }

    /// Наблюдатель позиции. Перевешивается на новый AVPlayer при кроссфейде:
    private func attachTimeObserver(to target: AVPlayer) {
        timeObserver = target.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            Task { @MainActor in
                guard let self else { return }
                let seconds = time.seconds
                if seconds.isFinite { self.position = seconds }
                let total = self.player.currentItem?.duration.seconds ?? 0
                if total.isFinite && total > 0 {
                    self.duration = total
                    // Длинная запись (> 10 минут) после загрузки получает ±15 секунд
                    // на экране блокировки, пока не трогая звёздочку избранного.
                    if self.current?.isAudio == true {
                        let commands = MPRemoteCommandCenter.shared()
                        let enabled = total > 600
                        if commands.skipForwardCommand.isEnabled != enabled {
                            commands.skipForwardCommand.isEnabled = enabled
                            commands.skipBackwardCommand.isEnabled = enabled
                        }
                    }
                }
                // Спиннер — только пока не пошёл первый кадр. Дальше всегда чёткая кнопка.
                let status = self.player.timeControlStatus
                if status == .playing || (seconds.isFinite && seconds > 0.4) {
                    self.hasStartedPlayback = true
                }
                if self.player.currentItem?.status == .failed {
                    self.isBuffering = false
                } else {
                    self.isBuffering = (status == .waitingToPlayAtSpecifiedRate)
                        && !self.hasStartedPlayback
                }
                if let target = self.pendingSeek, self.player.currentItem?.status == .readyToPlay {
                    self.pendingSeek = nil
                    self.player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                                     toleranceBefore: .zero, toleranceAfter: .zero)
                }
                if let item = self.current, let id = item.navidromeID,
                   self.scrobbledPath != item.path, self.duration > 0,
                   seconds >= min(self.duration / 2, 240) {
                    self.scrobbledPath = item.path
                    Task { await NavidromeClient.shared.scrobble(songID: id, submission: true) }
                }
                self.tickSleep()
                self.tickLyrics()
                self.maybeAdvanceSeam()
                // длинные аудиофайлы (> 10 минут) помнят место прослушивания
                if let item = self.current, item.isAudio, self.duration > 600,
                   seconds.isFinite, Int(seconds) % 5 == 0, Int(seconds) > 30 {
                    self.savePosition(seconds, for: item.path)
                }
                if let item = self.current, item.isVideo {
                    self.savePosition(seconds, for: item.path)
                }
            }
        }
    }

    /// Снять наблюдатель с текущего плеера (перед подменой плеера на затухающий).
    private func detachTimeObserver() {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
    }

    /// Эквалайзер меняет звук на живом треке: перезапускаем элемент с новым миксом
    /// и возвращаемся на то же место.
    private func wireEqualizer() {
        guard !equalizerWired else { return }
        equalizerWired = true
        AudioEqualizer.shared.onChange = { [weak self] in
            Task { @MainActor in self?.restartForEqualizer() }
        }
    }

    private func restartForEqualizer() {
        guard let item = current, item.isAudio, !isEmbeddedVideo else { return }
        let resumeAt = position
        let wasPlaying = isPlaying
        startCurrent()
        if resumeAt > 1 { pendingSeek = resumeAt }
        if !wasPlaying {
            player.pause()
            isPlaying = false
        }
    }

    /// Забрать аудиоканал под музыку. После видео в KSPlayer сессия оставалась
    /// в режиме .moviePlayback и удерживала канал — поэтому сначала отпускаем её.
    private func activateAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        do {
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
        } catch {
            ErrorLogStore.shared.add(where_: "audio_session", message: error.localizedDescription)
        }
    }

    /// Ошибка элемента AVPlayer (.failed) — сразу в журнал и на экран,
    /// без вечной крутилки ожидания.
    private func observeStatus(of playerItem: AVPlayerItem, item: MediaItem) {
        statusObservation?.invalidate()
        statusObservation = playerItem.observe(\.status, options: [.new]) { [weak self] observed, _ in
            guard observed.status == .failed else { return }
            let message = observed.error?.localizedDescription ?? "Файл не проигрался"
            Task { @MainActor [weak self] in
                guard let self else { return }
                ErrorLogStore.shared.add(where_: "audio_player", message: message)
                if self.current?.path == item.path {
                    self.errorText = message
                }
                self.isBuffering = false
                self.isPlaying = false
            }
        }
    }

    private func updateNowPlaying() {
        guard let item = current else {
            MPRemoteCommandCenter.shared().likeCommand.isActive = false
            return
        }
        let meta = metaCache[item.path]
        // «Artist - Title» из тегов или из имени файла: на локскрине название
        // не дублирует артиста и не обрезается.
        let pair = identity(for: item, meta: meta)
        let title = pair.title.isEmpty ? item.title : pair.title
        let artist = pair.artist.isEmpty ? "SSD · Flint 4" : pair.artist
        let album = item.isNavidrome
            ? (item.qualityTag?.shortText ?? "")
            : ((meta?.album.isEmpty == false) ? (meta?.album ?? "") : item.folder)
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyAlbumTitle: album,
            MPMediaItemPropertyArtist: artist,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        if let artwork {
            info[MPMediaItemPropertyArtwork] = Self.artworkInfo(artwork, item: item)
        } else if let fallback = Self.artwork(for: item) {
            info[MPMediaItemPropertyArtwork] = fallback
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info

        // Экран блокировки: звёздочка всегда повторяет избранное, а ±15 секунд
        // остаются только у видео и записей длиннее 10 минут.
        let center = MPRemoteCommandCenter.shared()
        center.likeCommand.isActive = MediaLibrary.shared.isFavorite(item)
        let longMedia = item.isVideo || duration > 600
        center.skipForwardCommand.isEnabled = longMedia
        center.skipBackwardCommand.isEnabled = longMedia
    }

    private static func artworkInfo(_ image: UIImage, item: MediaItem) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.nextTrackCommand.isEnabled = true
        center.previousTrackCommand.isEnabled = true
        center.changePlaybackPositionCommand.isEnabled = true
        center.skipForwardCommand.preferredIntervals = [15]
        center.skipBackwardCommand.preferredIntervals = [15]
        // ±15 секунд имеют смысл на видео и длинных записях (> 10 минут) — включает их
        // updateNowPlaying(). У обычной песни на экране блокировки на их месте
        // стоит звёздочка «В избранное».
        center.skipForwardCommand.isEnabled = false
        center.skipBackwardCommand.isEnabled = false

        // Лайк прямо с экрана блокировки / из центра управления.
        center.likeCommand.isEnabled = true
        center.likeCommand.localizedTitle = "В избранное"
        center.likeCommand.localizedShortTitle = "Избранное"

        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.toggle() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            let target = event.positionTime
            Task { @MainActor in self?.seek(to: target) }
            return .success
        }
        center.skipForwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skipForward(15) }
            return .success
        }
        center.skipBackwardCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.skipBackward(15) }
            return .success
        }
        center.likeCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self, let item = self.current else { return }
                MediaLibrary.shared.toggleFavorite(item)
                let favorite = MediaLibrary.shared.isFavorite(item)
                MPRemoteCommandCenter.shared().likeCommand.isActive = favorite
                self.updateNowPlaying()
            }
            return .success
        }
        // Звёздочка на локскрине повторяет избранное, даже если лайкнули в приложении.
        favoritesSink = MediaLibrary.shared.$favorites
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                _ = Task { @MainActor in
                    guard let self, let item = self.current else { return }
                    MPRemoteCommandCenter.shared().likeCommand.isActive =
                        MediaLibrary.shared.isFavorite(item)
                }
            }
    }

    private static func artwork(for item: MediaItem) -> MPMediaItemArtwork? {
        let size = CGSize(width: 512, height: 512)
        let renderer = UIGraphicsImageRenderer(size: size)
        let color = item.isVideo ? UIColor.systemIndigo : UIColor.systemTeal
        let image = renderer.image { ctx in
            let colors = [color.withAlphaComponent(0.95).cgColor,
                          color.withAlphaComponent(0.35).cgColor]
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                         colors: colors as CFArray, locations: [0, 1]) {
                ctx.cgContext.drawLinearGradient(gradient, start: .zero,
                                                 end: CGPoint(x: size.width, y: size.height),
                                                 options: [])
            }
            let letter = String(item.title.prefix(1)).uppercased() as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 200, weight: .bold),
                .foregroundColor: UIColor.white.withAlphaComponent(0.9),
            ]
            let textSize = letter.size(withAttributes: attrs)
            letter.draw(at: CGPoint(x: (size.width - textSize.width) / 2,
                                    y: (size.height - textSize.height) / 2), withAttributes: attrs)
        }
        return MPMediaItemArtwork(boundsSize: size) { _ in image }
    }

    // MARK: Качество звука

    private func probeQuality(item: MediaItem, asset: AVURLAsset) async {
        var result = AudioQuality(codec: item.ext.uppercased())
        switch item.ext.lowercased() {
        case "m4a": result.codec = "M4A"
        case "alac": result.codec = "ALAC"
        case "mp3": result.codec = "MP3"
        case "aac": result.codec = "AAC"
        case "wav": result.codec = "WAV"
        case "flac": result.codec = "FLAC"
        default: break
        }

        if let track = try? await asset.loadTracks(withMediaType: .audio).first {
            if let formats = try? await track.load(.formatDescriptions), let desc = formats.first {
                let subtype = CMFormatDescriptionGetMediaSubType(desc)
                if let name = Self.codecName(subtype) { result.codec = name }
                if let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee {
                    let rate = Int(asbd.mSampleRate.rounded())
                    if rate > 0 { result.sampleRate = rate }
                    let channels = Int(asbd.mChannelsPerFrame)
                    if channels > 0 { result.channels = channels }
                    if asbd.mBitsPerChannel > 0 { result.bits = Int(asbd.mBitsPerChannel) }
                }
            }
            if let dataRate = try? await track.load(.estimatedDataRate), dataRate > 1000 {
                result.bitrate = Int(dataRate)
            }
        }

        // FLAC/WAV: читаем заголовок диапазоном — самая точная битность.
        if let url = streamURL(item) {
            switch item.ext.lowercased() {
            case "flac":
                if let info = await MediaProbe.flac(url: url, headers: streamHeaders) {
                    result.sampleRate = info.sampleRate
                    result.bits = info.bits
                    result.channels = info.channels
                }
            case "wav":
                if let info = await MediaProbe.wav(url: url, headers: streamHeaders) {
                    result.sampleRate = info.sampleRate
                    result.bits = info.bits
                    result.channels = info.channels
                }
            default:
                break
            }
        }

        if result.bitrate == nil, item.size > 0 {
            var total = duration
            if total <= 0, let loaded = try? await asset.load(.duration).seconds, loaded.isFinite {
                total = loaded
                if current == item && duration <= 0 { duration = loaded }
            }
            if total > 0 {
                result.bitrate = Int(Double(item.size) * 8.0 / total)
            }
        }

        if current == item {
            quality = result
            updateNowPlaying()
        }
    }

    private static func codecName(_ subtype: FourCharCode) -> String? {
        switch subtype {
        case kAudioFormatFLAC: return "FLAC"
        case kAudioFormatAppleLossless: return "ALAC"
        case kAudioFormatMPEGLayer3: return "MP3"
        case kAudioFormatMPEG4AAC: return "AAC"
        case kAudioFormatLinearPCM: return "PCM"
        case kAudioFormatOpus: return "Opus"
        default: return nil
        }
    }
}

// MARK: - Зонды заголовков (битность и частота без скачивания файла)

enum MediaProbe {
    struct Info {
        var sampleRate: Int
        var bits: Int
        var channels: Int
    }

    private static func head(_ url: URL, headers: [String: String], bytes: Int) async -> Data? {
        var request = URLRequest(url: url)
        request.setValue("bytes=0-\(bytes - 1)", forHTTPHeaderField: "Range")
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        request.timeoutInterval = 8
        guard let (data, response) = try? await URLSession.shared.data(for: request) else { return nil }
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) { return nil }
        return data
    }

    /// STREAMINFO первого блока FLAC: частота (20 бит), каналы (3), биты (5).
    static func flac(url: URL, headers: [String: String]) async -> Info? {
        guard let data = await head(url, headers: headers, bytes: 8192), data.count >= 26 else {
            return nil
        }
        let bytes = [UInt8](data)
        guard bytes[0] == 0x66, bytes[1] == 0x4C, bytes[2] == 0x61, bytes[3] == 0x43 else {
            return nil
        }
        guard (bytes[4] & 0x7F) == 0 else { return nil }
        var packed: UInt64 = 0
        for i in 18..<26 { packed = (packed << 8) | UInt64(bytes[i]) }
        let sampleRate = Int((packed >> 44) & 0xFFFFF)
        let channels = Int((packed >> 41) & 0x7) + 1
        let bits = Int((packed >> 36) & 0x1F) + 1
        guard sampleRate > 0, bits > 0 else { return nil }
        return Info(sampleRate: sampleRate, bits: bits, channels: channels)
    }

    /// Заголовок WAV: fmt-чанк с частотой, каналами и битностью.
    static func wav(url: URL, headers: [String: String]) async -> Info? {
        guard let data = await head(url, headers: headers, bytes: 4096) else { return nil }
        let bytes = [UInt8](data)
        guard bytes.count > 44 else { return nil }
        guard bytes[0] == 0x52, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x46 else {
            return nil
        }
        var i = 12
        while i + 24 <= bytes.count {
            let id = String(bytes: bytes[i..<(i + 4)], encoding: .ascii) ?? ""
            let size = Int(bytes[i + 4]) | (Int(bytes[i + 5]) << 8)
                | (Int(bytes[i + 6]) << 16) | (Int(bytes[i + 7]) << 24)
            if id == "fmt " {
                let channels = Int(bytes[i + 10]) | (Int(bytes[i + 11]) << 8)
                let rate = Int(bytes[i + 12]) | (Int(bytes[i + 13]) << 8)
                    | (Int(bytes[i + 14]) << 16) | (Int(bytes[i + 15]) << 24)
                let bits = Int(bytes[i + 22]) | (Int(bytes[i + 23]) << 8)
                if rate > 0, bits > 0, bits < 65 {
                    return Info(sampleRate: rate, bits: bits, channels: max(1, channels))
                }
                return nil
            }
            if size <= 0 { break }
            i += 8 + size + (size % 2)
        }
        return nil
    }
}

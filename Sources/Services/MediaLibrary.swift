import Foundation
import SwiftUI
import UIKit

// MARK: - Текст песни

/// Слово внутри строки текста.
/// `time` заполняется только для enhanced LRC (`<mm:ss.xx>` перед словом) — тогда
/// подсветка идёт по точным долям секунды, как в Apple Music.
struct LyricWord: Hashable {
    var text: String
    var time: Double?
    /// Сколько букв в слове — вес для равномерной подсветки обычного LRC.
    var weight: Double { Double(max(1, text.trimmingCharacters(in: .whitespaces).count)) }
}

struct LyricLine: Identifiable, Hashable {
    let time: Double
    let text: String
    /// Слова с таймкодами (enhanced LRC) или просто разбивка строки на слова.
    var words: [LyricWord] = []
    var id: String { "\(time)|\(text)" }
}

enum LyricsParser {
    /// Словесные метки enhanced LRC: <00:12.34> перед словом.
    private static let wordPattern = try? NSRegularExpression(
        pattern: "<(\\d{1,3}):(\\d{1,2})(?:[.:](\\d{1,3}))?>"
    )

    /// Обычный LRC: [mm:ss.xx]строка (несколько меток на одну строку — норма).
    /// Внутри строки дополнительно разбираются словесные метки <mm:ss.xx>.
    static func parse(_ raw: String) -> [LyricLine] {
        var lines: [LyricLine] = []
        let pattern = try? NSRegularExpression(pattern: "\\[(\\d{1,3}):(\\d{1,2})(?:[.:](\\d{1,3}))?\\]")
        for rawLine in raw.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let ns = trimmed as NSString
            let matches = pattern?.matches(in: trimmed, range: NSRange(location: 0, length: ns.length)) ?? []
            guard !matches.isEmpty else { continue }
            var text = trimmed
            for match in matches.reversed() {
                text = (text as NSString).replacingCharacters(in: match.range, with: "")
            }
            text = text.trimmingCharacters(in: .whitespaces)
            for match in matches {
                let minutes = Double(ns.substring(with: match.range(at: 1))) ?? 0
                let seconds = Double(ns.substring(with: match.range(at: 2))) ?? 0
                var fraction = 0.0
                if match.range(at: 3).location != NSNotFound {
                    let raw = ns.substring(with: match.range(at: 3))
                    fraction = (Double(raw) ?? 0) / pow(10, Double(raw.count))
                }
                let stamp = minutes * 60 + seconds + fraction
                let parsed = splitWords(in: text, base: stamp)
                lines.append(LyricLine(time: stamp, text: parsed.text, words: parsed.words))
            }
        }
        return lines.sorted { $0.time < $1.time }
    }

    /// Разбирает строку на слова: у enhanced LRC у каждого слова свой таймкод.
    static func splitWords(in text: String, base: Double) -> (text: String, words: [LyricWord]) {
        let plain = splitPlain(text)
        guard let regex = wordPattern else { return (plain, []) }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else {
            return (plain, plain.split(separator: " ").map { LyricWord(text: String($0), time: nil) })
        }
        var words: [LyricWord] = []
        for (index, match) in matches.enumerated() {
            let start = match.range.location + match.range.length
            let end = index + 1 < matches.count ? matches[index + 1].range.location : ns.length
            guard end > start else { continue }
            let chunk = ns.substring(with: NSRange(location: start, length: end - start))
            let time = seconds(of: match, in: ns) ?? base
            let cleaned = chunk.trimmingCharacters(in: .whitespaces)
            guard !cleaned.isEmpty else { continue }
            words.append(LyricWord(text: cleaned, time: time))
        }
        let joined = words.map(\.text).joined(separator: " ")
        return (joined.isEmpty ? plain : joined, words)
    }

    /// Текст без словесных меток — запасной вариант, если слов не нашлось.
    private static func splitPlain(_ text: String) -> String {
        guard let regex = wordPattern else { return text }
        let range = NSRange(location: 0, length: (text as NSString).length)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
            .trimmingCharacters(in: .whitespaces)
    }

    private static func seconds(of match: NSTextCheckingResult, in ns: NSString) -> Double? {
        guard match.range(at: 1).location != NSNotFound,
              match.range(at: 2).location != NSNotFound else { return nil }
        let minutes = Double(ns.substring(with: match.range(at: 1))) ?? 0
        let seconds = Double(ns.substring(with: match.range(at: 2))) ?? 0
        var fraction = 0.0
        if match.range(at: 3).location != NSNotFound {
            let rawFraction = ns.substring(with: match.range(at: 3))
            fraction = (Double(rawFraction) ?? 0) / pow(10, Double(rawFraction.count))
        }
        return minutes * 60 + seconds + fraction
    }
}

// MARK: - Обложки

/// Кэш обложек: папка → картинка, плюс «обложки нет», чтобы не дёргать роутер зря.
final class ArtworkCache {
    static let shared = ArtworkCache()
    private let images = NSCache<NSString, UIImage>()
    private var missing = Set<String>()
    private let lock = NSLock()

    func image(for folder: String) -> UIImage? {
        images.object(forKey: folder as NSString)
    }

    func isMissing(_ folder: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return missing.contains(folder)
    }

    func store(_ image: UIImage, for folder: String) {
        images.setObject(image, forKey: folder as NSString)
    }

    func markMissing(_ folder: String) {
        lock.lock()
        missing.insert(folder)
        lock.unlock()
    }

    func forget(_ folder: String) {
        images.removeObject(forKey: folder as NSString)
        lock.lock()
        missing.remove(folder)
        lock.unlock()
    }
}

enum MediaArtwork {
    static let candidates = ["cover", "folder", "front", "album", "artwork", "poster"]
    static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "webp", "heic"]

    /// Обложка из папки: cover.jpg / folder.jpg / front.jpg / cover.png и похожие.
    static func find(in entries: [FileEntry]) -> FileEntry? {
        let images = entries.filter { !$0.dir && imageExtensions.contains($0.ext.lowercased()) }
        guard !images.isEmpty else { return nil }
        for candidate in candidates {
            if let hit = images.first(where: {
                ($0.name as NSString).deletingPathExtension.lowercased() == candidate
            }) {
                return hit
            }
        }
        return images.first(where: {
            let lower = $0.name.lowercased()
            return candidates.contains { lower.contains($0) }
        })
    }
}

// MARK: - Избранное, недавние и офлайн

/// Хранилище пользовательских закладок и офлайн-кэша медиа.
@MainActor
final class MediaLibrary: ObservableObject {
    static let shared = MediaLibrary()

    @Published private(set) var favorites: [MediaItem] = []
    @Published private(set) var recent: [MediaItem] = []
    @Published private(set) var offlinePaths: Set<String> = []
    @Published private(set) var saving: Set<String> = []
    @Published private(set) var progress: [String: Double] = [:]
    @Published private(set) var offlineBytes: Int64 = 0
    @Published var lastError: String?

    private let defaults = UserDefaults.standard
    private let favKey = "media.favorites.v1"
    private let recentKey = "media.recent.v1"
    private let offlineKey = "media.offline.v1"
    private let queue = DispatchQueue(label: "media.offline", qos: .utility)

    private init() {
        favorites = Self.decode(defaults.data(forKey: favKey)) ?? []
        recent = Self.decode(defaults.data(forKey: recentKey)) ?? []
        offlinePaths = Set(defaults.stringArray(forKey: offlineKey) ?? [])
        pruneOffline()
    }

    // MARK: папка офлайна

    var offlineDirectory: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("OfflineMedia", isDirectory: true)
    }

    /// Путь файла в офлайн-кэше. Для треков Navidrome — `Subsonic/<id>.<ext>`:
    /// двоеточие из `nd:<id>` в имени файла на iOS лучше не использовать.
    static func offlineRelativePath(_ item: MediaItem) -> String {
        if item.isNavidrome {
            let id = item.path.hasPrefix("nd:") ? String(item.path.dropFirst(3)) : item.path
            let ext = item.ext.isEmpty ? "audio" : item.ext.lowercased()
            return "Subsonic/\(id).\(ext)"
        }
        return item.path
    }

    func localURL(for item: MediaItem) -> URL? {
        guard offlinePaths.contains(item.path) else { return nil }
        let url = offlineDirectory.appendingPathComponent(Self.offlineRelativePath(item))
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func isOffline(_ item: MediaItem) -> Bool {
        offlinePaths.contains(item.path) && localURL(for: item) != nil
    }

    // MARK: избранное

    func isFavorite(_ item: MediaItem) -> Bool {
        favorites.contains { $0.path == item.path }
    }

    func toggleFavorite(_ item: MediaItem) {
        var nowFavorite: Bool
        if let index = favorites.firstIndex(where: { $0.path == item.path }) {
            favorites.remove(at: index)
            nowFavorite = false
        } else {
            favorites.insert(item, at: 0)
            if favorites.count > 100 { favorites.removeLast(favorites.count - 100) }
            nowFavorite = true
        }
        Haptics.tap()
        saveFavorites()
        // Двусторонняя синхронизация звёздочек с Navidrome.
        if item.isNavidrome, item.navidromeID != nil {
            Task { await NavidromeClient.shared.setStar(songID: item.navidromeID ?? "", starred: nowFavorite) }
        }
    }

    /// Порядок избранного: перестановка и удаление.
    func moveFavorite(from: Int, to: Int) {
        guard from >= 0, from < favorites.count, to >= 0, to <= favorites.count else { return }
        let item = favorites.remove(at: from)
        favorites.insert(item, at: max(0, min(favorites.count, to > from ? to - 1 : to)))
        saveFavorites()
    }

    private func saveFavorites() {
        defaults.set(Self.encode(favorites), forKey: favKey)
    }

    // MARK: недавние

    func noteOpened(_ item: MediaItem) {
        recent.removeAll { $0.path == item.path }
        recent.insert(item, at: 0)
        if recent.count > 20 { recent.removeLast(recent.count - 20) }
        defaults.set(Self.encode(recent), forKey: recentKey)
    }

    func clearRecent() {
        recent = []
        defaults.set(Self.encode(recent), forKey: recentKey)
    }

    // MARK: офлайн

    func saveOffline(_ items: [MediaItem]) {
        let todo = items.filter { !offlinePaths.contains($0.path) && !saving.contains($0.path) }
        guard !todo.isEmpty else { return }
        for item in todo {
            saving.insert(item.path)
            progress[item.path] = 0
        }
        Task { @MainActor in
            for item in todo {
                do {
                    try await download(item)
                    offlinePaths.insert(item.path)
                    persistOffline()
                    Haptics.success()
                } catch {
                    lastError = "Не сохранилось: \(item.title) — \(error.localizedDescription)"
                }
                saving.remove(item.path)
                progress[item.path] = nil
            }
            refreshOfflineBytes()
        }
    }

    func removeOffline(_ item: MediaItem) {
        let url = offlineDirectory.appendingPathComponent(Self.offlineRelativePath(item))
        try? FileManager.default.removeItem(at: url)
        offlinePaths.remove(item.path)
        persistOffline()
        refreshOfflineBytes()
        ArtworkCache.shared.forget((item.path as NSString).deletingLastPathComponent)
    }

    func clearOffline() {
        let fm = FileManager.default
        if let children = try? fm.contentsOfDirectory(at: offlineDirectory,
                                                      includingPropertiesForKeys: nil) {
            for child in children {
                try? fm.removeItem(at: child)
            }
        }
        offlinePaths.removeAll()
        persistOffline()
        refreshOfflineBytes()
    }

    func offlineItems() -> [MediaItem] {
        let list = Self.decode(defaults.data(forKey: offlineItemsKey)) ?? []
        let alive = list.filter { offlinePaths.contains($0.path) }
        return alive
    }

    private var offlineItemsKey: String { "media.offline.items.v1" }

    private func persistOffline() {
        defaults.set(Array(offlinePaths), forKey: offlineKey)
        let known = (Self.decode(defaults.data(forKey: offlineItemsKey)) ?? [])
            .filter { offlinePaths.contains($0.path) }
        var map: [String: MediaItem] = [:]
        for item in known { map[item.path] = item }
        for path in offlinePaths where map[path] == nil {
            let name = (path as NSString).lastPathComponent
            if path.hasPrefix("nd:") {
                map[path] = MediaItem(path: path, name: name + ".flac", size: 0, ext: "flac",
                                      navidromeID: String(path.dropFirst(3)))
            } else {
                map[path] = MediaItem(path: path, name: name, size: 0,
                                      ext: (name as NSString).pathExtension.lowercased())
            }
        }
        defaults.set(Self.encode(map.values.sorted { $0.path < $1.path }), forKey: offlineItemsKey)
    }

    private func pruneOffline() {
        let fm = FileManager.default
        offlinePaths = offlinePaths.filter {
            fm.fileExists(atPath: offlineDirectory.appendingPathComponent($0).path)
        }
        persistOffline()
        refreshOfflineBytes()
    }

    func refreshOfflineBytes() {
        let root = offlineDirectory
        var total: Int64 = 0
        if let enumerator = FileManager.default.enumerator(at: root,
                                                           includingPropertiesForKeys: [.fileSizeKey]) {
            for case let url as URL in enumerator {
                if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                    total += Int64(size)
                }
            }
        }
        offlineBytes = total
    }

    func offlineText() -> String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f.string(fromByteCount: offlineBytes)
    }

    // MARK: скачивание

    private func download(_ item: MediaItem) async throws {
        guard let url = self.remoteURL(item) else { throw URLError(.badURL) }
        let target = offlineDirectory.appendingPathComponent(Self.offlineRelativePath(item))
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(),
                                               withIntermediateDirectories: true)
        let temp = target.appendingPathExtension("part")
        try? FileManager.default.removeItem(at: temp)
        let downloader = OfflineDownloader()
        try await downloader.fetch(url, headers: headers, to: temp) { [weak self] value in
            Task { @MainActor in self?.progress[item.path] = value }
        }
        if FileManager.default.fileExists(atPath: target.path) {
            try? FileManager.default.removeItem(at: target)
        }
        try FileManager.default.moveItem(at: temp, to: target)
    }

    var headers: [String: String] {
        var out: [String: String] = [:]
        let token = MediaPlayer.shared.mediaToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty { out["X-Media-Token"] = token }
        if let agh = AGHTokenStore.shared.queryToken { out["X-AGH-Token"] = agh }
        return out
    }

    func remoteURL(_ item: MediaItem) -> URL? {
        if item.isNavidrome, let id = item.navidromeID {
            return NavidromeClient.shared.downloadURL(songID: id)
        }
        let base = MediaPlayer.shared.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let enc = item.path.addingPercentEncoding(withAllowedCharacters: MediaPlayer.querySet) ?? ""
        var link = "\(base):8089/cgi-bin/files?action=download&path=\(enc)"
        let token = MediaPlayer.shared.mediaToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !token.isEmpty {
            let t = token.addingPercentEncoding(withAllowedCharacters: MediaPlayer.querySet) ?? ""
            link += "&t=\(t)"
        }
        return URL(string: AGHTokenStore.shared.appendingToken(to: link))
    }

    // MARK: codable

    private static func encode(_ items: [MediaItem]) -> Data? {
        try? JSONEncoder().encode(items)
    }

    private static func decode(_ data: Data?) -> [MediaItem]? {
        guard let data else { return nil }
        return try? JSONDecoder().decode([MediaItem].self, from: data)
    }
}

/// Скачивает файл с роутера в офлайн-кэш, отдавая прогресс 0…1.
final class OfflineDownloader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private var handle: FileHandle?
    private var destination: URL?
    private var expected: Int64 = 0
    private var receivedBytes: Int64 = 0
    private var progressHandler: ((Double) -> Void)?
    private var completion: ((Result<Void, Error>) -> Void)?
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 60 * 60 * 6
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    func fetch(_ url: URL, headers: [String: String], to destination: URL,
               progress: @escaping (Double) -> Void) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.destination = destination
            self.expected = 0
            self.receivedBytes = 0
            self.progressHandler = progress
            self.completion = { result in
                switch result {
                case .success: continuation.resume()
                case .failure(let error): continuation.resume(throwing: error)
                }
            }
            var request = URLRequest(url: url)
            for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
            session.dataTask(with: request).resume()
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        expected = response.expectedContentLength
        if let destination {
            FileManager.default.createFile(atPath: destination.path, contents: nil)
            handle = try? FileHandle(forWritingTo: destination)
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        try? handle?.write(contentsOf: data)
        receivedBytes += Int64(data.count)
        if expected > 0 {
            let value = min(1, Double(receivedBytes) / Double(expected))
            progressHandler?(value)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        try? handle?.close()
        handle = nil
        if let error {
            completion?(.failure(error))
        } else if let response = task.response as? HTTPURLResponse,
                  !(200...299).contains(response.statusCode) {
            completion?(.failure(URLError(.badServerResponse)))
        } else {
            completion?(.success(()))
        }
        completion = nil
        progressHandler = nil
    }
}

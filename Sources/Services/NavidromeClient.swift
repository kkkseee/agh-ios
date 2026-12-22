import CryptoKit
import Foundation
import Security
import UIKit

// MARK: - Модели Subsonic / OpenSubsonic

/// Альбом из медиатеки Navidrome.
struct NDAlbum: Identifiable, Hashable {
    let id: String
    let name: String
    let artist: String
    let coverArt: String?
    let songCount: Int
    let year: Int?
    let created: Date?
    var songs: [NDSong]? = nil

    var subtitle: String {
        var parts: [String] = []
        if !artist.isEmpty { parts.append(artist) }
        if let year { parts.append(String(year)) }
        if songCount > 0 { parts.append("\(songCount) трек.") }
        return parts.joined(separator: " · ")
    }
}

/// Трек из медиатеки Navidrome.
struct NDSong: Identifiable, Hashable {
    let id: String
    let title: String
    let artist: String
    let album: String
    let albumId: String
    let coverArt: String?
    let duration: Int
    let suffix: String
    let size: Int
    let track: Int
    let year: Int?
    var starred: Bool
    /// Когда трек появился в медиатеке Navidrome (RFC3339 из OpenSubsonic).
    var created: Date? = nil
    /// Битрейт из каталога Navidrome, кбит/с (`bitRate` в Subsonic JSON).
    var bitRate: Int = 0
    /// Битность FLAC/ALAC (`bitDepth`, 16/24).
    var bitDepth: Int = 0
    /// Частота дискретизации в Гц (`samplingRate`: 44100, 96000).
    var samplingRate: Int = 0
    /// Каналы (`channelCount`: 2).
    var channelCount: Int = 0

    var albumLine: String {
        if artist.isEmpty { return album }
        return album.isEmpty ? artist : "\(artist) — \(album)"
    }

    /// Качество из метаданных Navidrome: «FLAC · 24 бит · 96 кГц» / «MP3 · 320 кбит/с».
    var quality: AudioQuality {
        var value = AudioQuality(codec: suffix.uppercased())
        if bitDepth > 0 { value.bits = bitDepth }
        if samplingRate > 0 { value.sampleRate = samplingRate }
        if channelCount > 0 { value.channels = channelCount }
        // Subsonic отдаёт битрейт в кбит/с, в AudioQuality он хранится в бит/с.
        if bitRate > 0 { value.bitrate = bitRate * 1000 }
        return value
    }

    /// Готовая подпись качества для строки списка или мини-плеера.
    var qualityText: String { hasQualityDetails ? quality.compactText : "" }

    /// Есть ли в каталоге реальные данные о качестве (а не только суффикс).
    var hasQualityDetails: Bool { bitDepth > 0 || samplingRate > 0 || bitRate > 0 }
}

struct NDPlaylist: Identifiable, Hashable {
    let id: String
    let name: String
    let songCount: Int
    let coverArt: String?
}

struct NDArtist: Identifiable, Hashable {
    let id: String
    let name: String
    let albumCount: Int
    let coverArt: String?
}

struct NDGenre: Identifiable, Hashable {
    let name: String
    let songCount: Int
    let albumCount: Int
    var id: String { name }
}

// MARK: - Быстрый разбор JSON Subsonic

typealias J = [String: Any]

func jSub(_ value: Any?) -> J? { value as? J }
func jList(_ value: Any?) -> [J] {
    if let list = value as? [J] { return list }
    if let one = value as? J { return [one] }
    return []
}
func jStr(_ dict: J?, _ key: String) -> String {
    if let s = dict?[key] as? String { return s }
    if let n = dict?[key] as? NSNumber { return n.stringValue }
    return ""
}
func jInt(_ dict: J?, _ key: String) -> Int {
    if let n = dict?[key] as? NSNumber { return n.intValue }
    if let s = dict?[key] as? String { return Int(s) ?? 0 }
    return 0
}
func jBool(_ dict: J?, _ key: String) -> Bool {
    if let b = dict?[key] as? Bool { return b }
    if let n = dict?[key] as? NSNumber { return n.boolValue }
    if let s = dict?[key] as? String { return s == "true" || s == "1" }
    return false
}
func jDate(_ dict: J?, _ key: String) -> Date? {
    guard let raw = dict?[key] as? String, !raw.isEmpty else { return nil }
    // Go пишет время в RFC3339Nano (до 9 знаков после запятой), а ISO8601DateFormatter
    // надёжно понимает максимум 3 — обрезаем дробную часть.
    var value = raw
    if let dot = value.firstIndex(of: ".") {
        let afterDot = value.index(after: dot)
        var end = afterDot
        while end < value.endIndex, value[end].isNumber { end = value.index(after: end) }
        let digits = value[afterDot..<end]
        if digits.count > 3 {
            value = String(value[value.startIndex..<afterDot]) +
                    String(digits.prefix(3)) +
                    String(value[end...])
        }
    }
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = formatter.date(from: value) { return date }
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.date(from: value)
}

// MARK: - Клиент Navidrome

/// Клиент Subsonic/OpenSubsonic API Navidrome, который живёт на Flint 4 (:4533).
///
/// Адрес по умолчанию — `http://192.168.8.1:4533`. Логин и пароль Navidrome
/// хранятся в Keychain (в коде и в открытом виде нигде нет), запросы идут с
/// токен-авторизацией `t=md5(пароль+соль)&s=соль` — пароль не попадает в URL.
@MainActor
final class NavidromeClient: ObservableObject {
    static let shared = NavidromeClient()

    // Настройки, которые пользователь задаёт один раз на экране подключения.
    @Published var server: String {
        didSet { UserDefaults.standard.set(server, forKey: Keys.server) }
    }
    @Published var username: String {
        didSet { UserDefaults.standard.set(username, forKey: Keys.user) }
    }
    @Published private(set) var connected = false
    @Published private(set) var lastError: String?
    @Published private(set) var checking = false
    @Published private(set) var serverVersion: String = ""

    private var password: String = ""

    // Витрина «Главной» и справочники.
    @Published private(set) var newest: [NDAlbum] = []
    @Published private(set) var recent: [NDAlbum] = []
    @Published private(set) var frequent: [NDAlbum] = []
    @Published private(set) var random: [NDAlbum] = []
    @Published private(set) var artists: [NDArtist] = []
    @Published private(set) var albums: [NDAlbum] = []
    @Published private(set) var genres: [NDGenre] = []
    @Published private(set) var playlists: [NDPlaylist] = []
    @Published private(set) var starred: [NDSong] = []
    /// Все треки медиатеки для вкладки «Треки» (грузятся один раз за запуск).
    @Published private(set) var allSongs: [NDSong] = []
    @Published private(set) var loadingTracks = false
    @Published private(set) var tracksProgress = ""
    @Published private(set) var loadingHome = false
    @Published private(set) var loadingAlbums = false

    private var passwordLoaded = false
    private var albumCache: [String: NDAlbum] = [:]

    private enum Keys {
        static let server = "nd.server"
        static let user = "nd.user"
        static let password = "nd.password.v1"
    }

    private init() {
        server = UserDefaults.standard.string(forKey: Keys.server) ?? "http://192.168.8.1:4533"
        username = UserDefaults.standard.string(forKey: Keys.user) ?? ""
        if !username.isEmpty { password = Self.loadPassword() ?? "" }
        connected = !username.isEmpty && !password.isEmpty
    }

    var isConfigured: Bool { !username.isEmpty && !password.isEmpty }
    private var allSongsLoaded = false

    // MARK: Keychain

    private static func loadPassword() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.fibeo.aghmanager",
            kSecAttrAccount as String: Keys.password,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func savePassword(_ value: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.fibeo.aghmanager",
            kSecAttrAccount as String: Keys.password
        ]
        SecItemDelete(query as CFDictionary)
        guard let data = value.data(using: .utf8) else { return }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }

    func saveCredentials(server: String, username: String, password: String) {
        self.server = Self.normalize(server)
        self.username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        self.password = password
        Self.savePassword(password)
        connected = !self.username.isEmpty && !password.isEmpty
        lastError = nil
    }

    func forget() {
        username = ""
        password = ""
        connected = false
        Self.savePassword("")
        newest = []; recent = []; frequent = []; random = []
        artists = []; albums = []; genres = []; playlists = []; starred = []
        allSongs = []; allSongsLoaded = false
        UserDefaults.standard.removeObject(forKey: Keys.user)
    }

    private static func normalize(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return "http://192.168.8.1:4533" }
        if !value.lowercased().hasPrefix("http") { value = "http://" + value }
        while value.hasSuffix("/") { value.removeLast() }
        // Адрес роутера без порта — дописываем стандартный порт Navidrome.
        if !value.contains(":4533"), !value.contains(".view"),
           let url = URL(string: value), url.port == nil {
            value += ":4533"
        }
        return value
    }

    // MARK: Запросы

    private func md5(_ text: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Полный URL запроса с токен-авторизацией.
    func url(_ method: String, _ params: [String: String] = [:], rawPassword: String? = nil) -> URL? {
        let secret = rawPassword ?? password
        guard !secret.isEmpty, !username.isEmpty else { return nil }
        let salt = String(UUID().uuidString.prefix(9)).replacingOccurrences(of: "-", with: "x")
        let token = md5(secret + salt)
        var components = URLComponents(string: RouteManager.shared.rewrite(Self.normalize(server)) + "/rest/" + method + ".view")
        var items: [URLQueryItem] = [
            URLQueryItem(name: "u", value: username),
            URLQueryItem(name: "t", value: token),
            URLQueryItem(name: "s", value: salt),
            URLQueryItem(name: "v", value: "1.16.1"),
            URLQueryItem(name: "c", value: "AghManager"),
            URLQueryItem(name: "f", value: "json")
        ]
        for (key, value) in params.sorted(by: { $0.key < $1.key }) {
            items.append(URLQueryItem(name: key, value: value))
        }
        components?.queryItems = items
        return components?.url
    }

    private func call(_ method: String, _ params: [String: String] = [:], timeout: TimeInterval = 12) async throws -> J {
        guard let requestURL = url(method, params) else { throw NError.notConfigured }
        var request = URLRequest(url: requestURL)
        request.timeoutInterval = timeout
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw NError.http(http.statusCode)
        }
        // v6.17: разбор JSON — вне главного актора (списки песен бывают большие).
        let root = try await Self.parseJSON(data)
        guard let body = root["subsonic-response"] as? J else {
            throw NError.badAnswer
        }
        let status = jStr(body, "status")
        if status == "failed" {
            let error = jSub(body["error"])
            let code = jInt(error, "code")
            let message = jStr(error, "message")
            if code == 40 || code == 41 || code == 42 || code == 43 || code == 44 {
                throw NError.auth(message.isEmpty ? "Неверный логин или пароль Navidrome" : message)
            }
            throw NError.server(message.isEmpty ? "Navidrome вернул ошибку" : message)
        }
        serverVersion = jStr(body, "serverVersion")
        return body
    }

    /// v6.17: разбор JSON ответа Navidrome — неisolated async уходит с главного
    /// актора на общий пул.
    nonisolated private static func parseJSON(_ data: Data) async throws -> J {
        guard let root = try JSONSerialization.jsonObject(with: data) as? J else {
            throw NError.badAnswer
        }
        return root
    }

    enum NError: LocalizedError {
        case notConfigured
        case http(Int)
        case badAnswer
        case auth(String)
        case server(String)

        var errorDescription: String? {
            switch self {
            case .notConfigured: return "Не заполнены адрес, логин или пароль Navidrome"
            case .http(let code): return "Navidrome ответил HTTP \(code)"
            case .badAnswer: return "Не удалось разобрать ответ Navidrome"
            case .auth(let message): return message
            case .server(let message): return message
            }
        }
    }

    // MARK: Проверка подключения

    func check(server: String? = nil, username: String? = nil, password: String? = nil) async -> String? {
        let oldServer = self.server
        let oldUser = self.username
        let oldPassword = self.password
        if let server { self.server = Self.normalize(server) }
        if let username { self.username = username.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let password { self.password = password }
        checking = true
        defer {
            checking = false
            // Проверка с параметрами — не меняем сохранённые настройки, если не попросили.
            if server != nil || username != nil || password != nil {
                self.server = oldServer
                self.username = oldUser
                self.password = oldPassword
            }
        }
        do {
            _ = try await call("ping")
            return nil
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Вход с экрана подключения: сохраняем только когда сервер ответил.
    func connect(server: String, username: String, password: String) async -> String? {
        let old = (self.server, self.username, self.password, connected)
        self.server = Self.normalize(server)
        self.username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        self.password = password
        do {
            _ = try await call("ping")
            Self.savePassword(password)
            UserDefaults.standard.set(self.server, forKey: Keys.server)
            UserDefaults.standard.set(self.username, forKey: Keys.user)
            connected = true
            lastError = nil
            return nil
        } catch {
            self.server = old.0
            self.username = old.1
            self.password = old.2
            connected = old.3
            let text = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            lastError = text
            return text
        }
    }

    // MARK: Обложки и потоки

    func coverURL(id: String?, size: Int = 300) -> URL? {
        guard let id, !id.isEmpty else { return nil }
        return url("getCoverArt", ["id": id, "size": String(size)])
    }

    func streamURL(songID: String) -> URL? {
        url("stream", ["id": songID])
    }

    /// Прямая ссылка на скачивание оригинала (для офлайн-кэша).
    func downloadURL(songID: String) -> URL? {
        url("download", ["id": songID])
    }

    // MARK: Витрина

    func loadHome() async {
        guard isConfigured, !loadingHome else { return }
        loadingHome = true
        defer { loadingHome = false }
        async let fresh = albumList("newest", 24)
        async let recentList = albumList("recent", 24)
        async let often = albumList("frequent", 24)
        async let shuffle = albumList("random", 24)
        let values = await (fresh, recentList, often, shuffle)
        if let list = values.0 { newest = list }
        if let list = values.1 { recent = list }
        if let list = values.2 { frequent = list }
        if let list = values.3 { random = list }
        if let error = lastCallError { lastError = error } else { lastError = nil }
    }

    private var lastCallError: String?

    func albumList(_ type: String, _ size: Int, offset: Int = 0) async -> [NDAlbum]? {
        do {
            let body = try await call("getAlbumList2", [
                "type": type,
                "size": String(size),
                "offset": String(offset)
            ])
            let list = jSub(body["albumList2"])
            let albums = jList(list?["album"]).map(Self.album)
            for album in albums { albumCache[album.id] = album }
            lastCallError = nil
            return albums
        } catch {
            lastCallError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            if let typed = error as? NError, case .auth = typed { connected = false }
            return nil
        }
    }

    func loadAlbums() async {
        guard isConfigured else { return }
        loadingAlbums = true
        defer { loadingAlbums = false }
        var collected: [NDAlbum] = []
        var offset = 0
        while offset < 2000 {
            guard let chunk = await albumList("alphabeticalByName", 100, offset: offset) else { break }
            collected.append(contentsOf: chunk)
            if chunk.count < 100 { break }
            offset += chunk.count
        }
        albums = collected
    }

    func loadArtists() async {
        guard isConfigured else { return }
        do {
            let body = try await call("getArtists")
            let index = jSub(body["artists"])
            var list: [NDArtist] = []
            for group in jList(index?["index"]) {
                for artist in jList(group["artist"]) {
                    list.append(NDArtist(id: jStr(artist, "id"),
                                         name: jStr(artist, "name"),
                                         albumCount: jInt(artist, "albumCount"),
                                         coverArt: jStr(artist, "coverArt")))
                }
            }
            artists = list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    func loadGenres() async {
        guard isConfigured else { return }
        do {
            let body = try await call("getGenres")
            let list = jSub(body["genres"])
            genres = jList(list?["genre"]).map {
                NDGenre(name: jStr($0, "value").isEmpty ? jStr($0, "name") : jStr($0, "value"),
                        songCount: jInt($0, "songCount"),
                        albumCount: jInt($0, "albumCount"))
            }
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    func loadPlaylists() async {
        guard isConfigured else { return }
        do {
            let body = try await call("getPlaylists")
            let list = jSub(body["playlists"])
            playlists = jList(list?["playlist"]).map {
                NDPlaylist(id: jStr($0, "id"),
                           name: jStr($0, "name"),
                           songCount: jInt($0, "songCount"),
                           coverArt: jStr($0, "coverArt"))
            }
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    func loadStarred() async {
        guard isConfigured else { return }
        do {
            let body = try await call("getStarred2")
            let list = jSub(body["starred2"])
            starred = jList(list?["song"]).map(Self.song)
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    // MARK: Все треки («Треки»)

    /// Загружает всю медиатеку одним списком.
    ///
    /// В Navidrome 0.64 `search3` с пустым `query` возвращает ВСЕ треки в естественном
    /// порядке (см. `doSearch`: `q == "" → return all in natural order`), а у каждого
    /// `child` есть поле `created` — по нему и работает сортировка «Добавлены недавно».
    /// Если пустой поиск почему-то ничего не отдал, падаем на `getRandomSongs`.
    func loadAllSongs(force: Bool = false) async {
        guard isConfigured, !loadingTracks else { return }
        if allSongsLoaded && !force { return }
        loadingTracks = true
        tracksProgress = "Загружаю треки…"
        defer {
            loadingTracks = false
            tracksProgress = ""
        }

        var collected: [NDSong] = []
        var seen = Set<String>()
        var offset = 0
        let page = 500

        while offset < 20000 {
            do {
                let body = try await call("search3", [
                    "query": "",
                    "songCount": String(page),
                    "songOffset": String(offset),
                    "albumCount": "0",
                    "artistCount": "0"
                ], timeout: 30)
                let result = jSub(body["searchResult3"])
                let chunk = jList(result?["song"]).map(Self.song)
                for song in chunk where !song.id.isEmpty && !seen.contains(song.id) {
                    seen.insert(song.id)
                    collected.append(song)
                }
                tracksProgress = "Загружено \(collected.count)…"
                if chunk.count < page { break }
                offset += page
            } catch {
                lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                break
            }
        }

        if collected.isEmpty {
            // Запасной путь: случайная выборка тоже несёт `created` у каждого трека.
            if let body = try? await call("getRandomSongs", ["size": "500"], timeout: 30) {
                let list = jSub(body["randomSongs"])
                collected = jList(list?["song"]).map(Self.song)
            }
        }

        if !collected.isEmpty {
            allSongs = collected
            allSongsLoaded = true
            lastError = nil
        }
    }

    func album(id: String) async -> NDAlbum? {
        do {
            let body = try await call("getAlbum", ["id": id])
            guard let albumDict = jSub(body["album"]) else { return nil }
            var album = Self.album(albumDict)
            album.songs = jList(albumDict["song"]).map(Self.song)
            albumCache[id] = album
            return album
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return nil
        }
    }

    func songs(genre: String) async -> [NDSong] {
        do {
            let body = try await call("getSongsByGenre", ["genre": genre, "count": "200"])
            let list = jSub(body["songsByGenre"])
            return jList(list?["song"]).map(Self.song)
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return []
        }
    }

    func artistAlbums(artistID: String) async -> [NDAlbum] {
        do {
            let body = try await call("getArtist", ["id": artistID])
            let artist = jSub(body["artist"])
            return jList(artist?["album"]).map(Self.album)
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return []
        }
    }

    func playlistSongs(id: String) async -> [NDSong] {
        do {
            let body = try await call("getPlaylist", ["id": id])
            let playlist = jSub(body["playlist"])
            return jList(playlist?["entry"]).map(Self.song)
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return []
        }
    }

    func similarSongs(songID: String, count: Int = 40) async -> [NDSong] {
        do {
            let body = try await call("getSimilarSongs2", ["id": songID, "count": String(count)])
            let list = jSub(body["similarSongs2"])
            return jList(list?["song"]).map(Self.song)
        } catch {
            return []
        }
    }

    func search(_ text: String) async -> (songs: [NDSong], albums: [NDAlbum], artists: [NDArtist]) {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return ([], [], []) }
        do {
            let body = try await call("search3", [
                "query": query,
                "songCount": "40",
                "albumCount": "20",
                "artistCount": "20"
            ])
            let result = jSub(body["searchResult3"])
            let songs = jList(result?["song"]).map(Self.song)
            let albums = jList(result?["album"]).map(Self.album)
            let artistsFound = jList(result?["artist"]).map {
                NDArtist(id: jStr($0, "id"), name: jStr($0, "name"),
                         albumCount: jInt($0, "albumCount"), coverArt: jStr($0, "coverArt"))
            }
            return (songs, albums, artistsFound)
        } catch {
            return ([], [], [])
        }
    }

    // MARK: Лайки и скробблинг

    func setStar(songID: String, starred: Bool) async {
        do {
            _ = try await call(starred ? "star" : "unstar", ["id": songID])
            if let index = self.starred.firstIndex(where: { $0.id == songID }) {
                var song = self.starred[index]
                song.starred = starred
                if starred { self.starred[index] = song } else { self.starred.remove(at: index) }
            }
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    func setStar(albumID: String, starred: Bool) async {
        _ = try? await call(starred ? "star" : "unstar", ["albumId": albumID])
    }

    /// Отправка прослушивания: `submission: false` — «начал слушать», `true` — «прослушал».
    func scrobble(songID: String, submission: Bool) async {
        _ = try? await call("scrobble", [
            "id": songID,
            "submission": submission ? "true" : "false",
            "time": String(Int(Date().timeIntervalSince1970 * 1000))
        ])
    }

    // MARK: Текст песни

    /// Синхронный текст из Navidrome (OpenSubsonic `getLyricsBySongId`).
    func lyrics(songID: String) async -> (lines: [LyricLine], plain: String?)? {
        guard let body = try? await call("getLyricsBySongId", ["id": songID]) else { return nil }
        let list = jSub(body["lyricsList"])
        guard let first = jList(list?["structuredLyrics"]).first else { return nil }
        let synced = jBool(first, "synced")
        let lines = jList(first["line"])
        if synced {
            let parsed = lines.compactMap { line -> LyricLine? in
                let text = jStr(line, "value")
                guard !text.isEmpty else { return nil }
                let ms = jInt(line, "start")
                return LyricLine(time: Double(ms) / 1000.0, text: text)
            }
            if !parsed.isEmpty { return (parsed.sorted { $0.time < $1.time }, nil) }
        }
        let plain = lines.map { jStr($0, "value") }.filter { !$0.isEmpty }.joined(separator: "\n")
        return plain.isEmpty ? nil : ([], plain)
    }

    // MARK: Разбор

    static func album(_ dict: J) -> NDAlbum {
        NDAlbum(id: jStr(dict, "id"),
                name: jStr(dict, "name").isEmpty ? jStr(dict, "title") : jStr(dict, "name"),
                artist: jStr(dict, "artist"),
                coverArt: jStr(dict, "coverArt").isEmpty ? nil : jStr(dict, "coverArt"),
                songCount: jInt(dict, "songCount"),
                year: jInt(dict, "year") == 0 ? nil : jInt(dict, "year"),
                created: jDate(dict, "created"))
    }

    static func song(_ dict: J) -> NDSong {
        NDSong(id: jStr(dict, "id"),
               title: jStr(dict, "title").isEmpty ? jStr(dict, "name") : jStr(dict, "title"),
               artist: jStr(dict, "artist"),
               album: jStr(dict, "album"),
               albumId: jStr(dict, "albumId"),
               coverArt: jStr(dict, "coverArt").isEmpty ? nil : jStr(dict, "coverArt"),
               duration: jInt(dict, "duration"),
               suffix: jStr(dict, "suffix").isEmpty ? "mp3" : jStr(dict, "suffix"),
               size: jInt(dict, "size"),
               track: jInt(dict, "track"),
               year: jInt(dict, "year") == 0 ? nil : jInt(dict, "year"),
               starred: jBool(dict, "starred"),
               created: jDate(dict, "created"),
               bitRate: jInt(dict, "bitRate"),
               bitDepth: jInt(dict, "bitDepth"),
               samplingRate: jInt(dict, "samplingRate"),
               channelCount: jInt(dict, "channelCount"))
    }
}

// MARK: - Трек Navidrome как элемент плеера

extension NDSong {
    /// Элемент очереди: путь `nd:<id>` — по нему плеер понимает, что трек играется
    /// с Navidrome (обложка, текст, лайк и скробблинг идут через Subsonic API).
    var mediaItem: MediaItem {
        MediaItem(path: "nd:" + id,
                  name: title + "." + suffix,
                  size: size,
                  ext: suffix,
                  subtitle: artist,
                  navidromeID: id,
                  qualityTag: hasQualityDetails ? quality : nil,
                  duration: duration > 0 ? duration : nil)
    }
}

extension MediaItem {
    var isNavidrome: Bool { path.hasPrefix("nd:") }
}

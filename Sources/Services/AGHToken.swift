import Foundation

/// v6.5: ключ `X-AGH-Token` и токен медиасервера для приложения.
///
/// После аудита 17-12-2026 опасные CGI на `:8089` (`sshkey`, `router_status`,
/// `tailscale`, `safety`, `files`, `qbit`, `torrent`, `pc`, `links`, `sftpgo`)
/// принимают изменения только с заголовком `X-AGH-Token`. На роутере есть
/// режимы `compat` (свои устройства и так проходят) и `strict` (нужен ключ).
///
/// Ключ лежит в Keychain. Если его там нет, приложение просит его у роутера
/// один раз: `GET /cgi-bin/router_status?action=app_token` отвечает только
/// своим устройствам (loopback, Tailscale или iPhone Fibeo по IP и MAC),
/// поэтому в `strict` приложение продолжает работать само.
@MainActor
final class AGHTokenStore: ObservableObject {
    static let shared = AGHTokenStore()

    /// Ключ X-AGH-Token (64 hex).
    @Published private(set) var token: String = ""
    /// Токен медиасервера `:8095` (`/root/ghm/media_token`).
    @Published private(set) var mediaToken: String = ""
    /// Режим на роутере: `compat` или `strict`.
    @Published private(set) var mode: String = ""
    /// Когда последний раз получали ключ.
    @Published private(set) var updatedAt: Date?
    @Published private(set) var isFetching = false
    @Published var lastError: String?

    /// Адрес роутера без порта; выставляется вместе с `ToolsClient.baseURL`.
    var baseURL: String = "http://192.168.8.1"

    private let mediaDefaultsKey = "agh_media_token"

    private init() {
        token = KeychainStore.shared.loadAGHToken() ?? ""
        mediaToken = UserDefaults.standard.string(forKey: mediaDefaultsKey) ?? ""
    }

    var hasToken: Bool { !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var hasMediaToken: Bool { !mediaToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Заголовки для запросов к CGI роутера. Пусто, пока ключа нет:
    /// в режиме `compat` запросы и так проходят со своих устройств.
    var headers: [String: String] {
        let clean = token.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? [:] : ["X-AGH-Token": clean]
    }

    func apply(to request: inout URLRequest) {
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
    }

    // MARK: - v6.8: `?token=` в URL

    /// Ключ как query-параметр (`nil`, пока ключа нет).
    /// `uhttpd` на `:8089` обрезает заголовок `X-AGH-Token`, поэтому на роутере
    /// он теряется — а `_v424.token_ok()` читает `?token=` из строки запроса.
    /// Его же ждёт медиасервер `:8095` (в паре с `?t=<media_token>`).
    var queryToken: String? {
        let clean = token.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? nil : clean
    }

    /// Тот же URL с параметром `token=<ключ>`.
    func urlWithToken(_ url: URL) -> URL {
        guard let clean = queryToken,
              var comp = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        var items = comp.queryItems ?? []
        items.removeAll { $0.name == "token" }
        items.append(URLQueryItem(name: "token", value: clean))
        comp.queryItems = items
        return comp.url ?? url
    }

    /// Строковая ссылка с `token=<ключ>` (потоки и обложки медиасервера).
    func appendingToken(to link: String) -> String {
        guard queryToken != nil, let url = URL(string: link) else { return link }
        return urlWithToken(url).absoluteString
    }

    /// Ручная установка ключа: «Безопасность» в «Другое → Приложение».
    func setToken(_ value: String) {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        token = clean
        if clean.isEmpty {
            KeychainStore.shared.deleteAGHToken()
        } else {
            KeychainStore.shared.saveAGHToken(clean)
        }
        updatedAt = Date()
    }

    func setMediaToken(_ value: String) {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        mediaToken = clean
        UserDefaults.standard.set(clean, forKey: mediaDefaultsKey)
        MediaPlayer.shared.mediaToken = clean
    }

    /// Забрать ключ с роутера (только свои устройства). Возвращает `true`, если получилось.
    @discardableResult
    func fetch(force: Bool = false) async -> Bool {
        if isFetching { return false }
        if hasToken && !force { return true }
        isFetching = true
        defer { isFetching = false }
        guard let url = routerURL("/cgi-bin/router_status?action=app_token") else {
            lastError = "Адрес роутера не настроен"
            return false
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                lastError = "Роутер ответил \(http.statusCode)"
                return false
            }
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                lastError = "Ответ роутера не разобран"
                return false
            }
            guard (object["ok"] as? Bool) != false,
                  let fresh = (object["token"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !fresh.isEmpty else {
                lastError = (object["error"] as? String) ?? "Роутер не выдал ключ"
                return false
            }
            setToken(fresh)
            mode = (object["mode"] as? String) ?? mode
            if let media = object["media_token"] as? String, !media.isEmpty {
                setMediaToken(media)
            }
            updatedAt = Date()
            lastError = nil
            return true
        } catch {
            lastError = NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription
            return false
        }
    }

    /// Адрес CGI на активном маршруте (дом ↔ Tailscale).
    func routerURL(_ path: String) -> URL? {
        let clean = RouteManager.shared.rewrite(baseURL)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard !clean.isEmpty else { return nil }
        return URL(string: clean + ":8089" + path)
    }
}

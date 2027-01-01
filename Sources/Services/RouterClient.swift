import Foundation

enum RouterError: LocalizedError {
    case badURL
    case http(Int, String)

    var errorDescription: String? {
        switch self {
        case .badURL: return "Неверный адрес роутера"
        case .http(let code, let msg): return "HTTP \(code): \(msg)"
        }
    }
}

/// v6.17: один общий декодер JSON на файл — вместо `JSONDecoder()` в каждом вызове.
private let routerDecoder = JSONDecoder()

/// Всё, что делает вкладку «Роутер»: статус Flint 4, узлы xfizz.cc и рейтинг DoH.
@MainActor
final class RouterClient: ObservableObject {
    @Published var status: RouterStatus?
    @Published var subs: XraySubs?
    @Published var activeNode: String = ""
    @Published var speed: [String: Double] = [:]

    @Published var isLoadingStatus = false
    @Published var isLoadingNodes = false
    @Published var testingNode: String?
    @Published var restartingService: String?
    @Published var switchingNode: String?
    @Published var message: String?
    @Published var lastError: String?

    // v3.0 — OpenClash, Wi-Fi, внешний IP
    @Published var clash: OpenClashStatus?
    @Published var clashServers: [OpenClashServers.Server] = []
    @Published var clashTotal = 0
    @Published var clashAlive = 0
    @Published var clashSource = ""
    @Published var isLoadingClash = false
    @Published var isPinging = false
    @Published var wifi: WifiClientsResponse?
    @Published var isLoadingWifi = false
    @Published var extIP: ExternalIPInfo?
    @Published var isLoadingExtIP = false
    @Published var clashSpeedMbps: Double?
    @Published var isLoadingSpeed = false
    @Published var updatingSubscription: String?
    @Published var timerEnd: Date?
    @Published var timerNode: String?

    // v3.0 — медиа: Navidrome, TorrServer, qBittorrent
    @Published var media: MediaState?
    @Published var isLoadingMedia = false
    @Published var restartingMedia: String?
    @Published var torrents: QbitList?
    @Published var isLoadingTorrents = false
    @Published var workingTorrent: String?
    @Published var qbitAuthRequired = false
    @Published var qbitBanned = false
    @Published var qbitLoginError: String?

    // v3.0 — таймер узла Xray
    @Published var xrayTimerEnd: Date?
    @Published var xrayTimerNode: String?

    /// Активная нода «с учётом ручного выбора».
    var clashActive: String { clash?.fallback_now ?? "" }
    var clashPrimary: String { clash?.se1_now ?? "" }
    var clashAuto: String { clash?.auto_now ?? "" }
    var onReserve: Bool { clash?.on_reserve ?? false }

    var baseURL: String = "http://192.168.8.1"

    private let session: URLSession

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 40
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        self.session = URLSession(configuration: cfg)
    }

    private func makeURL(_ path: String) -> URL? {
        let clean = RouteManager.shared.rewrite(baseURL)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard !clean.isEmpty else { return nil }
        return URL(string: clean + ":8089" + path)
    }

    private func send(_ path: String, method: String = "GET", body: [String: Any]? = nil,
                      timeout: TimeInterval = 15) async throws -> Data {
        guard let u0 = makeURL(path) else { throw RouterError.badURL }
        // v6.8: `?token=` — uhttpd на :8089 обрезает заголовок X-AGH-Token.
        let url = AGHTokenStore.shared.urlWithToken(u0)
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = timeout
        // v6.5: X-AGH-Token на все CGI-запросы (аудит 17-12-2026).
        for (key, value) in AGHTokenStore.shared.headers {
            req.setValue(value, forHTTPHeaderField: key)
        }
        if let body = body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw RouterError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        return data
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        var clean = data
        if clean.starts(with: [0xEF, 0xBB, 0xBF]) { clean = clean.dropFirst(3) }
        return try routerDecoder.decode(T.self, from: clean)
    }

    // MARK: Статус

    /// `silent` — фоновый цикл (каждые 20 с): без isLoadingStatus и без
    /// публикации того же статуса (v6.17).
    func loadStatus(silent: Bool = false) async {
        if !silent { isLoadingStatus = true }
        defer { if !silent { isLoadingStatus = false } }
        do {
            let data = try await send("/cgi-bin/router_status", timeout: 20)
            let decoded = try decode(RouterStatus.self, from: data)
            let changed = status != decoded
            if changed { status = decoded }
            // температура ПК/роутера ≥ 80 °C (с гистерезисом и паузой 30 минут)
            if changed {
                AppNotifications.shared.checkTemperatures(
                    router: decoded.router_temp_c,
                    pc: decoded.pc_temp_c,
                    pcOnline: decoded.pc_online ?? false)
            }
            if lastError != nil { lastError = nil }
        } catch {
            lastError = NetworkErrorFilter.message(for: error)
        }
    }

    func restart(service id: String) async {
        restartingService = id
        message = nil
        defer { restartingService = nil }
        do {
            let data = try await send("/cgi-bin/router_status", method: "POST",
                                      body: ["action": "restart_" + id], timeout: 45)
            let res = try decode(RouterActionResult.self, from: data)
            if res.ok == true {
                message = "\(id) перезапущен"
            } else {
                message = "Не удалось перезапустить \(id): \(res.error ?? "ошибка")"
            }
            await loadStatus()
        } catch {
            if let text = NetworkErrorFilter.message(for: error) {
                message = "Ошибка перезапуска: \(text)"
            }
        }
    }

    // MARK: Узлы xfizz.cc

    func loadNodes() async {
        isLoadingNodes = true
        defer { isLoadingNodes = false }
        do {
            let data = try await send("/xray_subs.json", timeout: 12)
            subs = try decode(XraySubs.self, from: data)
        } catch {
            lastError = NetworkErrorFilter.message(for: error)
        }
        await loadActiveNode()
    }

    func loadActiveNode() async {
        do {
            let data = try await send("/cgi-bin/xray_switch", timeout: 10)
            if let res = try? decode(XraySwitchResult.self, from: data) {
                if let now = res.now { activeNode = now }
                syncXrayTimer(res)
            }
        } catch {
            // активный узел просто останется прежним
        }
    }

    private func syncXrayTimer(_ res: XraySwitchResult) {
        guard let timer = res.timer, (timer.active ?? false),
              let target = timer.target, !target.isEmpty else {
            xrayTimerEnd = nil
            xrayTimerNode = nil
            AppNotifications.shared.cancelOpenClashTimerEndForXray()
            return
        }
        xrayTimerNode = target
        if let exp = timer.expires_at, exp > 0 {
            xrayTimerEnd = Date(timeIntervalSince1970: exp)
        } else if let left = timer.remaining_sec, left > 0 {
            xrayTimerEnd = Date().addingTimeInterval(left)
        } else {
            xrayTimerEnd = nil
        }
        if let end = xrayTimerEnd {
            AppNotifications.shared.scheduleXrayTimerEnd(
                at: end, node: target, revertTo: timer.revert_to ?? "прежний узел")
        }
    }

    /// Переключение узла Xray: 0 минут = навсегда, иначе таймер автовозврата на роутере.
    func switchNode(_ name: String, minutes: Int = 0) async {
        switchingNode = name
        defer { switchingNode = nil }
        do {
            let data = try await send("/cgi-bin/xray_switch", method: "POST",
                                      body: ["name": name, "minutes": minutes], timeout: 20)
            let res = try decode(XraySwitchResult.self, from: data)
            if res.ok == true {
                activeNode = res.now ?? name
                message = minutes > 0
                    ? "Xray: \(name) на \(minutes) мин"
                    : "Узел: \(activeNode)"
                syncXrayTimer(res)
            } else {
                message = "Не переключилось: \(res.error ?? "ошибка")"
            }
        } catch {
            if let text = NetworkErrorFilter.message(for: error) {
                message = "Ошибка: \(text)"
            }
        }
    }

    func revertXray() async {
        do {
            let data = try await send("/cgi-bin/xray_switch", method: "POST",
                                      body: ["action": "revert"], timeout: 20)
            let res = try decode(XraySwitchResult.self, from: data)
            if res.ok == true {
                activeNode = res.now ?? activeNode
                message = "Xray вернул: \(res.reverted_to ?? activeNode)"
            } else {
                message = "Не вернулось: \(res.error ?? "ошибка")"
            }
            xrayTimerEnd = nil
            xrayTimerNode = nil
            AppNotifications.shared.cancelOpenClashTimerEndForXray()
        } catch {
            if let text = NetworkErrorFilter.message(for: error) {
                message = "Ошибка: \(text)"
            }
        }
    }

    func testSpeed(_ name: String) async {
        testingNode = name
        defer { testingNode = nil }
        do {
            let data = try await send("/cgi-bin/xray_speed", method: "POST",
                                      body: ["name": name], timeout: 25)
            let res = try decode(XraySpeedResult.self, from: data)
            if res.ok == true, let mbps = res.mbps {
                speed[name] = mbps
                message = String(format: "%@: %.1f Мбит/с", name, mbps)
            } else {
                message = "Тест не прошёл: \(res.error ?? "таймаут")"
            }
        } catch {
            if let text = NetworkErrorFilter.message(for: error) {
                message = "Ошибка теста: \(text)"
            }
        }
    }

    // MARK: - OpenClash (v3.0)

    func loadClash() async {
        isLoadingClash = true
        defer { isLoadingClash = false }
        do {
            let data = try await send("/cgi-bin/openclash", timeout: 20)
            let decoded = try decode(OpenClashStatus.self, from: data)
            clash = decoded
            syncTimer(decoded)
            // уведомление о переходе на резерв (с дедупликацией по состоянию)
            AppNotifications.shared.checkOpenClashReserve(
                onReserve: decoded.on_reserve ?? false,
                reserveNode: decoded.reserve_node?.isEmpty == false
                    ? (decoded.reserve_node ?? "") : (decoded.auto_now ?? ""),
                primary: decoded.se1_now ?? "SE #1")
            lastError = decoded.ok == true ? nil : (decoded.error ?? "OpenClash не ответил")
        } catch {
            lastError = NetworkErrorFilter.message(for: error)
        }
    }

    private func syncTimer(_ status: OpenClashStatus) {
        guard let timer = status.timer, (timer.active ?? false),
              let target = timer.target, !target.isEmpty else {
            timerEnd = nil
            timerNode = nil
            Task { await AppNotifications.shared.cancelOpenClashTimerEnd() }
            return
        }
        timerNode = target
        if let exp = timer.expires_at, exp > 0 {
            timerEnd = Date(timeIntervalSince1970: exp)
        } else if let left = timer.remaining_sec, left > 0 {
            timerEnd = Date().addingTimeInterval(left)
        } else {
            timerEnd = nil
        }
        if let end = timerEnd {
            Task {
                await AppNotifications.shared.scheduleOpenClashTimerEnd(
                    at: end, node: target, revertTo: timer.revert_to ?? "Auto-Fallback")
            }
        }
    }

    func loadClashServers(ping: Bool = false) async {
        if ping { isPinging = true }
        defer { if ping { isPinging = false } }
        do {
            let path = ping ? "/cgi-bin/openclash?action=servers&ping=1"
                            : "/cgi-bin/openclash?action=servers"
            let data = try await send(path, timeout: ping ? 45 : 20)
            let decoded = try decode(OpenClashServers.self, from: data)
            clashServers = decoded.servers ?? []
            clashTotal = decoded.total ?? clashServers.count
            clashAlive = decoded.alive ?? clashServers.filter { ($0.delay_ms ?? 0) > 0 }.count
            clashSource = decoded.source ?? ""
        } catch {
            lastError = NetworkErrorFilter.message(for: error)
        }
    }

    func selectClashNode(_ name: String, minutes: Int) async {
        switchingNode = name
        defer { switchingNode = nil }
        do {
            let data = try await send("/cgi-bin/openclash", method: "POST",
                                      body: ["action": "select", "node": name,
                                             "minutes": minutes], timeout: 25)
            let res = try decode(OpenClashSelectResult.self, from: data)
            if res.ok == true {
                message = minutes > 0
                    ? "\(name) — на \(minutes) мин"
                    : "\(name) — выбрано"
                await loadClash()
                await loadClashServers(ping: false)
            } else {
                message = "Не переключилось: \(res.error ?? "ошибка")"
            }
        } catch {
            if let text = NetworkErrorFilter.message(for: error) {
                message = "Ошибка: \(text)"
            }
        }
    }

    func revertClash() async {
        do {
            let data = try await send("/cgi-bin/openclash", method: "POST",
                                      body: ["action": "revert"], timeout: 20)
            let res = try decode(OpenClashRevertResult.self, from: data)
            if res.ok == true {
                message = "Вернул: \(res.reverted_to ?? "Auto-Fallback")"
                timerEnd = nil
                timerNode = nil
                await AppNotifications.shared.cancelOpenClashTimerEnd()
                await loadClash()
                await loadClashServers(ping: false)
            } else {
                message = "Не вернулось: \(res.error ?? "ошибка")"
            }
        } catch {
            if let text = NetworkErrorFilter.message(for: error) {
                message = "Ошибка: \(text)"
            }
        }
    }

    func clashSpeed() async {
        isLoadingSpeed = true
        defer { isLoadingSpeed = false }
        do {
            let data = try await send("/cgi-bin/openclash?action=speed", timeout: 30)
            let res = try decode(OpenClashSimpleResult.self, from: data)
            if res.ok == true, let mbps = res.mbps {
                clashSpeedMbps = mbps
                message = String(format: "Скорость: %.1f Мбит/с", mbps)
            } else {
                message = "Тест не прошёл: \(res.error ?? "таймаут")"
            }
        } catch {
            if let text = NetworkErrorFilter.message(for: error) {
                message = "Ошибка теста: \(text)"
            }
        }
    }

    func updateSubscription(_ target: String) async {
        updatingSubscription = target
        defer { updatingSubscription = nil }
        do {
            let data = try await send("/cgi-bin/openclash", method: "POST",
                                      body: ["action": "update_sub", "target": target],
                                      timeout: 90)
            let res = try decode(OpenClashSimpleResult.self, from: data)
            if res.ok == true {
                message = target == "xray" ? "Подписка Xray обновлена" : "Подписка OpenClash обновлена"
                if target != "xray" {
                    await loadClash()
                    await loadClashServers(ping: false)
                } else {
                    await loadNodes()
                }
            } else {
                message = "Подписка: \(res.error ?? "ошибка")"
            }
        } catch {
            if let text = NetworkErrorFilter.message(for: error) {
                message = "Ошибка подписки: \(text)"
            }
        }
    }

    // MARK: - Wi-Fi и внешний IP (v3.0)

    func loadWifi() async {
        isLoadingWifi = true
        defer { isLoadingWifi = false }
        do {
            let data = try await send("/cgi-bin/openclash?action=wifi", timeout: 20)
            let decoded = try decode(WifiClientsResponse.self, from: data)
            // v6.38: временный сбой роутера (ok=false или ответ без clients) не
            // затирает уже загруженный список устройств пустым.
            if decoded.ok == false {
                if wifi == nil, let text = decoded.error, !text.isEmpty { lastError = text }
                return
            }
            if let list = decoded.clients {
                _ = list
                wifi = decoded
            } else if wifi == nil {
                wifi = decoded
            }
        } catch {
            // Уже есть список — молча оставляем его; иначе показываем ошибку.
            if wifi == nil { lastError = NetworkErrorFilter.message(for: error) }
        }
    }

    func loadExternalIP() async {
        isLoadingExtIP = true
        defer { isLoadingExtIP = false }
        do {
            let data = try await send("/cgi-bin/openclash?action=extip", timeout: 30)
            extIP = try decode(ExternalIPInfo.self, from: data)
        } catch {
            lastError = NetworkErrorFilter.message(for: error)
        }
    }

    func rebootRouter() async {
        do {
            let data = try await send("/cgi-bin/router_status", method: "POST",
                                      body: ["action": "reboot"], timeout: 20)
            let res = try decode(RouterActionResult.self, from: data)
            message = res.ok == true ? "Роутер перезагружается…" : "Не удалось: \(res.error ?? "ошибка")"
        } catch {
            if let text = NetworkErrorFilter.message(for: error) {
                message = "Ошибка: \(text)"
            }
        }
    }

    // MARK: - Медиа: Navidrome, TorrServer, qBittorrent (v3.0)

    func loadMedia() async {
        isLoadingMedia = true
        defer { isLoadingMedia = false }
        do {
            let data = try await send("/cgi-bin/media", timeout: 25)
            media = try decode(MediaState.self, from: data)
        } catch {
            lastError = NetworkErrorFilter.message(for: error)
        }
    }

    func rescanNavidrome() async {
        restartingMedia = "navidrome"
        defer { restartingMedia = nil }
        do {
            let data = try await send("/cgi-bin/media", method: "POST",
                                      body: ["action": "navidrome_rescan"], timeout: 90)
            let res = try decode(MediaState.self, from: data)
            if res.ok == true {
                message = "Navidrome перезапущен — библиотека сканируется"
                media = res
            } else {
                message = "Navidrome: \(res.error ?? "ошибка")"
            }
            await loadMedia()
        } catch {
            if let text = NetworkErrorFilter.message(for: error) {
                message = "Ошибка: \(text)"
            }
        }
    }

    func restartTorrServer() async {
        restartingMedia = "torrserver"
        defer { restartingMedia = nil }
        do {
            let data = try await send("/cgi-bin/media", method: "POST",
                                      body: ["action": "torrserver_restart"], timeout: 90)
            let res = try decode(MediaState.self, from: data)
            if res.ok == true {
                message = "TorrServer перезапущен"
                media = res
            } else {
                message = "TorrServer: \(res.error ?? "ошибка")"
            }
            await loadMedia()
        } catch {
            if let text = NetworkErrorFilter.message(for: error) {
                message = "Ошибка: \(text)"
            }
        }
    }

    func loadTorrents() async {
        isLoadingTorrents = true
        defer { isLoadingTorrents = false }
        do {
            let data = try await send("/cgi-bin/qbit?action=list", timeout: 30)
            let decoded = try decode(QbitList.self, from: data)
            torrents = decoded
            qbitAuthRequired = decoded.auth_required ?? false
            qbitBanned = decoded.banned ?? false
            if decoded.ok == true { qbitLoginError = nil }
        } catch {
            lastError = NetworkErrorFilter.message(for: error)
        }
    }

    func qbitLogin(username: String, password: String) async -> Bool {
        do {
            let data = try await send("/cgi-bin/qbit", method: "POST",
                                      body: ["action": "login", "username": username,
                                             "password": password], timeout: 30)
            let res = try decode(QbitActionResult.self, from: data)
            if res.ok == true {
                qbitAuthRequired = false
                qbitLoginError = nil
                Haptics.success()
                await loadTorrents()
                return true
            }
            qbitLoginError = res.error ?? "неверный логин или пароль"
            Haptics.error()
            return false
        } catch {
            qbitLoginError = NetworkErrorFilter.message(for: error) ?? "ошибка входа"
            return false
        }
    }

    // MARK: v4.2.4: полноценный пульт qBittorrent — лимит скорости и общий старт/пауза

    /// Переключатель «лимит скорости» (alternate speed limits в qBittorrent).
    @discardableResult
    func setQbitSpeedMode(_ on: Bool) async -> Bool {
        do {
            let data = try await send("/cgi-bin/qbit", method: "POST",
                                      body: ["action": "speedmode", "on": on], timeout: 30)
            let res = try decode(QbitActionResult.self, from: data)
            if res.ok == true {
                message = on ? "Лимит скорости включён" : "Лимит скорости снят"
                Haptics.success()
                await loadTorrents()
                return true
            }
            message = res.error ?? "не переключилось"
            Haptics.error()
            return false
        } catch {
            message = NetworkErrorFilter.message(for: error) ?? "нет связи"
            Haptics.error()
            return false
        }
    }

    /// Свои лимиты в КБ/с (0 — без ограничения).
    @discardableResult
    func setQbitLimits(downloadKB: Int, uploadKB: Int) async -> Bool {
        do {
            let data = try await send("/cgi-bin/qbit", method: "POST",
                                      body: ["action": "setlimit",
                                             "dl": max(0, downloadKB) * 1024,
                                             "up": max(0, uploadKB) * 1024], timeout: 30)
            let res = try decode(QbitActionResult.self, from: data)
            if res.ok == true {
                message = downloadKB > 0 || uploadKB > 0
                    ? "Лимит \(downloadKB) / \(uploadKB) КБ/с"
                    : "Лимит снят"
                Haptics.success()
                await loadTorrents()
                return true
            }
            message = res.error ?? "лимит не применился"
            return false
        } catch {
            message = NetworkErrorFilter.message(for: error) ?? "нет связи"
            return false
        }
    }

    /// Пауза или старт всех раздач одним действием.
    @discardableResult
    func torrentAll(paused: Bool) async -> Bool {
        do {
            let data = try await send("/cgi-bin/qbit", method: "POST",
                                      body: ["action": paused ? "pause_all" : "resume_all"],
                                      timeout: 30)
            let res = try decode(QbitActionResult.self, from: data)
            if res.ok == true {
                message = paused ? "Все раздачи на паузе" : "Все раздачи запущены"
                Haptics.success()
                await loadTorrents()
                return true
            }
            message = res.error ?? "не получилось"
            return false
        } catch {
            message = NetworkErrorFilter.message(for: error) ?? "нет связи"
            return false
        }
    }

    func torrentAction(_ action: String, hash: String, deleteFiles: Bool = false) async {
        workingTorrent = hash
        defer { workingTorrent = nil }
        do {
            var body: [String: Any] = ["action": action, "hash": hash]
            if action == "delete" { body["deleteFiles"] = deleteFiles }
            let data = try await send("/cgi-bin/qbit", method: "POST", body: body, timeout: 30)
            let res = try decode(QbitActionResult.self, from: data)
            if res.ok == true {
                switch action {
                case "pause": message = "Пауза"
                case "resume": message = "Запущен"
                default: message = deleteFiles ? "Удалён вместе с файлами" : "Удалён из списка"
                }
            } else {
                message = res.error ?? "не получилось"
            }
        } catch {
            if let text = NetworkErrorFilter.message(for: error) {
                message = "Ошибка: \(text)"
            }
        }
        await loadTorrents()
    }

    /// v3.2: убрать завершённые раздачи одним действием.
    @discardableResult
    func torrentCleanup(deleteFiles: Bool = false) async -> Bool {
        do {
            let data = try await send("/cgi-bin/qbit", method: "POST",
                                      body: ["action": "cleanup", "deleteFiles": deleteFiles],
                                      timeout: 60)
            let res = try decode(QbitActionResult.self, from: data)
            if res.ok == true {
                message = "Убрано завершённых раздач: \(res.removed ?? 0)"
                Haptics.success()
                await loadTorrents()
                return true
            }
            message = res.error ?? "не получилось"
            Haptics.error()
            return false
        } catch {
            message = NetworkErrorFilter.message(for: error) ?? "нет связи"
            Haptics.error()
            return false
        }
    }

    /// v3.1: добавить торрент по magnet-ссылке (проверка формата на роутере).
    @discardableResult
    func addMagnet(_ magnet: String) async -> Bool {
        let text = magnet.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix("magnet:?") else {
            message = "Это не magnet-ссылка"
            Haptics.error()
            return false
        }
        do {
            let data = try await send("/cgi-bin/qbit", method: "POST",
                                      body: ["action": "add", "magnet": text], timeout: 40)
            let res = try decode(QbitActionResult.self, from: data)
            if res.ok == true {
                message = "Торрент добавлен в qBittorrent"
                Haptics.success()
                await loadTorrents()
                return true
            }
            message = res.error ?? "не добавилось"
            Haptics.error()
            return false
        } catch {
            if let text = NetworkErrorFilter.message(for: error) {
                message = "Ошибка: \(text)"
            }
            Haptics.error()
            return false
        }
    }

    // MARK: Рейтинг DoH убран: гонка серверов не отражает реальный серф.

    func refreshAll() async {
        async let a: Void = loadStatus()
        async let b: Void = loadNodes()
        async let c: Void = loadClash()
        async let d: Void = loadClashServers(ping: false)
        async let e: Void = loadWifi()
        async let f: Void = loadMedia()
        async let g: Void = loadTorrents()
        _ = await (a, b, c, d, e, f, g)
    }

    /// v6.38: при заходе на «Роутер» статус часто уже загружен «Домом» —
    /// догружаем только то, чего ещё нет (Wi-Fi, Clash, ноды, медиа, торренты),
    /// параллельно и без повторного запроса статуса.
    func refreshMissing() async {
        let needStatus = status == nil
        let needNodes = subs == nil
        let needClash = clash == nil
        let needServers = clashServers.isEmpty
        let needWifi = wifi == nil
        let needMedia = media == nil
        let needTorrents = torrents == nil
        guard needStatus || needNodes || needClash || needServers
                || needWifi || needMedia || needTorrents else { return }
        await withTaskGroup(of: Void.self) { group in
            if needStatus { group.addTask { await self.loadStatus() } }
            if needNodes { group.addTask { await self.loadNodes() } }
            if needClash { group.addTask { await self.loadClash() } }
            if needServers { group.addTask { await self.loadClashServers(ping: false) } }
            if needWifi { group.addTask { await self.loadWifi() } }
            if needMedia { group.addTask { await self.loadMedia() } }
            if needTorrents { group.addTask { await self.loadTorrents() } }
        }
    }

    /// «Проверить всё»: статус, службы, ноды с живым пингом, Wi-Fi, внешний IP.
    func checkEverything() async {
        await loadStatus()
        await loadClash()
        await loadClashServers(ping: true)
        await loadWifi()
        await loadExternalIP()
        await loadMedia()
        await loadTorrents()
        Haptics.success()
    }
}

// MARK: - v3.3: поиск торрентов и отправка в qBittorrent

extension RouterClient {
    /// Мультипоиск на роутере: Knaben + APIBay (+ RuTracker/RuTor, если доступны).
    /// Возвращает (раздачи, состояние источников, ошибка).
    func searchTorrents(_ query: String, cat: String = "all", quality: String = "any",
                        source: String = "all", limit: Int = 40)
    async -> (hits: [TorrentHit], sources: [String: String], error: String?) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2 else { return ([], [:], nil) }
        let enc = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        do {
            let data = try await send("/cgi-bin/torrent?action=search&q=\(enc)&cat=\(cat)"
                                       + "&quality=\(quality)&source=\(source)&limit=\(limit)",
                                       timeout: 40)
            let res = try decode(TorrentSearchResponse.self, from: data)
            if res.ok == false {
                return ([], res.sources ?? [:], res.error ?? "поиск не ответил")
            }
            return (res.results ?? [], res.sources ?? [:], nil)
        } catch {
            return ([], [:], NetworkErrorFilter.message(for: error) ?? "поиск недоступен")
        }
    }

    /// Живой прогресс закачек для бейджей «Качается 35% · 15 МБ/с».
    func torrentStatus(hashes: [String]) async -> [String: TorrentProgress] {
        let list = hashes.filter { !$0.isEmpty }
        guard !list.isEmpty else { return [:] }
        let joined = list.joined(separator: ",")
            .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        do {
            let data = try await send("/cgi-bin/torrent?action=status&hashes=\(joined)", timeout: 20)
            let res = try decode(TorrentStatusResponse.self, from: data)
            return res.torrents ?? [:]
        } catch {
            return [:]
        }
    }

    /// Отправляет magnet в qBittorrent. Возвращает текст ошибки или nil при успехе.
    func addTorrent(magnet: String, savePath: String) async -> String? {
        do {
            let data = try await send("/cgi-bin/qbit", method: "POST",
                                      body: ["action": "add", "magnet": magnet,
                                             "savepath": savePath], timeout: 60)
            let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            if (obj?["ok"] as? Bool) == true {
                Haptics.success()
                message = "Торрент добавлен"
                await loadTorrents()
                return nil
            }
            Haptics.error()
            return (obj?["error"] as? String) ?? "не добавилось"
        } catch {
            Haptics.error()
            return NetworkErrorFilter.message(for: error) ?? "нет связи с роутером"
        }
    }
}

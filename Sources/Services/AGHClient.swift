import Foundation
import SwiftUI

enum AGHError: LocalizedError {
    case notConfigured
    case httpError(Int, String)
    case invalidURL

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Сервер не настроен"
        case .invalidURL: return "Неверный URL"
        case .httpError(let code, let msg): return "HTTP \(code): \(msg)"
        }
    }
}

// MARK: - v6.11: нормализация домена для route_map

/// Ключ домена для `route_map` — то же преобразование, что у сервера
/// (`_normalize_domain` в `route_map`, `CONTRACT_AGH_611.md`):
/// trim + lowercased → убрать `scheme://` → отрезать всё с первого `/`, `?`
/// или `#` → убрать `user@` → отрезать `:port` → обрезать крайние точки.
/// `https://app-measurement.com/sdk-exp` → `app-measurement.com`.
func routeDomainKey(_ raw: String) -> String {
    var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if let r = s.range(of: "://") {
        s = String(s[r.upperBound...])
    }
    if let cut = s.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) {
        s = String(s[..<cut])
    }
    if let at = s.lastIndex(of: "@") {
        s = String(s[s.index(after: at)...])
    }
    if let colon = s.firstIndex(of: ":") {
        s = String(s[..<colon])
    }
    return s.trimmingCharacters(in: CharacterSet(charactersIn: "."))
}

/// v6.34: для каких имён `route_map` спрашивать бессмысленно — локальный
/// reverse-DNS (`*.in-addr.arpa`, `*.ip6.arpa`) и служебные имена локальной
/// сети (`*.local`, `*.lan`, `home.arpa`), а также строка-тип `PTR`.
/// Сотни таких запросов (например с `TV LG OLED C3`) забивали пачки по 60
/// доменов и задерживали метки реальных доменов. Сама строка в Журнале
/// остаётся как была — просто без запроса к `/cgi-bin/route_map`.
/// v6.35: сюда же `*.ts.net` (Tailscale) — их метки `TS` и `LOCAL` считаются
/// локально на телефоне (`V5LogLocalRoute`), серверу их слать не нужно.
func routeMapSkipsKey(_ raw: String) -> Bool {
    let key = raw.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
    guard !key.isEmpty else { return true }
    if key == "ptr" || key.hasPrefix("ptr ") { return true }
    if key == "in-addr.arpa" || key.hasSuffix(".in-addr.arpa") { return true }
    if key == "ip6.arpa" || key.hasSuffix(".ip6.arpa") { return true }
    if key == "local" || key.hasSuffix(".local") { return true }
    if key == "lan" || key.hasSuffix(".lan") { return true }
    if key == "home.arpa" || key.hasSuffix(".home.arpa") { return true }
    if key == "ts.net" || key.hasSuffix(".ts.net") { return true }
    return false
}

/// v6.17: один общий декодер JSON на файл — вместо `JSONDecoder()` в каждом
/// вызове. Декод идёт вне главного актора через `AGHClient.decode`.
private let aghDecoder = JSONDecoder()

/// v6.38: частичный агрегат одной страницы `/control/querylog` — считается
/// в фоне (`Task.detached`) для «Статистика → Сегодня / За день».
private struct DayStatsPage {
    var total = 0
    var blocked = 0
    var safe = 0
    var elapsedSum = 0.0
    var elapsedCount = 0
    var hourlyTotal = [Int](repeating: 0, count: 24)
    var hourlyBlocked = [Int](repeating: 0, count: 24)
    var domains: [String: Int] = [:]
    var blockedDomains: [String: Int] = [:]
    var clients: [String: Int] = [:]
    var reachedBefore = false
}

@MainActor
final class AGHClient: ObservableObject {
    @Published var config: ServerConfig?
    @Published var status: AGHStatus?
    @Published var stats: AGHStats?
    @Published var queryLog: [QueryLogItem] = []
    @Published var queryLogOldest: String?
    /// v6.20: поколение журнала — слияние в фоне не перезапишет его, если
    /// за это время журнал обновил другой ответ.
    private var queryLogGeneration = 0
    @Published var isLoadingMoreLog = false
    // MARK: v6.15: история выбранного устройства (серверный фильтр `client=<ip>`)
    /// Для какого IP загружена история устройства.
    @Published var deviceHistoryClient: String = ""
    /// Записи истории выбранного устройства старше живой ленты.
    @Published var deviceHistory: [QueryLogItem] = []
    /// Курсор `before` следующей страницы истории устройства.
    @Published var deviceHistoryOldest: String?
    /// Сервер отдал `done` или пустую страницу — старее записей для устройства нет.
    @Published var deviceHistoryDone = false
    /// Идёт запрос истории устройства.
    @Published var isLoadingDeviceHistory = false
    /// Защита от гонки при быстрой смене устройства.
    private var deviceHistoryToken = UUID()
    // MARK: v5.2.3: журнал за выбранный день
    /// День, за который догружен журнал AdGuard Home.
    @Published var dayLogDay: Date?
    /// Записи AdGuard Home за этот день (только они, без сегодняшних).
    @Published var dayLogItems: [QueryLogItem] = []
    /// Сколько записей дня реально лежит в `dayLogItems`.
    @Published var dayLogLoaded = 0
    /// Сколько записей журнала просмотрено курсором (для надписи «Догружаю…»).
    @Published var dayLogScanned = 0
    /// Дошли ли до начала суток (или журнал кончился).
    @Published var dayLogDone = false
    @Published var isLoadingDayLog = false

    /// Защита от гонки: быстрое переключение дат не должно перетирать
    /// догруженный день ответом старого запроса.
    private var dayLogToken = UUID()
    @Published var filtering: FilteringStatus?
    /// v5.3.4 (build 57): загружен ли `/control/filtering/status` в этой сессии.
    /// Пока `false`, запись `set_rules` запрещена: именно `filtering?.user_rules ?? []`
    /// отправлял на сервер пустой массив `[]` и стирал все свои правила, если
    /// «Фильтры и правила» открыли до первой загрузки.
    @Published var hasLoadedFiltering = false
    /// Почему последняя запись своих правил не прошла (nil — всё хорошо).
    /// Показывается прямо в карточке «Свои правила».
    @Published var rulesError: String?
    @Published var clients: ClientsResponse?
    @Published var dnsInfo: DNSInfo?
    @Published var onlineDevices: [OnlineDevice] = []
    @Published var selectedTab: Int = 0
    @Published var logClientFilterIP: String?
    @Published var logClientFilterName: String?
    @Published var statsPeriod: StatsPeriod = .allTime
    @Published var selectedStatsDay: Date = Date()
    @Published var isLoadingStats = false
    // MARK: v6.38: карточка «Дом → статистика» по выбранному периоду (24 ч / неделя / месяц / всё время)
    @Published var homeStats: AGHStats?
    @Published var homeStatsKey: String = ""
    @Published var isLoadingHomeStats = false
    private var homeStatsCache: [String: (stats: AGHStats, at: Date)] = [:]
    private var homeStatsToken = 0
    /// v6.38: кэш экрана «Статистика»: повторное переключение периодов — мгновенное.
    private var statsCache: [String: (stats: AGHStats, at: Date, ttl: TimeInterval)] = [:]
    private var statsComputeToken = 0
    @Published var lastDeletedRule: (rule: String, index: Int)?
    @Published var deletedRulesHistory: [String] = UserDefaults.standard.stringArray(forKey: "agh_deleted_rules") ?? []
    @Published var isLoading = false
    @Published var lastError: String?
    /// Конец текущей паузы блокировки (для обратного отсчёта и уведомления).
    @Published var pauseEnd: Date?

    /// v3.2: DNS-перезаписи и временный белый список
    @Published var rewrites: [AGHRewrite] = []
    @Published var isLoadingRewrites = false
    @Published var tempRules: [AGHTempRule] = []
    /// v3.2.1: имена устройств с роутера (`cgi-bin/devices`), IP → человеческое имя.
    /// Нужны для «Топ-5 устройств» и журнала, когда AdGuard Home знает только IP.
    @Published var routerDeviceNames: [String: String] = [:]
    /// v4.2.2: клиенты «с улицы» (XHTTP / WS через Cloudflare) и их домены.
    @Published var streetClients: [StreetClient] = []
    @Published var streetDomains: [StreetDomain] = []
    /// v6.8: клиенты с улицы, поставленные на паузу (`xray_sr`, `street_pause`).
    @Published var streetPausedIDs: Set<String> = []
    @Published var isLoadingStreet = false
    // MARK: v5.3.2: маршрут и реальный выходной IP (`cgi-bin/route_map`)
    /// Сопоставление домена с правилом, группой и узлом — по домену запроса.
    @Published var routeMatches: [String: RouteMatch] = [:]
    /// Состояние групп OpenClash из последнего ответа (узлы и их выходные IP).
    @Published var routeGroups: [String: RouteTargetInfo] = [:]
    /// Внешний IP МТС (DIRECT) из последнего ответа.
    @Published var routeDirectIP: String?
    /// Когда по каждому домену последний раз спрашивали роутер.
    private var routeMapLoadedAt: [String: Date] = [:]
    /// Какие домены уже в запросе — чтобы не дублировать загрузку с двух экранов.
    private var routeMapInFlight: Set<String> = []
    /// v6.31: пауза публикации меток маршрута во время прокрутки ленты.
    /// Пока `V5LogLiveGate.shared.isScrolling == true`, новые метки копятся
    /// здесь и попадают в `@Published routeMatches` одной публикацией после
    /// остановки (`flushDeferredRouteMatches()`).
    private var deferredRouteUpdates: [String: RouteMatch] = [:]
    /// Ответ route_map живёт минуту: узел может смениться, а IP МТС — тем более.
    static let routeMapTTL: TimeInterval = 60
    /// v6.8: пакетной метке маршрута в журнале (без замера exit-IP) хватает 5 минут.
    static let routeBatchTTL: TimeInterval = 300
    /// Когда последний раз тянули имена устройств с роутера.
    private var lastRouterNamesLoad = Date.distantPast
    private var lastTempPrune = Date.distantPast
    /// Не чаще раза в 10 секунд пересчитываем статистику на «Обзоре».
    private var lastDashboardStats = Date.distantPast

    private var glSid: String?
    private var standardCookie: String?
    private let session: URLSession
    /// v6.17: одно общее `/control/status` на живой цикл и `refreshAll`.
    private var statusTask: Task<SharedStatusResult, Never>?
    /// v6.17: защита от одновременного полного обновления.
    private var fullRefreshInFlight = false
    /// v6.17: защита от одновременной загрузки имён устройств.
    private var routerNamesInFlight = false
    /// v5.3.1: имена устройств с роутера, сохранённые на диске. На холодном
    /// старте журнал сразу показывает «iPhone My», а не `192.168.8.117`:
    /// ответ `cgi-bin/devices` приходит через секунды, и до него успевала
    /// отрисоваться лента с одними IP-адресами.
    static let routerNamesDefaultsKey = "agh_router_device_names"
    /// v5.3.4 (build 57): общая карта имён `ip -> имя` на диске — роутер плюс
    /// `clients` и `auto_clients` из AdGuard Home. Раньше сохранялись только
    /// имена с роутера, поэтому в начале Журнала всё равно мелькали IP: имя
    /// устройства, которого нет в `cgi-bin/devices`, приходило только вместе
    /// с ответом `/control/clients` через несколько секунд.
    @Published var cachedDeviceNames: [String: String] = [:]
    static let deviceNamesDefaultsKey = "agh_device_names_cache"

    /// Результат общего запроса `/control/status`.
    private struct SharedStatusResult {
        let value: AGHStatus?
        let error: String?
    }

    /// v6.17: декод JSON вне главного актора — неisolated async уходит на
    /// общий пул и не блокирует UI-поток (querylog, qlog, route_map, stats).
    nonisolated static func decode<T: Decodable>(_ type: T.Type, from data: Data) async throws -> T {
        try aghDecoder.decode(T.self, from: data)
    }

    /// v6.17: пакетное обновление сотен строк — без анимации сдвига списка.
    static func withoutAnimation(_ body: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, body)
    }

    /// v6.17: `/control/status` запрашивается один раз на всех: живой цикл
    /// «Дома» (`refreshDashboardLive`) и полный `refreshAll` на холодном старте
    /// делят одну задачу и не шлют запрос дважды.
    private func loadSharedStatus() async -> SharedStatusResult {
        if let running = statusTask { return await running.value }
        let task = Task { @MainActor [weak self] in
            guard let self else { return SharedStatusResult(value: nil, error: nil) }
            do {
                let data = try await self.request("/control/status")
                let decoded = try await Self.decode(AGHStatus.self, from: data)
                return SharedStatusResult(value: decoded, error: nil)
            } catch {
                return SharedStatusResult(value: nil,
                                          error: NetworkErrorFilter.message(for: error))
            }
        }
        statusTask = task
        let result = await task.value
        statusTask = nil
        return result
    }

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 10
        cfg.httpCookieAcceptPolicy = .always
        self.session = URLSession(configuration: cfg)
        self.config = KeychainStore.shared.loadConfig()
        // Восстанавливаем имена из прошлой загрузки — до первого запроса к роутеру.
        if let saved = UserDefaults.standard.dictionary(forKey: Self.routerNamesDefaultsKey) {
            var names: [String: String] = [:]
            for (ip, value) in saved {
                guard let name = value as? String,
                      !name.isEmpty,
                      name != ip else { continue }
                names[ip] = name
            }
            self.routerDeviceNames = names
        }
        // v5.3.4: объединённая карта имён с прошлого запуска — сразу в память,
        // до первого ответа роутера и AdGuard Home.
        if let saved = UserDefaults.standard.dictionary(forKey: Self.deviceNamesDefaultsKey) {
            var names: [String: String] = [:]
            for (ip, value) in saved {
                guard let name = value as? String,
                      !name.isEmpty,
                      name != ip else { continue }
                names[ip] = name
            }
            self.cachedDeviceNames = names
        }
    }

    /// Отпечаток имён с роутера: ключи сортируются, чтобы одинаковый словарь
    /// всегда давал одну строку. Нужен ключу кэша ленты — по нему она
    /// пересобирается, как только пришли имена, даже если новых записей
    /// в журнале ещё нет.
    var routerDeviceNamesFingerprint: String {
        routerDeviceNames
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: ";")
    }

    /// Отпечаток всех известных имён (роутер + клиенты AdGuard Home с диска).
    /// По нему лента «Журнала» пересобирается, как только пришли новые имена.
    var deviceNamesFingerprint: String {
        var all = cachedDeviceNames
        for (ip, name) in aghClientNameMap() { all[ip] = name }
        for (ip, name) in routerDeviceNames { all[ip] = name }
        return all
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: ";")
    }

    func saveAndConnect(_ newConfig: ServerConfig) async throws {
        self.glSid = nil
        self.standardCookie = nil
        self.config = newConfig
        try await authenticate(using: newConfig)
        KeychainStore.shared.saveConfig(newConfig)
        await refreshAll()
    }

    func logout() {
        KeychainStore.shared.deleteConfig()
        self.config = nil
        self.glSid = nil
        self.standardCookie = nil
        self.status = nil
        self.stats = nil
    }

    private func authenticate(using cfg: ServerConfig) async throws {
        switch cfg.authMode {
        case .glinet:
            // v4.2.0: вход всегда через активный адрес (дом или Tailscale).
            let routerURL = RouteManager.shared.rewrite(cfg.routerURL)
            let sid = try await GLNetAuth.login(routerURL: routerURL, username: cfg.username, password: cfg.password)
            self.glSid = sid
        case .standard:
            let base = RouteManager.shared.rewrite(cfg.baseURL)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard let url = URL(string: "\(base)/control/login") else { throw AGHError.invalidURL }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: ["name": cfg.username, "password": cfg.password])
            let (data, resp) = try await session.data(for: req)
            if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
                let msg = String(data: data, encoding: .utf8) ?? "Ошибка входа"
                throw AGHError.httpError(http.statusCode, msg)
            }
        }
    }

    func request(_ path: String, method: String = "GET", body: Any? = nil, retryOn401: Bool = true) async throws -> Data {
        guard let cfg = config else { throw AGHError.notConfigured }
        // v4.2.0: хост подменяется на активный маршрут (192.168.8.1 ↔ 100.85.221.84).
        let base = RouteManager.shared.rewrite(cfg.baseURL)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)\(path)") else { throw AGHError.invalidURL }

        if cfg.authMode == .glinet && glSid == nil {
            try await authenticate(using: cfg)
        }

        var req = URLRequest(url: url)
        req.httpMethod = method
        if let body = body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        if cfg.authMode == .glinet, let sid = glSid {
            req.setValue("Admin-Token=\(sid)", forHTTPHeaderField: "Cookie")
        }

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { return data }

        if http.statusCode == 401 && retryOn401 {
            try await authenticate(using: cfg)
            return try await request(path, method: method, body: body, retryOn401: false)
        }
        if !(200...299).contains(http.statusCode) {
            throw AGHError.httpError(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        return data
    }

    /// Лёгкое обновление активной вкладки: статус, журнал, онлайн-устройства.
    /// Тяжёлую статистику не трогает — её считает refreshAll по кнопке.
    func refreshLive() async {
        let res = await loadSharedStatus()
        if let decoded = res.value, status != decoded {
            self.status = decoded
            syncPauseState()
        }
        await refreshQueryLogOnly()
        await refreshOnlineDevices()
        if Date().timeIntervalSince(lastTempPrune) > 30 {
            lastTempPrune = Date()
            await pruneTempRules()
        }
    }

    /// Лёгкое обновление вкладки «Обзор»: статус, онлайн-устройства и (для периода
    /// «За всё время») сводная статистика. 500 строк журнала не тянет — именно они
    /// заставляли Dashboard и списки перестраиваться посреди прокрутки.
    func refreshDashboardLive() async {
        let res = await loadSharedStatus()
        // v6.17: не публикуем тот же статус повторно — экран не пересобирается.
        if let decoded = res.value, status != decoded {
            self.status = decoded
            syncPauseState()
        }
        await refreshOnlineDevices()
        // Статистика за день считается из журнала (до 100 страниц) — в живом цикле
        // её не трогаем, обновляем только общий счётчик /control/stats.
        if statsPeriod == .allTime, Date().timeIntervalSince(lastDashboardStats) > 10 {
            lastDashboardStats = Date()
            if let data = try? await request("/control/stats"),
               let decoded = try? await Self.decode(AGHStats.self, from: data) {
                if stats != decoded { self.stats = decoded }
            }
        }
        if Date().timeIntervalSince(lastTempPrune) > 30 {
            lastTempPrune = Date()
            await pruneTempRules()
        }
    }

    func refreshQueryLogOnly() async {
        guard let data = try? await request("/control/querylog?limit=500"),
              let decoded = try? await Self.decode(QueryLogResponse.self, from: data) else {
            return
        }
        // v6.14: не публикуем тот же самый журнал повторно — иначе экран
        // пересобирался каждые 2 секунды даже без новых событий.
        if self.queryLog.count <= 500 {
            let newIDs = decoded.data.map { $0.id }
            let oldIDs = self.queryLog.map { $0.id }
            if newIDs != oldIDs {
                queryLogGeneration += 1
                self.queryLog = decoded.data
            }
            if self.queryLogOldest != decoded.oldest {
                self.queryLogOldest = decoded.oldest
            }
            return
        }
        // v6.20: быстрый путь для длинного журнала (16 000+ записей).
        // Сервер отдаёт свежие записи от новых к старым: если первые N ID
        // совпадают, голова не менялась — 16k-фильтр не запускаем.
        let old = self.queryLog
        let fresh = decoded.data
        let headCount = min(64, fresh.count, old.count)
        var headSame = headCount > 0
        if headSame {
            for i in 0..<headCount where fresh[i].id != old[i].id {
                headSame = false
                break
            }
        }
        if headSame {
            if self.queryLogOldest != decoded.oldest {
                self.queryLogOldest = decoded.oldest
            }
            return
        }
        // v6.20: слияние 16k записей — вне главного актора (`Task.detached`).
        let generation = queryLogGeneration
        let merged = await Task.detached(priority: .userInitiated) { () -> [QueryLogItem]? in
            let freshIDs = Set(fresh.map { $0.id })
            var out: [QueryLogItem] = fresh
            out.reserveCapacity(fresh.count + old.count)
            for item in old where !freshIDs.contains(item.id) {
                out.append(item)
            }
            return out
        }.value
        // Пока сливали, журнал мог обновить другой ответ — тогда не трогаем.
        guard self.queryLogGeneration == generation, let merged else { return }
        if merged.count != self.queryLog.count
            || merged.first?.id != self.queryLog.first?.id
            || merged.last?.id != self.queryLog.last?.id {
            queryLogGeneration += 1
            self.queryLog = merged
        }
    }

    /// Догрузка старой ленты («Все» → «Догрузить»).
    ///
    /// v6.5: `older_than` у AdGuard Home v1.0.2 на Flint 4 отвечает пустым
    /// списком даже за пять минут (проверено 17-12-2026), поэтому старые
    /// записи берём из своего CGI `/cgi-bin/qlog?action=older`, который читает
    /// тот же журнал AGH с SSD. Ответ — в формате `/control/querylog`.
    /// v6.26: возвращает `true`, если страница пришла (`ok: true`) — даже
    /// пустая, чтобы экран не ставил ложное «↻ Повторить».
    @discardableResult
    func loadMoreQueryLog() async -> Bool {
        guard !isLoadingMoreLog,
              let oldest = queryLogOldest,
              !oldest.isEmpty else {
            return false
        }
        isLoadingMoreLog = true
        defer { isLoadingMoreLog = false }
        let path = "/cgi-bin/qlog?action=older&before=\(Self.queryEncoded(oldest))&limit=500"
        guard let page = try? await routerGet(QLogPage.self, path) else { return false }
        if page.ok == false { return false }
        let existingIDs = Set(self.queryLog.map { $0.id })
        let older = page.data.filter { !existingIDs.contains($0.id) }
        if older.isEmpty && (page.done ?? true) {
            if queryLogOldest != "" { queryLogOldest = "" }
            return true
        }
        Self.withoutAnimation {
            if !older.isEmpty {
                queryLogGeneration += 1
                self.queryLog.append(contentsOf: older)
            }
            if let next = page.oldest, !next.isEmpty, next != queryLogOldest {
                self.queryLogOldest = next
            }
        }
        return true
    }

    // MARK: - v6.15: история выбранного устройства одним запросом

    /// Первая загрузка истории домашнего устройства.
    ///
    /// Сервер (`/cgi-bin/qlog?action=older&client=<ip>`) отфильтровывает
    /// `querylog.json` по IP прямо при чтении с конца, поэтому редкое
    /// устройство (Yeelight Lamp) сразу получает все свои записи вплоть до
    /// начала журнала (11 декабря) одним запросом, без десятков нажатий.
    @discardableResult
    func loadDeviceHistory(ip: String, before: String? = nil) async -> Bool {
        let clean = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        if deviceHistoryClient != clean {
            deviceHistoryClient = clean
            deviceHistory = []
            deviceHistoryOldest = nil
            deviceHistoryDone = false
        }
        let cursor = (before ?? queryLogOldest ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let start = cursor.isEmpty ? Self.aghTimestamp(Date()) : cursor
        return await fetchDeviceHistoryPage(ip: clean, before: start)
    }

    /// Следующая страница истории устройства (автодогрузка при прокрутке до низа).
    /// Пустой ответ CGI или `done` ставит флаг «больше нет» для этого устройства.
    /// v6.26: возвращает `true`, если страница пришла (`ok: true`) — даже если
    /// в ней не было записей выбранного устройства (улица под `127.0.0.1`).
    @discardableResult
    func loadMoreDeviceHistory(ip: String) async -> Bool {
        let clean = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        if deviceHistoryClient != clean {
            return await loadDeviceHistory(ip: clean, before: queryLogOldest)
        }
        guard !deviceHistoryDone else { return true }
        let cursor = (deviceHistoryOldest ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let start = cursor.isEmpty ? (queryLogOldest ?? Self.aghTimestamp(Date())) : cursor
        return await fetchDeviceHistoryPage(ip: clean, before: start)
    }

    /// Одна страница истории устройства: `client=<ip>`, до 500 записей.
    /// Без `guard isLoadingDeviceHistory`: при быстрой смене устройства новый
    /// запрос не ждёт старый, а ответ старого отбрасывает токен.
    private func fetchDeviceHistoryPage(ip: String, before: String) async -> Bool {
        let token = UUID()
        deviceHistoryToken = token
        isLoadingDeviceHistory = true
        defer { if deviceHistoryToken == token { isLoadingDeviceHistory = false } }
        let path = "/cgi-bin/qlog?action=older&before=\(Self.queryEncoded(before))"
            + "&limit=500&client=\(Self.queryEncoded(ip))"
        guard let page = try? await routerGet(QLogPage.self, path, timeout: 45) else { return false }
        if deviceHistoryToken != token { return false }
        if page.ok == false { return false }
        let existingIDs = Set(self.deviceHistory.map { $0.id })
        let fresh = page.data.filter { !existingIDs.contains($0.id) }
        Self.withoutAnimation {
            if !fresh.isEmpty {
                self.deviceHistory.append(contentsOf: fresh)
            }
            if let next = page.oldest, !next.isEmpty {
                self.deviceHistoryOldest = next
            }
            // v6.15: пустая страница или `done` от CGI — старее записей нет.
            if page.done == true || page.data.isEmpty {
                self.deviceHistoryDone = true
            }
        }
        return true
    }

    // MARK: - v6.5: журнал за день из своего CGI (AGH не умеет `older_than`)

    /// Страница журнала из `/cgi-bin/qlog`.
    struct QLogPage: Decodable {
        let ok: Bool?
        let data: [QueryLogItem]
        let oldest: String?
        let next: Int?
        let done: Bool?
        let scanned: Int?
        let error: String?
    }

    /// GET к CGI роутера с ключом X-AGH-Token (и `?token=` в URL, v6.8).
    func routerGet<T: Decodable>(_ type: T.Type, _ path: String,
                                 timeout: TimeInterval = 30) async throws -> T {
        guard let cfg = config else { throw AGHError.notConfigured }
        let router = cfg.routerURL.isEmpty ? "http://192.168.8.1" : cfg.routerURL
        let base = RouteManager.shared.rewrite(router)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let url0 = URL(string: base + ":8089" + path) else { throw AGHError.invalidURL }
        let url = AGHTokenStore.shared.urlWithToken(url0)
        var req = URLRequest(url: url)
        req.timeoutInterval = timeout
        req.cachePolicy = .reloadIgnoringLocalCacheData
        for (key, value) in AGHTokenStore.shared.headers {
            req.setValue(value, forHTTPHeaderField: key)
        }
        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw AGHError.httpError(http.statusCode, String(data: data.prefix(200), encoding: .utf8) ?? "")
        }
        return try await Self.decode(T.self, from: data)
    }

    /// v6.8: сырой GET к CGI роутера (пакетный `route_map`, токен в `?token=`).
    func routerData(_ path: String, timeout: TimeInterval = 20) async -> Data? {
        guard let cfg = config else { return nil }
        let router = cfg.routerURL.isEmpty ? "http://192.168.8.1" : cfg.routerURL
        let base = RouteManager.shared.rewrite(router)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let url0 = URL(string: base + ":8089" + path) else { return nil }
        var req = URLRequest(url: AGHTokenStore.shared.urlWithToken(url0))
        req.timeoutInterval = timeout
        req.cachePolicy = .reloadIgnoringLocalCacheData
        for (key, value) in AGHTokenStore.shared.headers {
            req.setValue(value, forHTTPHeaderField: key)
        }
        guard let (data, response) = try? await session.data(for: req),
              let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            return nil
        }
        return data
    }

    nonisolated static func queryEncoded(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? value
    }

    /// Журнал AdGuard Home за конкретный день.
    ///
    /// Поле `older_than` у `/control/querylog` — это курсор по времени, поэтому
    /// не нужно листать сегодняшние записи: первый запрос сразу прыгает на конец
    /// выбранных суток, дальше идём назад, пока не соберём `maxItems` записей дня
    /// или не дойдём до его начала. В памяти остаются только записи этого дня.
    func loadQueryLogDay(_ day: Date, maxItems: Int = 1200, pageSize: Int = 500) async {
        let cal = Calendar.current
        let start = cal.startOfDay(for: day)
        guard let end = cal.date(byAdding: .day, value: 1, to: start) else { return }

        isLoadingDayLog = true
        let token = UUID()
        dayLogToken = token
        dayLogDay = day
        dayLogItems = []
        dayLogLoaded = 0
        dayLogScanned = 0
        dayLogDone = false
        defer { isLoadingDayLog = false }

        var collected: [QueryLogItem] = []
        var scanned = 0
        var pages = 0
        var cursor = 0

        let from = Self.aghTimestamp(start)
        let to = Self.aghTimestamp(end)

        // v6.5: свой CGI `/cgi-bin/qlog` читает журнал AGH с SSD по курсору
        // в байтах. Штатный `older_than` у AGH v1.0.2 на Flint 4 всегда
        // отдавал пустой список, поэтому прошлые дни не открывались вовсе.
        while pages < 40 {
            if Task.isCancelled { return }
            pages += 1
            let path = "/cgi-bin/qlog?action=day&from=\(Self.queryEncoded(from))"
                + "&to=\(Self.queryEncoded(to))&limit=\(pageSize)&cursor=\(cursor)"
            guard let page = try? await routerGet(QLogPage.self, path) else {
                break
            }
            if dayLogToken != token { return }
            if page.ok == false {
                dayLogDone = true
                break
            }
            scanned += page.scanned ?? page.data.count
            Self.withoutAnimation {
                dayLogScanned = scanned
                if !page.data.isEmpty {
                    collected.append(contentsOf: page.data)
                    dayLogItems = collected
                    dayLogLoaded = collected.count
                }
            }
            if page.done == true || (page.next ?? 0) == 0 {
                dayLogDone = true
                break
            }
            cursor = page.next ?? 0
            if collected.count >= maxItems { break }
        }
    }

    /// Время для `older_than` — в UTC и в формате, который понимает AdGuard Home.
    nonisolated static func aghTimestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'"
        return formatter.string(from: date)
    }

    /// Свежие записи, пока выбран день «Сегодня»: живые строки дописываются
    /// к догруженному журналу дня, чтобы фильтр не откатывался к последним 500.
    func appendFreshToDayLog(from items: [QueryLogItem]) {
        guard let day = dayLogDay, Calendar.current.isDateInToday(day), !dayLogItems.isEmpty else { return }
        let known = Set(dayLogItems.map { $0.id })
        let fresh = items.filter { !known.contains($0.id) }
        guard !fresh.isEmpty else { return }
        var merged = fresh + dayLogItems
        if merged.count > 4000 {
            merged = Array(merged.prefix(4000))
            dayLogDone = false
        }
        dayLogItems = merged
        dayLogLoaded = merged.count
    }

    func deviceName(for ip: String) -> String? {
        // v4.2.2: сперва имя с роутера — там полная цепочка alias > GL.iNet >
        // AdGuard Home > DHCP. Раньше имя из /control/clients (часто PTR-мусор
        // вроде «iPhone» или старое имя) перебивало его, и имена «сбивались».
        if let name = routerDeviceNames[ip], !name.isEmpty, name != ip {
            return name
        }
        // 6.1: ручные клиенты AdGuard Home (имя задал сам пользователь в AGH)
        // главнее кэша и авто-имён. Раньше старые DHCP-имена из кэша
        // (ATV, POD, DESKTOP-…) перебивали «мои» имена в журнале.
        if let name = manualClientName(for: ip) {
            return name
        }
        // v5.3.4: имена из прошлой сессии (роутер + clients/auto_clients) — до
        // того как роутер и AdGuard Home ответят заново.
        if let name = cachedDeviceNames[ip], !name.isEmpty, name != ip {
            return name
        }
        // Авто-клиенты AGH (DHCP/PTR) — только если ничего лучше не знаем.
        if let auto = clients?.auto_clients?.first(where: { $0.ip == ip }),
           let raw = auto.name?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty, raw != ip {
            return raw
        }
        return nil
    }

    /// Имя ручного клиента AdGuard Home: клиент, которому пользователь сам дал
    /// имя в AGH (`clients[].ids` → IP, `clients[].name` → имя).
    private func manualClientName(for ip: String) -> String? {
        for item in clients?.clients ?? [] where item.ids.contains(ip) {
            let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty, name != ip { return name }
        }
        return nil
    }

    /// Имя онлайн-устройства: display с роутера → карта имён → DHCP → IP.
    func onlineName(for dev: OnlineDevice) -> String {
        if let d = dev.display?.trimmingCharacters(in: .whitespacesAndNewlines),
           !d.isEmpty, d != dev.ip {
            return d
        }
        if let name = deviceName(for: dev.ip), !name.isEmpty, name != dev.ip {
            return name
        }
        if !dev.host.isEmpty { return dev.host }
        return dev.ip
    }

    /// Имя клиента для журнала DNS: роутер/AGH, иначе имя из самого запроса.
    func displayName(for item: QueryLogItem) -> String {
        if let name = deviceName(for: item.client), !name.isEmpty, name != item.client {
            return name
        }
        if let n = item.client_info?.name, !n.isEmpty { return n }
        return item.client
    }

    /// Имена из `cgi-bin/devices` (там уже alias > GL.iNet > AdGuard Home > DHCP).
    func loadRouterDeviceNames() async {
        guard !routerNamesInFlight else { return }
        routerNamesInFlight = true
        defer { routerNamesInFlight = false }
        let base = (config?.routerURL.isEmpty == false ? config?.routerURL : nil) ?? "http://192.168.8.1"
        let clean = RouteManager.shared.rewrite(base).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url0 = URL(string: "\(clean):8089/cgi-bin/devices") else { return }
        let url = AGHTokenStore.shared.urlWithToken(url0)
        guard let (data, resp) = try? await session.data(from: url),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let decoded = try? await Self.decode(DevicesResponseV32.self, from: data) else {
            return
        }
        var map: [String: String] = [:]
        for device in decoded.devices ?? [] {
            let name = device.shownName
            if !device.ip.isEmpty, !name.isEmpty, name != device.ip {
                map[device.ip] = name
            }
        }
        lastRouterNamesLoad = Date()
        // v6.17: не публикуем те же имена повторно (каждые 30 с) и не дёргаем
        // UserDefaults без изменений.
        let changed = routerDeviceNames != map
        if changed { routerDeviceNames = map }
        // v5.3.1: запоминаем имена на диске — следующий холодный старт
        // покажет журнал сразу с человеческими именами.
        if !map.isEmpty && changed {
            UserDefaults.standard.set(map, forKey: Self.routerNamesDefaultsKey)
        }
        rememberDeviceNames(map, routerWins: true)
    }

    /// Имена из AdGuard Home: `clients` (по `ids`) и `auto_clients` (по IP).
    /// Нужны, когда роутер устройства не знает — например, клиент из другой
    /// подсети или устройство, названное только в AdGuard Home.
    private func aghClientNameMap() -> [String: String] {
        var map: [String: String] = [:]
        // 6.1: ручные клиенты AGH главнее авто-клиентов. Раньше второй цикл
        // перезаписывал имя ручного клиента старым DHCP-именем (ATV, POD,
        // DESKTOP-…) по тому же IP — и в журнале имена «сбивались».
        for item in clients?.clients ?? [] {
            let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            for id in item.ids where !id.isEmpty && id != name {
                map[id] = name
            }
        }
        let manualKeys = Set(map.keys)
        for auto in clients?.auto_clients ?? [] {
            guard let raw = auto.name?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty, raw != auto.ip, !manualKeys.contains(auto.ip) else { continue }
            map[auto.ip] = raw
        }
        return map
    }

    /// Имена с роутера обновляем при открытии Журнала и по тапу на вкладку,
    /// но не чаще TTL: `cgi-bin/devices` — CGI, дёргать его на каждый кадр незачем.
    func refreshRouterDeviceNamesIfStale(maxAge: TimeInterval = 30) async {
        if Date().timeIntervalSince(lastRouterNamesLoad) > maxAge {
            await loadRouterDeviceNames()
        }
    }

    /// Дополняет карту имён на диске. `routerWins` — имена с роутера главнее:
    /// там уже лежит вся цепочка alias > GL.iNet > AdGuard Home > DHCP.
    func rememberDeviceNames(_ map: [String: String], routerWins: Bool) {
        guard !map.isEmpty || !cachedDeviceNames.isEmpty else { return }
        var merged = cachedDeviceNames
        for (ip, name) in map {
            let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, clean != ip else { continue }
            merged[ip] = clean
        }
        if routerWins {
            for (ip, name) in routerDeviceNames where !ip.isEmpty && name != ip {
                merged[ip] = name
            }
        }
        // Больше четырёхсот записей в UserDefaults не нужно: домашняя сеть
        // столько устройств не набирает, а кэш не должен расти бесконечно.
        if merged.count > 400 {
            let routerKeys = Set(routerDeviceNames.keys)
            var trimmed = merged.filter { routerKeys.contains($0.key) }
            for (ip, name) in merged.sorted(by: { $0.key < $1.key }) where !routerKeys.contains(ip) {
                if trimmed.count >= 400 { break }
                trimmed[ip] = name
            }
            merged = trimmed
        }
        // v6.17: те же имена не публикуем и не пишем на диск повторно.
        if merged == cachedDeviceNames { return }
        cachedDeviceNames = merged
        UserDefaults.standard.set(merged, forKey: Self.deviceNamesDefaultsKey)
    }

    func refreshAll() async {
        guard !fullRefreshInFlight else { return }
        fullRefreshInFlight = true
        isLoading = true
        lastError = nil
        defer {
            fullRefreshInFlight = false
            isLoading = false
        }
        do {
            async let logData = request("/control/querylog?limit=500")
            async let filtData = request("/control/filtering/status")
            async let cliData = request("/control/clients")
            async let dnsData = request("/control/dns_info")

            // v6.17: статус идёт через общую задачу — холодный старт не шлёт
            // /control/status дважды (живой цикл «Дома» + refreshAll).
            let statusRes = await loadSharedStatus()
            if let decoded = statusRes.value {
                if self.status != decoded { self.status = decoded }
                syncPauseState()
            } else if let errorText = statusRes.error {
                self.lastError = errorText
            }
            // v6.17: декод ответов — вне главного актора.
            let logResp = try await Self.decode(QueryLogResponse.self, from: try await logData)
            queryLogGeneration += 1
            self.queryLog = logResp.data
            self.queryLogOldest = logResp.oldest
            self.filtering = try await Self.decode(FilteringStatus.self, from: try await filtData)
            self.hasLoadedFiltering = true
            self.clients = try? await Self.decode(ClientsResponse.self, from: try await cliData)
            // v5.3.4: имена клиентов AdGuard Home — тоже на диск.
            rememberDeviceNames(aghClientNameMap(), routerWins: true)
            self.dnsInfo = try? await Self.decode(DNSInfo.self, from: try await dnsData)
            // v6.17: три независимые загрузки — параллельно.
            async let statsTask: Void = loadStats(for: statsPeriod, day: selectedStatsDay)
            async let namesTask: Void = loadRouterDeviceNames()
            async let onlineTask: Void = refreshOnlineDevices()
            _ = await (statsTask, namesTask, onlineTask)
        } catch {
            self.lastError = NetworkErrorFilter.message(for: error)
        }
    }

    func refreshOnlineDevices() async {
        let baseRouter = (config?.routerURL.isEmpty == false ? config?.routerURL : nil) ?? "http://192.168.8.1"
        let clean = RouteManager.shared.rewrite(baseRouter).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        // v4.2.2: имена тянем всегда, а не только при полном refreshAll — иначе
        // после открытия «Обзора» имена в списках оставались от DHCP/AGH.
        if Date().timeIntervalSince(lastRouterNamesLoad) > 30 {
            await loadRouterDeviceNames()
        }
        if let url0 = URL(string: "\(clean):8089/cgi-bin/online"),
           let (data, resp) = try? await session.data(from: AGHTokenStore.shared.urlWithToken(url0)),
           let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
           let decoded = try? await Self.decode(OnlineDevicesResponse.self, from: data) {
            let sorted = decoded.online.sorted {
                onlineName(for: $0).localizedCaseInsensitiveCompare(onlineName(for: $1)) == .orderedAscending
            }
            // v6.17: не публикуем тот же список каждые 4 секунды.
            if onlineDevices != sorted { self.onlineDevices = sorted }
            if let street = decoded.street {
                if streetClients != street { self.streetClients = street }
                if street.contains(where: { $0.paused != nil }) {
                    let ids = Set(street.filter { $0.paused == true }.map { $0.id })
                    if streetPausedIDs != ids { self.streetPausedIDs = ids }
                }
            }
            return
        }
        // Fallback: active in AGH queryLog over last 20 minutes
        let cutoff = Date().addingTimeInterval(-20 * 60)
        var seen: [String: OnlineDevice] = [:]
        for item in queryLog {
            if let d = item.queryDate, d >= cutoff, seen[item.client] == nil {
                seen[item.client] = OnlineDevice(ip: item.client, mac: "", state: "ACTIVE",
                                                  host: deviceName(for: item.client) ?? item.client,
                                                  display: deviceName(for: item.client))
            }
        }
        let fallback = Array(seen.values)
        if onlineDevices != fallback { self.onlineDevices = fallback }
    }

    /// Клиенты «с улицы» и их домены из `/cgi-bin/street_clients`.
    /// v6.33: `silent` — не трогать `@Published isLoadingStreet` (спиннер есть
    /// только в экране «Устройства»; в Журнале его тихий опрос каждые 10 с
    /// давал две лишние публикации, пересобирающие `LogV5View.body`).
    func loadStreetClients(silent: Bool = false) async {
        let baseRouter = (config?.routerURL.isEmpty == false ? config?.routerURL : nil) ?? "http://192.168.8.1"
        let clean = RouteManager.shared.rewrite(baseRouter).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url0 = URL(string: "\(clean):8089/cgi-bin/street_clients") else { return }
        if !silent { isLoadingStreet = true }
        defer { if !silent { isLoadingStreet = false } }
        guard let (data, resp) = try? await session.data(from: AGHTokenStore.shared.urlWithToken(url0)),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let decoded = try? await Self.decode(StreetClientsResponse.self, from: data) else {
            return
        }
        if let c = decoded.clients {
            if streetClients != c { self.streetClients = c }
            let idsSet: Set<String>?
            if let ids = decoded.paused ?? decoded.street_paused {
                idsSet = Set(ids)
            } else if c.contains(where: { $0.paused != nil }) {
                idsSet = Set(c.filter { $0.paused == true }.map { $0.id })
            } else {
                idsSet = nil
            }
            if let idsSet, streetPausedIDs != idsSet { self.streetPausedIDs = idsSet }
        }
        if let d = decoded.domains, streetDomains != d { self.streetDomains = d }
    }

    // MARK: - v5.3.2: маршрут запроса и реальный выходной IP

    /// Маршрут домена из кэша: что показать в карточке без ожидания сети.
    func routeMatch(for domain: String) -> RouteMatch? {
        routeMatches[routeDomainKey(domain)]
    }

    /// Спросить роутер, куда уйдёт этот домен, и какой у узла реальный выходной IP.
    /// Кэш минуту: узел может смениться, а внешний IP МТС — тем более. `force`
    /// нужен кнопке «Обновить».
    func loadRouteMap(for domain: String, force: Bool = false) async {
        // v6.11: URL (`https://app-measurement.com/sdk-exp`) превращается в хост
        // `app-measurement.com` — тот же ключ, что у сервера в ответе.
        let key = routeDomainKey(domain)
        guard !key.isEmpty else { return }
        if !force, let at = routeMapLoadedAt[key],
           Date().timeIntervalSince(at) < Self.routeMapTTL { return }
        if routeMapInFlight.contains(key) { return }
        routeMapInFlight.insert(key)
        defer { routeMapInFlight.remove(key) }

        let baseRouter = (config?.routerURL.isEmpty == false ? config?.routerURL : nil) ?? "http://192.168.8.1"
        let clean = RouteManager.shared.rewrite(baseRouter)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard var comp = URLComponents(string: "\(clean):8089/cgi-bin/route_map") else { return }
        var items = [URLQueryItem(name: "domain", value: key)]
        if force { items.append(URLQueryItem(name: "refresh", value: "1")) }
        comp.queryItems = items
        guard let url0 = comp.url else { return }
        let url = AGHTokenStore.shared.urlWithToken(url0)
        guard let (data, resp) = try? await session.data(from: url),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let decoded = try? await Self.decode(RouteMapResponse.self, from: data),
              decoded.ok == true else {
            return
        }
        if let groups = decoded.groups { self.routeGroups = groups }
        if let direct = decoded.direct { self.routeDirectIP = direct.exitIP }
        if let match = decoded.match {
            self.routeMatches[key] = match
            if match.shortLabel != nil { clearRouteAutoRetry(key) }
        }
        routeMapLoadedAt[key] = Date()
    }

    // MARK: - v6.8: пакетная метка маршрута для журнала

    /// Быстрый пакетный запрос `cgi-bin/route_map?action=batch&domains=a,b,c`:
    /// только правило и текущий узел, без замера выходного IP. Ответ кладётся
    /// в тот же `routeMatches`, поэтому метка в строке журнала и карточка
    /// запроса показывают одно и то же.
    func loadRouteBatch(domains: [String], force: Bool = false) async {
        let now = Date()
        let keys = Array(Set(domains
            .map { routeDomainKey($0) }
            .filter { !$0.isEmpty && $0.count <= 253 && !routeMapSkipsKey($0) }))
            .sorted()
        let need = keys.filter { key in
            if force { return true }
            if let at = routeMapLoadedAt[key],
               now.timeIntervalSince(at) < Self.routeBatchTTL { return false }
            return true
        }
        guard !need.isEmpty else { return }
        let fetched = await fetchRouteBatch(need, paced: false)
        publishRouteMatches(fetched.updates)
        let stamp = Date()
        for key in fetched.matched { routeMapLoadedAt[key] = stamp }
    }

    /// v6.34: одна пачка (до 60 доменов) — один запрос `action=batch`.
    private func fetchRouteChunk(_ chunk: [String])
        async -> (updates: [String: RouteMatch], matched: Set<String>) {
        var updates: [String: RouteMatch] = [:]
        var matched = Set<String>()
        let joined = chunk.joined(separator: ",")
        let enc = joined.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? joined
        let path = "/cgi-bin/route_map?action=batch&domains=\(enc)"
        if let data = await routerData(path, timeout: 12) {
            // v6.17: разбор JSON-пачки — вне главного актора.
            let parsed = await Self.parseRouteBatch(data)
            updates = parsed.updates
            matched = parsed.matched
        }
        return (updates, matched)
    }

    /// v6.14: запросы пачками по 60 идут строго по одному (с опциональной
    /// паузой между пачками), а результат возвращается локально — `@Published
    /// routeMatches` обновляется один раз на всю пачку, а не на каждый домен.
    private func fetchRouteBatch(_ need: [String], paced: Bool)
        async -> (updates: [String: RouteMatch], matched: Set<String>) {
        var updates: [String: RouteMatch] = [:]
        var matched = Set<String>()
        var index = 0
        while index < need.count {
            if Task.isCancelled { break }
            let end = min(index + 60, need.count)
            let chunk = Array(need[index..<end])
            index = end
            let fetched = await fetchRouteChunk(chunk)
            updates.merge(fetched.updates) { _, new in new }
            matched.formUnion(fetched.matched)
            if paced && index < need.count {
                try? await Task.sleep(nanoseconds: 60_000_000)
            }
        }
        return (updates, matched)
    }

    /// v6.14: одна публикация на пачку доменов — вместо десятков
    /// `objectWillChange` на каждую строку ответа.
    /// v6.31: во время прокрутки ленты публикации НЕ происходит — метки
    /// копятся в `deferredRouteUpdates` и уходят одной публикацией после
    /// остановки (`flushDeferredRouteMatches()`). Это не даёт `@Published
    /// routeMatches` пересобирать `LogV5View.body` прямо во время инерции.
    private func publishRouteMatches(_ updates: [String: RouteMatch]) {
        guard !updates.isEmpty else { return }
        if V5LogLiveGate.shared.isScrolling {
            deferredRouteUpdates.merge(updates) { _, new in new }
            return
        }
        var all = deferredRouteUpdates
        deferredRouteUpdates.removeAll(keepingCapacity: true)
        all.merge(updates) { _, new in new }
        publishRouteMatchesNow(all)
    }

    /// v6.31: прокрутка остановилась — одна публикация всех накопленных
    /// меток маршрута в `@Published routeMatches` за весь свайп.
    func flushDeferredRouteMatches() {
        guard !deferredRouteUpdates.isEmpty else { return }
        if V5LogLiveGate.shared.isScrolling { return }
        let updates = deferredRouteUpdates
        deferredRouteUpdates.removeAll(keepingCapacity: true)
        publishRouteMatchesNow(updates)
    }

    /// v6.31: фактическая публикация (одна на пачку) + спан `routePublish`.
    private func publishRouteMatchesNow(_ updates: [String: RouteMatch]) {
        guard !updates.isEmpty else { return }
        let span = V5LogHitchMonitor.beginSpan("routePublish")
        defer { V5LogHitchMonitor.endSpan("routePublish", start: span) }
        var merged = routeMatches
        merged.merge(updates) { _, new in new }
        // v6.17: пачка меток — без анимации сдвига ленты.
        Self.withoutAnimation { routeMatches = merged }
    }

    // MARK: - v6.10: очередь пакетной метки маршрута для всего журнала

    /// Домены, которым нужна метка маршрута (их попросили строки журнала
    /// через `onAppear` или список строк целиком).
    private var routePendingDomains: Set<String> = []
    /// v6.34: видимые на экране строки — их метки запрашиваются раньше
    /// остальной очереди (`enqueueRouteBatch(..., priority: true)`).
    private var routePriorityDomains: Set<String> = []
    /// Когда домен уже пытались запросить — чтобы при сбое CGI не долбить
    /// его повторно на каждом появлении строки.
    private var routeBatchAttemptedAt: [String: Date] = [:]
    private var routeFlushScheduled = false
    private var routeFlushRunning = false

    // MARK: v6.36: ограниченный автоповтор пустых меток маршрута

    /// Домен, не получивший метку в пачке (таймаут 12 с, пустой ответ,
    /// `kind = none`), ждёт ограниченного автоповтора: пауза, затем повтор.
    private struct RouteAutoRetryState {
        /// Не раньше этого времени — пауза перед автоповтором.
        var notBefore: Date
        /// Строка была видимой на экране: повтор вперёд очереди и с короткой паузой.
        var priority: Bool
        /// Пачка не ответила целиком — повтор собирается мелкой пачкой (до 20).
        var small: Bool
    }
    /// Домены, ждущие паузу перед автоповтором (ключ — `routeDomainKey`).
    private var routeAutoRetries: [String: RouteAutoRetryState] = [:]
    /// Сколько автоповторов уже запланировано на домен (сбрасывается, когда
    /// метка пришла). Держится отдельно: запись из `routeAutoRetries` уходит
    /// при возврате домена в очередь.
    private var routeAutoRetryCounts: [String: Int] = [:]
    /// Ключи из целиком не ответившей пачки — их повтор идёт мелкими пачками.
    private var routeRetrySmall: Set<String> = []
    /// Одна отложенная задача на ближайшую паузу автоповтора.
    private var routeRetryTask: Task<Void, Never>?
    private var routeRetryScheduledAt: Date?
    /// Сколько раз автоматически повторяем домен без метки (первичная пачка не в счёт).
    static let routeAutoRetryLimit = 2
    /// Пауза перед автоповтором: видимые на экране строки — короче.
    static let routeAutoRetryPauseVisible: TimeInterval = 1.5
    static let routeAutoRetryPauseRegular: TimeInterval = 4
    /// Размер мелкой пачки при повторе после таймаута всей пачки.
    static let routeAutoRetrySmallChunk = 20

    /// v6.36: метка получена (или домен больше не нужен) — снять автоповтор.
    private func clearRouteAutoRetry(_ key: String) {
        routeAutoRetries.removeValue(forKey: key)
        routeAutoRetryCounts.removeValue(forKey: key)
        routeRetrySmall.remove(key)
    }

    /// v6.36: домен не получил метку в пачке — запланировать ограниченный
    /// автоповтор: не больше `routeAutoRetryLimit` раз, с паузой (видимые
    /// строки — вперёд и быстрее). Когда попытки кончились, дальше работает
    /// прежний 20-секундный цикл `routeBatchAttemptedAt`.
    private func scheduleRouteAutoRetry(for key: String, visible: Bool,
                                       wholeChunkFailed: Bool, now: Date) {
        guard !routeMapSkipsKey(key) else { return }
        if let at = routeMapLoadedAt[key], now.timeIntervalSince(at) < Self.routeBatchTTL {
            clearRouteAutoRetry(key)
            return
        }
        if let match = routeMatches[key], match.shortLabel != nil {
            clearRouteAutoRetry(key)
            return
        }
        let done = routeAutoRetryCounts[key] ?? 0
        guard done < Self.routeAutoRetryLimit else {
            routeRetrySmall.remove(key)
            routeAutoRetryCounts.removeValue(forKey: key)
            return
        }
        routeAutoRetryCounts[key] = done + 1
        var state = routeAutoRetries[key]
            ?? RouteAutoRetryState(notBefore: now, priority: false, small: false)
        state.priority = state.priority || visible
        state.small = state.small || wholeChunkFailed
        let base = state.priority ? Self.routeAutoRetryPauseVisible
                                  : Self.routeAutoRetryPauseRegular
        // Пауза растёт: 1.5 → 3 с у видимых строк, 4 → 8 с у остальных.
        let pause = done == 0 ? base : base * 2
        state.notBefore = now.addingTimeInterval(pause)
        routeAutoRetries[key] = state
        if state.small { routeRetrySmall.insert(key) }
    }

    /// v6.36: пауза автоповтора прошла — вернуть домены в очередь меток
    /// (видимые строки — в приоритетную, остальные — в хвост).
    private func promoteDueRouteAutoRetries(now: Date) {
        guard !routeAutoRetries.isEmpty else { return }
        let dueKeys = routeAutoRetries.compactMap {
            $0.value.notBefore <= now ? $0.key : nil
        }
        for key in dueKeys {
            guard let state = routeAutoRetries.removeValue(forKey: key) else { continue }
            if routeMapSkipsKey(key) {
                clearRouteAutoRetry(key)
                continue
            }
            if let at = routeMapLoadedAt[key], now.timeIntervalSince(at) < Self.routeBatchTTL {
                clearRouteAutoRetry(key)
                continue
            }
            if let match = routeMatches[key], match.shortLabel != nil {
                clearRouteAutoRetry(key)
                continue
            }
            // Снимаем 20-секундную заслонку — домен идёт на автоповтор.
            routeBatchAttemptedAt.removeValue(forKey: key)
            if state.priority {
                routePendingDomains.remove(key)
                routePriorityDomains.insert(key)
            } else if !routePriorityDomains.contains(key) {
                routePendingDomains.insert(key)
            }
        }
    }

    /// v6.36: одна отложенная задача на ближайшую паузу автоповтора —
    /// без шторма: все ждущие домены возвращаются одной общей пачкой.
    private func scheduleRouteRetryFlush() {
        guard let due = routeAutoRetries.values.map({ $0.notBefore }).min() else { return }
        if let scheduled = routeRetryScheduledAt, scheduled <= due { return }
        routeRetryTask?.cancel()
        routeRetryScheduledAt = due
        let delay = max(0.05, due.timeIntervalSinceNow)
        routeRetryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.routeRetryTask = nil
            self.routeRetryScheduledAt = nil
            await self.flushRouteBatchQueue()
        }
    }

    /// v6.10: попросить метку маршрута для домена строки журнала
    /// (`onAppear`). Свежий кэш (TTL 5 минут) не трогаем, а накопленные
    /// домены уходят в `route_map?action=batch` пачками по 60.
    func requestRouteBatch(domain: String) {
        let key = routeDomainKey(domain)
        guard !key.isEmpty, key.count <= 253 else { return }
        // v6.34: локальный reverse-DNS и служебные имена не спрашиваем.
        guard !routeMapSkipsKey(key) else { return }
        let now = Date()
        if let at = routeMapLoadedAt[key], now.timeIntervalSince(at) < Self.routeBatchTTL { return }
        if let tried = routeBatchAttemptedAt[key], now.timeIntervalSince(tried) < 20 { return }
        if routePendingDomains.insert(key).inserted {
            scheduleRouteFlush()
        }
    }

    /// v6.10: поставить в очередь сразу все домены строк журнала.
    /// В запрос уйдут только те, у кого нет свежего кэша или истёк TTL.
    /// v6.34: `priority: true` — видимые на экране строки: встают в начало
    /// очереди, раньше остальных доменов.
    func enqueueRouteBatch(domains: [String], priority: Bool = false) {
        let now = Date()
        var added = false
        for raw in domains {
            let key = routeDomainKey(raw)
            guard !key.isEmpty, key.count <= 253 else { continue }
            // v6.34: локальный PTR-шум (`*.in-addr.arpa`, `*.ip6.arpa`,
            // `*.local`, `*.lan`, `home.arpa`) не спрашиваем — он забивал
            // пачки по 60 и тормозил реальные домены.
            if routeMapSkipsKey(key) { continue }
            // v6.36: домен уже ждёт автоповтора — видимая строка поднимает
            // его в приоритет и сокращает паузу, но дублировать не надо.
            if var retry = routeAutoRetries[key] {
                if priority {
                    retry.priority = true
                    let soon = now.addingTimeInterval(Self.routeAutoRetryPauseVisible)
                    if soon < retry.notBefore { retry.notBefore = soon }
                    routeAutoRetries[key] = retry
                    scheduleRouteRetryFlush()
                }
                continue
            }
            if let at = routeMapLoadedAt[key], now.timeIntervalSince(at) < Self.routeBatchTTL { continue }
            if let tried = routeBatchAttemptedAt[key], now.timeIntervalSince(tried) < 20 { continue }
            if priority {
                routePendingDomains.remove(key)
                if routePriorityDomains.insert(key).inserted {
                    routeAutoRetryCounts.removeValue(forKey: key)
                    added = true
                }
            } else if routePriorityDomains.contains(key) {
                // уже в приоритетной очереди — не дублируем
                continue
            } else if routePendingDomains.insert(key).inserted {
                routeAutoRetryCounts.removeValue(forKey: key)
                added = true
            }
        }
        if added { scheduleRouteFlush() }
    }

    /// Одна отложенная задача на разбор очереди: за кадр прокрутки
    /// прилетает много строк — они собираются в общую пачку.
    private func scheduleRouteFlush() {
        guard !routeFlushScheduled, !routeFlushRunning else { return }
        routeFlushScheduled = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 120_000_000)
            self.routeFlushScheduled = false
            await self.flushRouteBatchQueue()
        }
    }

    /// v6.34: взять следующую пачку (до `limit` доменов) для запроса:
    /// сначала видимые строки из приоритетной очереди, затем остальные.
    /// Свежие (TTL) и недавно пробованные домены пропускаются.
    /// v6.36: домены из целиком не ответившей пачки (`routeRetrySmall`)
    /// собираются отдельной мелкой пачкой (до 20) и не смешиваются с общей —
    /// большая пачка снова не успела бы за таймаут 12 с. Возвращает ключи
    /// пачки и множество видимых на экране строк (для приоритета автоповтора).
    private func takeNextRouteChunk(limit: Int, now: Date)
        -> (keys: [String], visible: Set<String>) {
        func eligible(_ key: String) -> Bool {
            if routeMapSkipsKey(key) { return false }
            if let at = routeMapLoadedAt[key], now.timeIntervalSince(at) < Self.routeBatchTTL { return false }
            if let tried = routeBatchAttemptedAt[key], now.timeIntervalSince(tried) < 20 { return false }
            return true
        }
        var out: [String] = []
        var visible = Set<String>()
        out.reserveCapacity(limit)
        var ordered: [(key: String, priority: Bool)] = []
        ordered.reserveCapacity(routePriorityDomains.count + routePendingDomains.count)
        for key in routePriorityDomains.sorted() { ordered.append((key, true)) }
        for key in routePendingDomains.sorted() { ordered.append((key, false)) }
        var smallChunk: Bool?
        for item in ordered {
            if out.count >= limit { break }
            let small = routeRetrySmall.contains(item.key)
            if let mode = smallChunk {
                if small != mode { continue }
            } else {
                smallChunk = small
            }
            if small, out.count >= Self.routeAutoRetrySmallChunk { break }
            if item.priority {
                routePriorityDomains.remove(item.key)
            } else {
                routePendingDomains.remove(item.key)
            }
            guard eligible(item.key) else { continue }
            out.append(item.key)
            if item.priority { visible.insert(item.key) }
        }
        return (out, visible)
    }

    /// v6.10: разобрать очередь пачками по 60 уникальных доменов, которых
    /// нет в кэше или у которых истёк TTL. Запросы идут строго по одному,
    /// между пачками — короткая пауза (никакого шторма запросов).
    /// v6.34: метки публикуются после КАЖДОЙ пачки (60 доменов) в idle —
    /// видимые кружочки маршрута появляются сразу, не дожидаясь конца всего
    /// прохода (6.33 копил все пачки и публиковал один раз в конце). Во время
    /// прокрутки `publishRouteMatches` копит их в `deferredRouteUpdates` —
    /// одна публикация после остановки (`flushDeferredRouteMatches()`).
    /// Видимые строки (`priority`) всегда впереди остальной очереди.
    /// v6.36: домен без метки в пачке (таймаут, пустой ответ, `kind = none`) —
    /// ограниченный автоповтор (до 2 раз, с паузой; видимые строки вперёд и
    /// раньше). Публикация прежняя: в скролле копится в `deferredRouteUpdates`,
    /// так что autoretur не пересобирает `LogV5View.body` в прокрутке.
    func flushRouteBatchQueue() async {
        guard !routeFlushRunning else { return }
        routeFlushRunning = true
        defer { routeFlushRunning = false }
        while true {
            if Task.isCancelled { break }
            // v6.36: пауза автоповтора прошла — вернуть домены в очередь.
            promoteDueRouteAutoRetries(now: Date())
            guard !routePendingDomains.isEmpty || !routePriorityDomains.isEmpty else { break }
            let chunk = takeNextRouteChunk(limit: 60, now: Date())
            let keys = chunk.keys
            if keys.isEmpty { break }
            let attemptStamp = Date()
            for key in keys { routeBatchAttemptedAt[key] = attemptStamp }
            let fetched = await fetchRouteChunk(keys)
            let loadedAt = Date()
            for key in fetched.matched {
                routeMapLoadedAt[key] = loadedAt
                clearRouteAutoRetry(key)
            }
            if !fetched.updates.isEmpty {
                // v6.14: пачка — одна публикация routeMatches.
                // v6.34: в idle — сразу после пачки.
                publishRouteMatches(fetched.updates)
            }
            // v6.36: не получившие метку — ограниченный автоповтор.
            let missed = keys.filter { !fetched.matched.contains($0) }
            if !missed.isEmpty {
                let wholeChunkFailed = fetched.matched.isEmpty
                for key in missed {
                    scheduleRouteAutoRetry(for: key,
                                           visible: chunk.visible.contains(key),
                                           wholeChunkFailed: wholeChunkFailed,
                                           now: loadedAt)
                }
            }
            if !routePendingDomains.isEmpty || !routePriorityDomains.isEmpty {
                // как раньше: короткая пауза между пачками, чтобы CGI не
                // получал пачки без передышки.
                try? await Task.sleep(nanoseconds: 80_000_000)
            }
        }
        // v6.36: остались домены на паузе — одна отложенная задача.
        scheduleRouteRetryFlush()
    }

    /// Разбор ответа пакетного режима: `{domain: {kind,target,node}}` или
    /// он же под ключом `results` / `domains` / `batch` / `matches`.
    /// v6.14: найденные классы копятся в `updates` — в `@Published routeMatches`
    /// они попадают одной публикацией.
    @discardableResult
    nonisolated static func parseRouteBatch(_ data: Data) async -> (updates: [String: RouteMatch], matched: Set<String>) {
        var updates: [String: RouteMatch] = [:]
        var done = Set<String>()
        var cleanedData = data
        if cleanedData.starts(with: [0xEF, 0xBB, 0xBF]) { cleanedData = cleanedData.dropFirst(3) }
        guard let root = try? JSONSerialization.jsonObject(with: cleanedData) else { return (updates, done) }
        var dict: [String: Any]?
        if let obj = root as? [String: Any] {
            if obj["ok"] as? Bool == false { return (updates, done) }
            let wrappers = ["results", "domains", "batch", "matches", "map", "data", "items"]
            if let inner = wrappers.compactMap({ obj[$0] as? [String: Any] }).first {
                dict = inner
            } else {
                var copy = obj
                for meta in ["ok", "now", "updated_at", "ttl", "error", "count", "ts", "elapsed_ms"] {
                    copy.removeValue(forKey: meta)
                }
                dict = copy
            }
        }
        guard let dict else { return (updates, done) }
        for (rawKey, value) in dict {
            // Сервер отдаёт ещё и алиас под исходной строкой
            // (`https://app-measurement.com/sdk-exp`) — нормализуем к одному хоту.
            let key = routeDomainKey(rawKey)
            guard !key.isEmpty else { continue }
            if let entry = value as? [String: Any] {
                let e = (entry["match"] as? [String: Any]) ?? entry
                let kind = (e["kind"] as? String)?.lowercased()
                let target = e["target"] as? String
                let node = e["node"] as? String
                let rule = e["rule"] as? String
                if kind == nil && target == nil && node == nil && rule == nil { continue }
                let chain = (e["chain"] as? [Any])?.compactMap { $0 as? String }
                let match = RouteMatch(domain: key, rule: rule, target: target, kind: kind,
                                       node: node, nodeFull: e["node_full"] as? String,
                                       chain: chain, exitIP: e["exit_ip"] as? String,
                                       exitAt: e["exit_at"] as? Double)
                updates[key] = match
                // v6.36: `kind = none` — метки нет (правило не нашлось, например
                // Clash API на миг не отдал список правил). В `matched` не идёт:
                // домен получит ограниченный автоповтор, а не застынет без бейджа.
                if kind != "none" { done.insert(key) }
            } else if let text = value as? String, !text.isEmpty {
                let upper = text.uppercased()
                let kind: String
                if upper == "DIRECT" { kind = "direct" }
                else if upper.contains("REJECT") { kind = "reject" }
                else { kind = "proxy" }
                let match = RouteMatch(domain: key, rule: nil,
                                       target: kind == "proxy" ? text : nil, kind: kind,
                                       node: kind == "proxy" ? text : nil, nodeFull: nil,
                                       chain: nil, exitIP: nil, exitAt: nil)
                updates[key] = match
                done.insert(key)
            }
        }
        return (updates, done)
    }

    func openLiveLog(forIP ip: String, name: String) {
        self.logClientFilterIP = ip
        self.logClientFilterName = name
        self.selectedTab = 1
    }

    func clearLogClientFilter() {
        self.logClientFilterIP = nil
        self.logClientFilterName = nil
    }

    func loadStats(for period: StatsPeriod, day: Date, force: Bool = false) async {
        self.statsPeriod = period
        self.selectedStatsDay = day
        let key = statsCacheKey(period, day: day)

        // v6.38: кэш — вернулся к этому периоду в течение TTL → показываем сразу, без спиннера.
        if !force, let hit = statsCache[key], Date().timeIntervalSince(hit.at) < hit.ttl {
            if stats != hit.stats { self.stats = hit.stats }
            return
        }

        statsComputeToken += 1
        let token = statsComputeToken
        isLoadingStats = true
        defer { if token == statsComputeToken { isLoadingStats = false } }

        switch period {
        case .allTime:
            if let decoded = await fetchStats(recentMs: nil) {
                guard token == statsComputeToken else { return }
                statsCache[key] = (decoded, Date(), 30)
                if stats != decoded { self.stats = decoded }
            }
        case .today, .day:
            let target = period == .today ? Date() : day
            let isToday = Calendar.current.isDateInToday(target)
            if isToday {
                // v6.38: «Сегодня» — один быстрый запрос вместо постраничного чтения
                // журнала: /control/stats?recent=(час+1)h отдаёт ровно корзины с 00:00
                // текущих суток до текущего часа (смещение MSK — целое число часов,
                // поэтому границы корзин AGH совпадают с полуночью по Москве).
                let hour = Calendar.current.component(.hour, from: Date())
                let recentMs = Int64(hour + 1) * 3_600_000
                if let decoded = await fetchStats(recentMs: recentMs) {
                    guard token == statsComputeToken else { return }
                    statsCache[key] = (decoded, Date(), 30)
                    if stats != decoded { self.stats = decoded }
                    return
                }
                // AGH не принял recent — падаем на постраничный подсчёт (кэш + прогресс).
            }
            await computeStatsFromQueryLog(forDay: target, token: token)
            if token == statsComputeToken, let current = self.stats {
                statsCache[key] = (current, Date(), isToday ? 30 : 600)
            }
        }
    }

    private func statsCacheKey(_ period: StatsPeriod, day: Date) -> String {
        switch period {
        case .allTime: return "all"
        case .today: return "today"
        case .day:
            let df = DateFormatter()
            df.locale = Locale(identifier: "en_US_POSIX")
            df.dateFormat = "yyyy-MM-dd"
            return "day|" + df.string(from: day)
        }
    }

    /// v6.38: `/control/stats` с явным окном `recent=<ms>` (кратно часу) или без него
    /// (весь срок хранения — у Flint 4 30 дней). Используется и «Домом», и «Статистикой».
    func fetchStats(recentMs: Int64?) async -> AGHStats? {
        let path = recentMs.map { "/control/stats?recent=\($0)" } ?? "/control/stats"
        guard let data = try? await request(path),
              let decoded = try? await Self.decode(AGHStats.self, from: data) else { return nil }
        return decoded
    }

    // MARK: v6.38: статистика «Дома» по периоду (меню 24 ч / неделя / месяц / всё время)

    func loadHomeStats(period: HomeStatsPeriod, force: Bool = false) async {
        let key = period.rawValue
        if !force, let hit = homeStatsCache[key], Date().timeIntervalSince(hit.at) < 40 {
            if homeStatsKey != key || homeStats != hit.stats {
                homeStatsKey = key
                homeStats = hit.stats
            }
            return
        }
        homeStatsToken += 1
        let token = homeStatsToken
        if homeStats == nil || homeStatsKey != key { isLoadingHomeStats = true }
        defer { if token == homeStatsToken { isLoadingHomeStats = false } }

        var fetched: AGHStats?
        if let ms = period.recentMs {
            fetched = await fetchStats(recentMs: ms)
            // «За месяц»: если AGH не принял recent на границе interval — берём без recent.
            if fetched == nil && period == .month { fetched = await fetchStats(recentMs: nil) }
        } else {
            fetched = await fetchStats(recentMs: nil)
        }
        guard token == homeStatsToken, let fetched else { return }
        homeStatsCache[key] = (fetched, Date())
        if homeStatsKey != key || homeStats != fetched {
            homeStatsKey = key
            homeStats = fetched
        }
    }

    /// v6.38: постраничный подсчёт за календарный день прямо из `/control/querylog`
    /// (AGH хранит журнал 90 дней) — в фоне, с прогрессом и без лишних запросов:
    ///  • страница 2000 записей вместо 1000 — вдвое меньше раундов;
    ///  • для прошлого дня сразу прыгаем в его конец (`older_than=<день+1 00:00Z>`),
    ///    а не листаем журнал с сегодняшнего дня;
    ///  • разбор дат и агрегация — в `Task.detached`, не на главном потоке;
    ///  • после каждой страницы публикуется промежуточный результат — экран
    ///    показывает растущие цифры вместо пустого спиннера.
    private func computeStatsFromQueryLog(forDay day: Date, token: Int) async {
        let cal = Calendar.current
        let dayStart = cal.startOfDay(for: day)
        guard let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) else { return }
        let isToday = cal.isDateInToday(day)

        var hourlyTotal = [Int](repeating: 0, count: 24)
        var hourlyBlocked = [Int](repeating: 0, count: 24)
        var total = 0
        var blockedCount = 0
        var safeCount = 0
        var elapsedSum = 0.0
        var elapsedCount = 0
        var domainCounts: [String: Int] = [:]
        var blockedDomainCounts: [String: Int] = [:]
        var clientCounts: [String: Int] = [:]

        var olderThan: String? = nil
        if !isToday {
            // Конец целевого дня в UTC (Z) — без «+» в query-строке.
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(secondsFromGMT: 0)
            f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'"
            olderThan = f.string(from: dayEnd)
        }

        let pageLimit = 2000
        let maxPages = 60
        var pages = 0

        while pages < maxPages {
            pages += 1
            if token != statsComputeToken { return }
            let path: String
            if let ot = olderThan,
               let enc = ot.addingPercentEncoding(withAllowedCharacters: .alphanumerics) {
                path = "/control/querylog?older_than=\(enc)&limit=\(pageLimit)"
            } else {
                path = "/control/querylog?limit=\(pageLimit)"
            }
            guard let data = try? await request(path),
                  let resp = try? await Self.decode(QueryLogResponse.self, from: data),
                  !resp.data.isEmpty else { break }

            let start = dayStart
            let end = dayEnd
            let page = resp.data
            // Тяжёлое (разбор ISO-дат, раскладка по часам/доменам/клиентам) — вне главного актора.
            let agg = await Task.detached(priority: .userInitiated) { () -> DayStatsPage in
                var out = DayStatsPage()
                let f1 = ISO8601DateFormatter()
                f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                let f2 = ISO8601DateFormatter()
                f2.formatOptions = [.withInternetDateTime]
                for item in page {
                    let t = item.time
                    guard let d = f1.date(from: t) ?? f2.date(from: t) else { continue }
                    if d < start {
                        out.reachedBefore = true
                        continue
                    }
                    if d >= end { continue }
                    out.total += 1
                    let h = cal.component(.hour, from: d)
                    if (0..<24).contains(h) {
                        out.hourlyTotal[h] += 1
                        if item.isBlocked { out.hourlyBlocked[h] += 1 }
                    }
                    if item.isBlocked {
                        out.blocked += 1
                        out.blockedDomains[item.question.name, default: 0] += 1
                    }
                    if item.reason == "SafeBrowsing" || item.reason == "Parental" {
                        out.safe += 1
                    }
                    if let msStr = item.elapsedMs, let ms = Double(msStr) {
                        out.elapsedSum += ms / 1000.0
                        out.elapsedCount += 1
                    }
                    out.domains[item.question.name, default: 0] += 1
                    out.clients[item.client, default: 0] += 1
                }
                return out
            }.value

            guard token == statsComputeToken else { return }
            total += agg.total
            blockedCount += agg.blocked
            safeCount += agg.safe
            elapsedSum += agg.elapsedSum
            elapsedCount += agg.elapsedCount
            for i in 0..<24 {
                hourlyTotal[i] += agg.hourlyTotal[i]
                hourlyBlocked[i] += agg.hourlyBlocked[i]
            }
            for (k, v) in agg.domains { domainCounts[k, default: 0] += v }
            for (k, v) in agg.blockedDomains { blockedDomainCounts[k, default: 0] += v }
            for (k, v) in agg.clients { clientCounts[k, default: 0] += v }

            // Промежуточный результат — уже виден на экране.
            let topDomains = domainCounts.sorted { $0.value > $1.value }.prefix(10).map { [$0.key: $0.value] }
            let topBlocked = blockedDomainCounts.sorted { $0.value > $1.value }.prefix(10).map { [$0.key: $0.value] }
            let topClients = clientCounts.sorted { $0.value > $1.value }.prefix(10).map { [$0.key: $0.value] }
            let avgTime = elapsedCount > 0 ? elapsedSum / Double(elapsedCount) : 0.0
            let partial = AGHStats(
                num_dns_queries: total,
                num_blocked_filtering: blockedCount,
                num_replaced_safebrowsing: safeCount,
                num_replaced_parental: 0,
                num_replaced_safesearch: 0,
                avg_processing_time: avgTime,
                dns_queries: hourlyTotal,
                blocked_filtering: hourlyBlocked,
                top_queried_domains: topDomains,
                top_blocked_domains: topBlocked,
                top_clients: topClients
            )
            if stats != partial { self.stats = partial }

            if agg.reachedBefore || resp.oldest == nil || resp.oldest == olderThan { break }
            olderThan = resp.oldest
        }
    }

    func setProtection(enabled: Bool, durationMs: Int64? = nil) async {
        do {
            var body: [String: Any] = ["enabled": enabled]
            if let d = durationMs { body["duration"] = d }
            _ = try await request("/control/protection", method: "POST", body: body)
            // сразу считаем конец паузы, чтобы отсчёт и уведомление были точными
            if !enabled, let d = durationMs, d > 0 {
                pauseEnd = Date().addingTimeInterval(Double(d) / 1000)
                if let end = pauseEnd {
                    AppNotifications.shared.schedulePauseEnd(at: end)
                }
            } else if enabled {
                pauseEnd = nil
                AppNotifications.shared.cancelPauseEnd()
            }
            if let data = try? await request("/control/status"),
               let decoded = try? await Self.decode(AGHStatus.self, from: data) {
                if status != decoded { self.status = decoded }
                syncPauseState()
            }
            await loadStats(for: statsPeriod, day: selectedStatsDay)
        } catch {
            lastError = NetworkErrorFilter.message(for: error)
        }
    }

    /// Сверяет паузу со статусом AGH: точный конец + одно уведомление, без дублей.
    private func syncPauseState() {
        guard let status else { return }
        if status.protection_enabled {
            if pauseEnd != nil { AppNotifications.shared.cancelPauseEnd() }
            pauseEnd = nil
            return
        }
        guard let duration = status.protection_disabled_duration, duration > 0 else {
            pauseEnd = nil
            AppNotifications.shared.cancelPauseEnd()
            return
        }
        let end = Date().addingTimeInterval(Double(duration) / 1000)
        // пересчитываем только при заметном расхождении (не дёргаем уведомление каждые 2 с)
        if pauseEnd == nil || abs(end.timeIntervalSince(pauseEnd!)) > 20 {
            pauseEnd = end
            AppNotifications.shared.schedulePauseEnd(at: end)
        }
    }

    /// Сброс статистики AdGuard Home (с подтверждением в интерфейсе).
    func resetStatistics() async {
        do {
            _ = try await request("/control/stats_reset", method: "POST", body: [String: Any]())
            await refreshAll()
        } catch {
            lastError = NetworkErrorFilter.message(for: error)
        }
    }

    func clearCache() async {
        do {
            _ = try await request("/control/cache_clear", method: "POST", body: [:])
            await refreshAll()
        } catch {
            lastError = NetworkErrorFilter.message(for: error)
        }
    }

    func refreshFilters() async {
        do {
            _ = try await request("/control/filtering/refresh", method: "POST", body: ["whitelist": false])
            await refreshAll()
        } catch {
            lastError = NetworkErrorFilter.message(for: error)
        }
    }

    func toggleFilterList(_ list: FilterList, enabled: Bool) async {
        do {
            let body: [String: Any] = [
                "url": list.url,
                "whitelist": false,
                "data": ["name": list.name, "url": list.url, "enabled": enabled]
            ]
            _ = try await request("/control/filtering/set_url", method: "POST", body: body)
            await refreshAll()
        } catch {
            lastError = NetworkErrorFilter.message(for: error)
        }
    }

    func addUserRule(_ rule: String) async {
        let clean = rule.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        // v5.3.4: пишем только на базе свежего списка с сервера (`writeUserRules`).
        let written = await writeUserRules { current in
            current.contains(clean) ? current : current + [clean]
        }
        if written { await refreshAll() }
    }

    func removeUserRule(_ rule: String) async {
        var deletedIndex: Int?
        let written = await writeUserRules { current in
            let cleaned = current.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            guard let idx = cleaned.firstIndex(of: rule) else { return current }
            deletedIndex = idx
            var next = cleaned
            next.remove(at: idx)
            return next
        }
        guard written else { return }
        guard let idx = deletedIndex else { return }
        self.lastDeletedRule = (rule: rule, index: idx)
        if !deletedRulesHistory.contains(rule) {
            deletedRulesHistory.insert(rule, at: 0)
            if deletedRulesHistory.count > 50 { deletedRulesHistory = Array(deletedRulesHistory.prefix(50)) }
            UserDefaults.standard.set(deletedRulesHistory, forKey: "agh_deleted_rules")
        }
        await refreshAll()
    }

    func restoreDeletedRule(_ rule: String) async {
        deletedRulesHistory.removeAll { $0 == rule }
        UserDefaults.standard.set(deletedRulesHistory, forKey: "agh_deleted_rules")
        if lastDeletedRule?.rule == rule { lastDeletedRule = nil }
        await addUserRule(rule)
    }

    func clearDeletedHistory() {
        deletedRulesHistory.removeAll()
        UserDefaults.standard.set(deletedRulesHistory, forKey: "agh_deleted_rules")
        lastDeletedRule = nil
    }

    func undoDeleteUserRule() async {
        guard let deleted = lastDeletedRule else { return }
        let written = await writeUserRules { current in
            guard !current.contains(deleted.rule) else { return current }
            var next = current
            let idx = min(max(0, deleted.index), next.count)
            next.insert(deleted.rule, at: idx)
            return next
        }
        guard written else { return }
        self.lastDeletedRule = nil
        await refreshAll()
    }

    /// v5.3.4 (build 57): заменить одно правило, не трогая остальные.
    /// Пишет так же, как добавление и удаление, — через `writeUserRules`.
    @discardableResult
    func editUserRule(_ rule: String, to newValue: String) async -> Bool {
        let new = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !new.isEmpty else {
            lastError = "Правило не может быть пустым"
            return false
        }
        var replaced = false
        let written = await writeUserRules { current in
            guard let idx = current.firstIndex(of: rule) else { return current }
            var next = current
            next[idx] = new
            replaced = true
            return next
        }
        guard written, replaced else { return false }
        await refreshAll()
        return true
    }

    func toggleBlockDomain(_ domain: String, block: Bool, clientIP: String? = nil) async {
        let clean = domain.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let suffix = (clientIP != nil && !(clientIP ?? "").isEmpty) ? "$client=\(clientIP!)" : ""
        let rule = block ? "||\(clean)^\(suffix)" : "@@||\(clean)^\(suffix)"
        await addUserRule(rule)
    }

    func filterName(for id: Int?) -> String? {
        guard let id else { return nil }
        if id == 0 { return "Пользовательские правила" }
        return filtering?.filters?.first(where: { $0.id == id })?.name
    }
}

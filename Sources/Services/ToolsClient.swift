import Foundation

enum ToolsError: LocalizedError {
    case badURL
    case http(Int, String)
    case decoding(String)

    var errorDescription: String? {
        switch self {
        case .badURL: return "Неверный адрес роутера"
        case .http(let code, let msg): return "HTTP \(code): \(msg)"
        case .decoding(let msg): return "Ответ не разобран: \(msg)"
        }
    }
}

/// v6.17: один общий декодер JSON на файл (snake_case) — вместо `JSONDecoder()`
/// в каждом запросе. Декод идёт вне главного актора через `ToolsClient.decode`.
private let toolsDecoder: JSONDecoder = {
    let dec = JSONDecoder()
    dec.keyDecodingStrategy = .convertFromSnakeCase
    return dec
}()

/// Запросы к новым CGI v3.1 на Flint 4 (:8089) — устройства, гостевая сеть, файлы,
/// ПК, радар соединений, скорость, тесты, температура, бэкапы, пресеты, события.
@MainActor
final class ToolsClient: ObservableObject {
    // Устройства
    @Published var devices: [RouterDevice] = []
    @Published var deviceCounts: [String: Int] = [:]
    @Published var routeTargets: [RouteTarget] = []
    @Published var isLoadingDevices = false
    /// Когда список устройств обновлялся последний раз (для тихой предзагрузки).
    var devicesLoadedAt = Date.distantPast
    @Published var workingDevice: String?
    @Published var deviceFilter = ""

    // v5.3.3: служба Appleseum (установка .ipa с iPhone)
    @Published var appleseum: AppleseumState?
    @Published var isLoadingAppleseum = false
    @Published var appleseumWorking = false
    // v6.3: «Локатор» — круг семьи на карте, геозоны, чат и SOS через
    // `/cgi-bin/locator`. Состояние одно (`/api/state`), история — по участникам.
    @Published var locatorState: LocatorState?
    @Published var isLoadingLocator = false
    @Published var locatorWorking = false
    @Published var locatorError: String?
    @Published var locatorInfo: String?
    @Published var locatorHistory: [Int: [LocatorPoint]] = [:]
    @Published var locatorMessages: [LocatorMessage] = []
    /// Последний созданный/перевыпущенный конфиг OwnTracks (QR + ссылка).
    @Published var locatorCreated: LocatorMemberCreated?
    @Published var locatorLastPush: LocatorPushResult?

    // v6.2: Apple ID внутри Appleseum и добавление приложений по ссылке
    @Published var appleseumAccounts: [AppleseumAccount] = []
    @Published var appleseumActiveSession: String?
    @Published var isLoadingAppleseumAccounts = false
    @Published var appleseumAccountWorking: String?
    @Published var appleseumAcquire: AppleseumAcquireResult?
    @Published var appleseumAcquireStage = ""
    @Published var appleseumAcquirePercent = 0
    @Published var appleseumAcquiring = false

    // Гостевая сеть
    @Published var guest: GuestState?
    @Published var isLoadingGuest = false
    @Published var guestWorking = false

    // Файлы
    @Published var files: FileListing?
    @Published var isLoadingFiles = false
    @Published var filesWorking = false
    @Published var uploadProgress: Double?

    // ПК
    @Published var pc: PCState?
    @Published var pcClip: PCClipState?
    @Published var isLoadingPC = false
    @Published var pcWorking = false

    // Радар
    @Published var connections: [ConnectionRow] = []
    @Published var connTotals: (down: Int, up: Int) = (0, 0)
    @Published var isLoadingConnections = false

    // Скорость
    @Published var traffic: TrafficSample?
    @Published var speedSeries: [SpeedPoint] = []
    @Published var wifiSpeed: WifiSpeedResult?
    @Published var isTestingWifi = false

    // Тесты
    @Published var services: [ServiceCheck] = []
    @Published var isTestingServices = false
    @Published var leak: LeakResponse?
    @Published var isTestingLeak = false
    @Published var ports: [HostPorts] = []
    @Published var isScanningPorts = false

    // Температура, бэкапы, пресеты, события
    @Published var tempPoints: [TempPoint] = []
    @Published var backups: [BackupItem] = []
    @Published var isBackingUp = false
    @Published var presetState: PresetState?
    @Published var presetRunning: String?
    @Published var presetSteps: [PresetStep] = []
    @Published var events: [HomeEvent] = []
    @Published var isLoadingEvents = false

    @Published var lastError: String?
    @Published var message: String?

    // v3.2: сервисы/группы, Tailscale, порты, MAC, диск, пинг
    @Published var proxyGroups: [ProxyGroupInfo] = []
    @Published var isLoadingGroups = false
    @Published var workingNode: String?
    /// v3.2.1: все доступные серверы (подписка + свои) для выбора в любую группу
    @Published var availableNodes: [AvailableNode] = []
    @Published var isLoadingNodes = false
    @Published var manualGroups: [String: ManualGroupState] = [:]
    @Published var clashRules: [ClashRule] = []
    @Published var isLoadingRules = false
    // v6.11: единый снимок правил в боевом порядке, списков GitHub (RULE-SET)
    // и целей (`openclash?action=rules_all`) для экрана «Правила и списки».
    @Published var clashAllRules: ClashAllRulesResponse?
    @Published var isLoadingAllClashRules = false
    @Published var tailscale: TailscaleInfo?
    @Published var isLoadingTailscale = false
    /// v4.2.3: адреса Cloudflare для входа «с улицы» (`/cgi-bin/cf_ips`).
    @Published var cfIPs: CloudflareIPsResponse?
    /// v6.22: профиль WS (`/cgi-bin/cf_ips?transport=ws`, inbound in_ws_sr).
    @Published var cfIPsWS: CloudflareIPsResponse?
    @Published var isLoadingCfIPs = false

    // v4.2.4: «С улицы» (устройства и ссылки), режим отъезда, авто-доктор,
    // история метрик, живые логи, службы ПК и маршрут домена.
    @Published var vlessGen: VLESSGenResponse?
    @Published var isLoadingVless = false
    @Published var vlessWorking = false
    @Published var travel: TravelStatus?
    @Published var isLoadingTravel = false
    @Published var travelWorking = false
    @Published var doctor: DoctorStatus?
    @Published var isLoadingDoctor = false
    @Published var doctorWorking = false
    @Published var metrics: MetricsHistory?
    @Published var isLoadingMetrics = false
    @Published var logs: LogsResponse?
    @Published var isLoadingLogs = false
    @Published var logSource = "openclash"
    @Published var pcServices: PCServices?
    @Published var isLoadingPCServices = false
    @Published var domainTargets: DomainTargetsResponse?
    @Published var isLoadingDomainTargets = false
    @Published var routeWorking = false
    /// v4.1.7: устройство, с которым сейчас идёт действие (одобрить / удалить)
    @Published var tailscaleWorking: String?
    @Published var isCreatingTailscaleKey = false
    @Published var sysInfo: SysInfo?

    // v5.0.2: Wi-Fi-журнал с роутера (`/cgi-bin/wifi_events`) и слепки конфигов
    // (`/cgi-bin/safety`). Оба CGI живут на :8089 рядом с остальными.
    @Published var wifiJournal: WifiJournalResponse?
    @Published var isLoadingWifiJournal = false
    @Published var safetyList: SafetyListResponse?
    @Published var isLoadingSafety = false
    /// Результаты «Проверить» по каждому слепку (ts → ответ CGI).
    @Published var safetyVerify: [String: SafetyVerifyResponse] = [:]
    @Published var safetyWorkingTs: String?
    @Published var safetyRestore: SafetyRestoreResponse?
    @Published var cables: [CablePort] = []
    @Published var mac: WanMacInfo?
    @Published var ssd: SSDInfo?
    @Published var pingItems: [PingItem] = []
    @Published var isPinging = false
    @Published var isSwitchingMac = false
    @Published var vpnDefaultGroup = "FALLBACK"
    /// Имена из AdGuard Home: IP → имя. Ставится при подключении AGH.
    var aghNameResolver: (@MainActor (String) -> String?)?

    var baseURL: String = "http://192.168.8.1"

    private let session: URLSession

    /// v6.17: декод JSON вне главного актора (rules_all, devices, файлы и т. д.).
    nonisolated static func decode<T: Decodable>(_ type: T.Type, from data: Data) async throws -> T {
        try toolsDecoder.decode(T.self, from: data)
    }

    struct SpeedPoint: Identifiable, Hashable {
        let date: Date
        let down: Double
        let up: Double
        var id: Date { date }
    }

    struct WifiSpeedResult {
        var downMbps: Double
        var upMbps: Double?
        var at: Date
        var megabytes: Int
    }

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 20
        // v6.2: добавление приложения и скачивание .ipa в Appleseum может идти
        // до нескольких минут — общий лимит ресурса поднят с 120 с до 7 мин.
        cfg.timeoutIntervalForResource = 420
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpMaximumConnectionsPerHost = 4
        self.session = URLSession(configuration: cfg)
    }

    // MARK: - Транспорт

    func url(_ path: String) -> URL? {
        // v4.2.0: любой запрос идёт по активному маршруту (дом ↔ Tailscale).
        let clean = RouteManager.shared.rewrite(baseURL)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        return URL(string: clean + ":8089" + path)
    }

    func send(_ path: String, method: String = "GET", body: [String: Any]? = nil,
                      timeout: TimeInterval = 20) async throws -> Data {
        guard let u0 = url(path) else { throw ToolsError.badURL }
        // v6.8: `?token=` — uhttpd на :8089 обрезает заголовок X-AGH-Token.
        let u = AGHTokenStore.shared.urlWithToken(u0)
        var req = URLRequest(url: u)
        req.httpMethod = method
        req.timeoutInterval = timeout
        // v6.5: ключ X-AGH-Token аудита 17-12-2026 — на каждый запрос к CGI роутера.
        for (key, value) in AGHTokenStore.shared.headers {
            req.setValue(value, forHTTPHeaderField: key)
        }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let text = String(data: data.prefix(200), encoding: .utf8) ?? ""
            throw ToolsError.http(http.statusCode, text)
        }
        return data
    }

    func get<T: Decodable>(_ type: T.Type, _ path: String,
                                   timeout: TimeInterval = 20) async throws -> T {
        let data = try await send(path, timeout: timeout)
        // v6.17: декод — вне главного актора.
        do { return try await Self.decode(T.self, from: data) }
        catch { throw ToolsError.decoding(String(describing: error).prefix(120).description) }
    }

    func post<T: Decodable>(_ type: T.Type, _ path: String, _ body: [String: Any],
                                    timeout: TimeInterval = 30) async throws -> T {
        let data = try await send(path, method: "POST", body: body, timeout: timeout)
        do { return try await Self.decode(T.self, from: data) }
        catch { throw ToolsError.decoding(String(describing: error).prefix(120).description) }
    }

    func fail(_ where_: String, _ error: Error) {
        let text = NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription
        lastError = text
        ErrorLogStore.shared.add(where_: where_, message: text)
    }

    // MARK: - Устройства

    var filteredDevices: [RouterDevice] {
        let q = deviceFilter.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return devices }
        return devices.filter {
            $0.shownName.lowercased().contains(q)
                || $0.ip.contains(q)
                || $0.mac.lowercased().contains(q)
                || $0.leaseName.lowercased().contains(q)
        }
    }

    /// `silent` — фоновый опрос (цикл каждые 8 с): не дёргает `isLoadingDevices`
    /// true→false, чтобы не перерисовывать экран дважды за круг.
    func loadDevices(silent: Bool = false) async {
        if !silent { isLoadingDevices = true }
        defer { if !silent { isLoadingDevices = false } }
        do {
            let res = try await get(DevicesResponseV32.self, "/cgi-bin/devices")
            if res.ok == false { throw ToolsError.decoding(res.error ?? "ошибка") }
            var rows = res.devices ?? []
            // Порядок имён: своё имя > AdGuard Home > GL.iNet > DHCP
            for i in rows.indices {
                if !rows[i].alias.isEmpty {
                    rows[i].display = rows[i].alias
                    continue
                }
                if let name = aghNameResolver?(rows[i].ip), !name.isEmpty {
                    rows[i].display = name
                    continue
                }
                if !rows[i].glName.isEmpty {
                    rows[i].display = rows[i].glName
                } else if !rows[i].leaseName.isEmpty {
                    rows[i].display = rows[i].leaseName
                } else {
                    rows[i].display = rows[i].ip.isEmpty ? rows[i].mac : rows[i].ip
                }
            }
            // v6.17: сравниваем перед записью — те же данные не публикуем.
            if devices != rows { devices = rows }
            let counts = res.counts ?? [:]
            if deviceCounts != counts { deviceCounts = counts }
            devicesLoadedAt = Date()
            if let list = res.cables, cables != list { cables = list }
            if let def = res.vpnDefault, !def.isEmpty, vpnDefaultGroup != def { vpnDefaultGroup = def }
            if lastError != nil { lastError = nil }
        } catch { fail("devices", error) }
    }

    func loadRouteTargets() async {
        guard routeTargets.isEmpty else { return }
        do {
            let res = try await get(RouteTargetsResponse.self, "/cgi-bin/devices?action=targets")
            routeTargets = res.targets ?? []
        } catch { fail("targets", error) }
    }

    @discardableResult
    func setAlias(_ device: RouterDevice, name: String, icon: String) async -> Bool {
        workingDevice = device.id
        defer { workingDevice = nil }
        do {
            let res = try await post(DeviceListResponse.self, "/cgi-bin/devices",
                                     ["action": "alias", "mac": device.mac,
                                      "name": name, "icon": icon])
            _ = res
            await loadDevices()
            Haptics.success()
            return true
        } catch { fail("alias", error); Haptics.error(); return false }
    }

    @discardableResult
    func pause(_ device: RouterDevice, minutes: Int) async -> Bool {
        workingDevice = device.id
        defer { workingDevice = nil }
        do {
            _ = try await post(DeviceListResponse.self, "/cgi-bin/devices",
                               ["action": "pause", "mac": device.mac,
                                "ip": device.ip, "minutes": minutes])
            await loadDevices()
            Haptics.success()
            message = minutes > 0 ? "Интернет приостановлен на \(minutes) мин" : "Интернет возвращён"
            return true
        } catch { fail("pause", error); Haptics.error(); return false }
    }

    @discardableResult
    func setInternet(_ device: RouterDevice, on: Bool) async -> Bool {
        await setInternet(mac: device.mac, ip: device.ip, on: on)
    }

    /// v6.8: тумблер «Пауза / Включить интернет» в строке журнала.
    /// `on == false` — пауза до «вернуть» (minutes -1 на роутере), `true` — вернуть.
    @discardableResult
    func setInternet(mac: String, ip: String, on: Bool) async -> Bool {
        workingDevice = mac.isEmpty ? ip : mac
        defer { workingDevice = nil }
        do {
            _ = try await post(DeviceListResponse.self, "/cgi-bin/devices",
                               ["action": "internet", "mac": mac, "ip": ip, "on": on])
            await loadDevices()
            Haptics.success()
            message = on ? "Интернет включён" : "Интернет поставлен на паузу"
            return true
        } catch { fail("internet", error); Haptics.error(); return false }
    }

    /// v6.8: пауза клиента «с улицы» (`xray_sr`) через `/cgi-bin/devices`.
    @discardableResult
    func setStreetPaused(id: String, paused: Bool) async -> Bool {
        workingDevice = id
        defer { workingDevice = nil }
        do {
            _ = try await post(DeviceListResponse.self, "/cgi-bin/devices",
                               ["action": "street_pause", "id": id, "pause": paused], timeout: 30)
            await loadDevices()
            Haptics.success()
            message = paused ? "Клиент с улицы на паузе" : "Клиент с улицы снова в сети"
            return true
        } catch { fail("street_pause", error); Haptics.error(); return false }
    }

    @discardableResult
    func setQoS(_ device: RouterDevice, mbit: Int) async -> Bool {
        workingDevice = device.id
        defer { workingDevice = nil }
        do {
            _ = try await post(DeviceListResponse.self, "/cgi-bin/devices",
                               ["action": "qos", "mac": device.mac,
                                "ip": device.ip, "down": mbit])
            await loadDevices()
            Haptics.success()
            message = mbit > 0 ? "Лимит \(mbit) Мбит/с" : "Лимит снят"
            return true
        } catch { fail("qos", error); Haptics.error(); return false }
    }

    @discardableResult
    func setRoute(_ device: RouterDevice, target: String) async -> Bool {
        workingDevice = device.id
        defer { workingDevice = nil }
        do {
            _ = try await post(DeviceListResponse.self, "/cgi-bin/devices",
                               ["action": "route", "mac": device.mac,
                                "ip": device.ip, "target": target], timeout: 150)
            await loadDevices()
            Haptics.success()
            return true
        } catch { fail("route", error); Haptics.error(); return false }
    }

    // MARK: - Гостевая сеть

    func loadGuest() async {
        isLoadingGuest = true
        defer { isLoadingGuest = false }
        do { guest = try await get(GuestState.self, "/cgi-bin/guest") }
        catch { fail("guest", error) }
    }

    @discardableResult
    func guestOn(ssid: String, password: String, minutes: Int) async -> Bool {
        guestWorking = true
        defer { guestWorking = false }
        do {
            let res = try await post(GuestState.self, "/cgi-bin/guest",
                                     ["action": "on", "ssid": ssid,
                                      "password": password, "minutes": minutes],
                                     timeout: 90)
            await loadGuest()
            if res.ok == false {
                lastError = res.error ?? "не включилось"
                Haptics.error()
                return false
            }
            Haptics.success()
            return true
        } catch { fail("guest_on", error); Haptics.error(); return false }
    }

    @discardableResult
    func guestOff() async -> Bool {
        guestWorking = true
        defer { guestWorking = false }
        do {
            _ = try await post(GuestState.self, "/cgi-bin/guest", ["action": "off"],
                               timeout: 90)
            await loadGuest()
            Haptics.warning()
            return true
        } catch { fail("guest_off", error); Haptics.error(); return false }
    }

    // MARK: - Appleseum (v5.3.3)

    /// Статус службы: выключена (0 МБ RAM) или работает на своём порту.
    func loadAppleseum() async {
        isLoadingAppleseum = true
        defer { isLoadingAppleseum = false }
        do { appleseum = try await get(AppleseumState.self, "/cgi-bin/appleseum", timeout: 12) }
        catch { fail("appleseum", error) }
    }

    @discardableResult
    func appleseumStart() async -> Bool {
        appleseumWorking = true
        defer { appleseumWorking = false }
        do {
            let res = try await post(AppleseumState.self, "/cgi-bin/appleseum",
                                     ["action": "start"], timeout: 45)
            appleseum = res
            if res.running == true {
                Haptics.success()
                return true
            }
            lastError = res.message ?? res.error ?? "Appleseum не поднялся"
            Haptics.error()
            return false
        } catch { fail("appleseum_start", error); Haptics.error(); return false }
    }

    @discardableResult
    func appleseumStop() async -> Bool {
        appleseumWorking = true
        defer { appleseumWorking = false }
        do {
            let res = try await post(AppleseumState.self, "/cgi-bin/appleseum",
                                     ["action": "stop"], timeout: 30)
            appleseum = res
            Haptics.warning()
            return res.running != true
        } catch { fail("appleseum_stop", error); Haptics.error(); return false }
    }

    // MARK: - Appleseum: аккаунты и добавление по ссылке (v6.2)

    /// Сохранённые Apple ID и активная сессия. Служба поднимается на время
    /// запроса и сама выключается — на роутере остаётся 0 МБ RAM.
    @discardableResult
    func appleseumSavedAccounts() async -> Bool {
        isLoadingAppleseumAccounts = true
        defer { isLoadingAppleseumAccounts = false }
        do {
            let res = try await post(AppleseumAccountsResponse.self, "/cgi-bin/appleseum",
                                     ["action": "saved_accounts"], timeout: 60)
            appleseumAccounts = res.accounts ?? []
            appleseumActiveSession = res.activeSessionId
            if res.ok == false { lastError = res.error ?? "не удалось прочитать аккаунты" }
            return res.ok == true
        } catch { fail("appleseum_accounts", error); return false }
    }

    /// «Сохранить сессию» на аккаунте: сессия не стирается при переключении и выходе.
    @discardableResult
    func appleseumPinAccount(_ account: AppleseumAccount, pinned: Bool) async -> Bool {
        appleseumAccountWorking = account.id
        defer { appleseumAccountWorking = nil }
        do {
            let res = try await post(AppleseumAccountsResponse.self, "/cgi-bin/appleseum",
                                     ["action": "pin_account", "session_id": account.sessionId,
                                      "pinned": pinned], timeout: 60)
            if let list = res.accounts { appleseumAccounts = list }
            if let active = res.activeSessionId { appleseumActiveSession = active }
            if res.ok == false {
                lastError = res.error ?? "не удалось сохранить сессию"
                Haptics.error()
                return false
            }
            Haptics.success()
            return true
        } catch { fail("appleseum_pin", error); Haptics.error(); return false }
    }

    /// Сделать сохранённую сессию активной (без удаления остальных).
    @discardableResult
    func appleseumSwitchAccount(_ account: AppleseumAccount) async -> Bool {
        appleseumAccountWorking = account.id
        defer { appleseumAccountWorking = nil }
        do {
            let res = try await post(AppleseumAccountsResponse.self, "/cgi-bin/appleseum",
                                     ["action": "switch_account", "session_id": account.sessionId],
                                     timeout: 60)
            if let list = res.accounts { appleseumAccounts = list }
            if let active = res.activeSessionId { appleseumActiveSession = active }
            if res.ok == false {
                lastError = res.error ?? "не удалось переключить аккаунт"
                Haptics.error()
                return false
            }
            Haptics.tap()
            return true
        } catch { fail("appleseum_switch", error); Haptics.error(); return false }
    }

    /// Добавить бесплатное приложение по ссылке App Store на выбранный Apple ID.
    /// Скачивание .ipa может идти несколько минут — запрос живёт до 6 минут,
    /// а прогресс подтягивается опросом, чтобы экран не замирал.
    @discardableResult
    func appleseumAcquire(url: String, sessionId: String?, download: Bool) async -> Bool {
        appleseumAcquiring = true
        appleseumAcquire = nil
        appleseumAcquireStage = "starting"
        appleseumAcquirePercent = 0
        var body: [String: Any] = ["action": "acquire", "url": url, "download": download]
        if let sessionId, !sessionId.isEmpty { body["session_id"] = sessionId }
        let poll = Task { @MainActor [weak self] in
            while let strongSelf = self, strongSelf.appleseumAcquiring, !Task.isCancelled {
                await strongSelf.appleseumProgress()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
        defer {
            appleseumAcquiring = false
            poll.cancel()
        }
        do {
            let res = try await post(AppleseumAcquireResult.self, "/cgi-bin/appleseum",
                                     body, timeout: 420)
            appleseumAcquire = res
            await loadAppleseum()
            if res.ok == true {
                Haptics.success()
                return true
            }
            lastError = res.error ?? "не получилось добавить приложение"
            Haptics.error()
            return false
        } catch {
            fail("appleseum_acquire", error)
            Haptics.error()
            return false
        }
    }

    /// Ход текущей операции (CGI пишет его в файл на роутере).
    func appleseumProgress() async {
        do {
            let res = try await post(AppleseumProgress.self, "/cgi-bin/appleseum",
                                     ["action": "acquire_status"], timeout: 15)
            let stage = res.stage ?? ""
            if !stage.isEmpty { appleseumAcquireStage = stage }
            if let percent = res.percent { appleseumAcquirePercent = percent }
        } catch {
            // тихо: прогресс не важнее самой операции
        }
    }

    // MARK: - Файлы

    func loadFiles(path: String) async {
        isLoadingFiles = true
        defer { isLoadingFiles = false }
        do {
            let enc = path.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
            files = try await get(FileListing.self, "/cgi-bin/files?path=\(enc)")
            if files?.ok == false { lastError = files?.error }
        } catch { fail("files", error) }
    }

    @discardableResult
    func deleteFile(_ entry: FileEntry) async -> Bool {
        filesWorking = true
        defer { filesWorking = false }
        do {
            _ = try await post(FileListing.self, "/cgi-bin/files",
                               ["action": "delete", "path": entry.path,
                                "recursive": entry.dir], timeout: 60)
            Haptics.warning()
            return true
        } catch { fail("file_delete", error); return false }
    }

    @discardableResult
    func renameFile(_ entry: FileEntry, to name: String) async -> Bool {
        filesWorking = true
        defer { filesWorking = false }
        do {
            _ = try await post(FileListing.self, "/cgi-bin/files",
                               ["action": "rename", "path": entry.path, "name": name])
            Haptics.success()
            return true
        } catch { fail("file_rename", error); return false }
    }

    @discardableResult
    func makeFolder(in dir: String, name: String) async -> Bool {
        filesWorking = true
        defer { filesWorking = false }
        do {
            _ = try await post(FileListing.self, "/cgi-bin/files",
                               ["action": "mkdir", "path": dir, "name": name])
            Haptics.success()
            return true
        } catch { fail("file_mkdir", error); return false }
    }

    /// Кусочная загрузка: uhttpd принимает тело не больше 64 КБ, поэтому 48 КБ за раз.
    @discardableResult
    func upload(data: Data, directory: String, name: String) async -> Bool {
        filesWorking = true
        uploadProgress = 0
        defer { filesWorking = false; uploadProgress = nil }
        let chunk = 48 * 1024
        var offset = 0
        do {
            while offset < data.count {
                let end = min(offset + chunk, data.count)
                let part = data.subdata(in: offset..<end)
                let final = end >= data.count ? 1 : 0
                let dirEnc = directory.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                let nameEnc = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                let path = "/cgi-bin/files?action=put&path=\(dirEnc)&name=\(nameEnc)&offset=\(offset)&final=\(final)"
                guard let u = url(path) else { throw ToolsError.badURL }
                var req = URLRequest(url: u)
                req.httpMethod = "POST"
                req.timeoutInterval = 40
                req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
                let (respData, resp) = try await session.upload(for: req, from: part)
                if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
                    throw ToolsError.http(http.statusCode, "")
                }
                if let decoded = try? toolsDecoder.decode(FileListing.self, from: respData),
                   decoded.ok == false {
                    throw ToolsError.decoding(decoded.error ?? "кусок не принят")
                }
                offset = end
                uploadProgress = Double(offset) / Double(max(1, data.count))
            }
            Haptics.success()
            message = "Загружено: \(name)"
            return true
        } catch {
            fail("file_upload", error)
            Haptics.error()
            return false
        }
    }

    /// Полка «Недавно добавленные»: свежие файлы Music/Movies по mtime.
    func recentFiles(days: Int = 14, limit: Int = 40) async -> [FileEntry] {
        do {
            let data = try await get(RecentFiles.self,
                                     "/cgi-bin/files?action=recent&days=\(days)&limit=\(limit)")
            return data.entries ?? []
        } catch {
            return []
        }
    }

    func downloadURL(_ entry: FileEntry) -> URL? {
        let enc = entry.path.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        return url("/cgi-bin/files?action=download&path=\(enc)")
    }

    /// Поиск по всей медиатеке SSD (CGI `action=search`).
    func searchMedia(_ query: String, kind: String = "all", limit: Int = 100) async -> [FileEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2 else { return [] }
        let q = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        do {
            let res = try await get(MediaSearchResponse.self,
                                    "/cgi-bin/files?action=search&q=\(q)&kind=\(kind)&limit=\(limit)",
                                    timeout: 20)
            return res.entries ?? []
        } catch {
            fail("files_search", error)
            return []
        }
    }

    // MARK: - ПК

    /// `silent` — фоновый цикл (каждые 30 с): без isLoadingPC и без лишних
    /// перерисовок, если ответ не изменился (v6.17).
    func loadPC(silent: Bool = false) async {
        if !silent { isLoadingPC = true }
        defer { if !silent { isLoadingPC = false } }
        do {
            let res = try await get(PCState.self, "/cgi-bin/pc")
            if pc != res { pc = res }
        }
        catch { fail("pc", error) }
    }

    @discardableResult
    func pcCommand(_ action: String) async -> Bool {
        pcWorking = true
        defer { pcWorking = false }
        do {
            let res = try await post(PCState.self, "/cgi-bin/pc",
                                     ["action": action, "confirm": true])
            if res.ok == false {
                lastError = res.error ?? "команда не ушла"
                Haptics.error()
                return false
            }
            message = res.note ?? "Команда отправлена"
            Haptics.success()
            await loadPC()
            return true
        } catch { fail("pc_cmd", error); Haptics.error(); return false }
    }

    // MARK: - Буфер и ссылки на ПК (v3.3)

    /// Отправить текст в буфер Windows (ПК применит в течение минуты).
    func pcClipboardSet(_ text: String) async -> String? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return "Пустой текст" }
        guard value.count <= 20000 else { return "Слишком длинный текст (до 20 000 символов)" }
        do {
            let res = try await post(PCState.self, "/cgi-bin/pc",
                                     ["action": "clip_set", "text": text, "confirm": true])
            if res.ok == false { return res.error ?? "не ушло" }
            message = "Текст ушёл на ПК"
            Haptics.success()
            return nil
        } catch {
            return NetworkErrorFilter.message(for: error) ?? "нет связи"
        }
    }

    /// Открыть ссылку в браузере на ПК (только http/https).
    func pcOpenURL(_ url: String) async -> String? {
        let value = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.lowercased().hasPrefix("http://") || value.lowercased().hasPrefix("https://") else {
            return "Это не http/https-ссылка"
        }
        do {
            let res = try await post(PCState.self, "/cgi-bin/pc",
                                     ["action": "open_url", "url": value, "confirm": true])
            if res.ok == false { return res.error ?? "не открылось" }
            message = "Ссылка открыта на ПК"
            Haptics.success()
            return nil
        } catch {
            return NetworkErrorFilter.message(for: error) ?? "нет связи"
        }
    }

    /// Забрать текст из буфера Windows: команда уходит агенту, ответ ждём до минуты.
    func pcClipboardFetch(previousId: String? = nil,
                          progress: ((Int) -> Void)? = nil) async -> String? {
        do {
            _ = try await post(PCState.self, "/cgi-bin/pc",
                               ["action": "clip_get", "confirm": true])
        } catch {
            return nil
        }
        for tick in 0..<40 {
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            progress?(tick)
            if let state = try? await get(PCClipState.self, "/cgi-bin/pc?action=clip", timeout: 12),
               let text = state.text, !text.isEmpty {
                if previousId == nil || state.id != previousId {
                    pcClip = state
                    return text
                }
            }
        }
        return nil
    }

    func loadPCClipboard() async {
        if let state = try? await get(PCClipState.self, "/cgi-bin/pc?action=clip", timeout: 12) {
            pcClip = state
        }
    }

    // MARK: - Радар соединений

    func loadConnections() async {
        isLoadingConnections = true
        defer { isLoadingConnections = false }
        do {
            let res = try await get(ConnectionsResponse.self, "/cgi-bin/connections")
            connections = res.connections ?? []
            connTotals = (res.downloadTotal ?? 0, res.uploadTotal ?? 0)
        } catch { fail("connections", error) }
    }

    @discardableResult
    func closeConnection(_ id: String?) async -> Bool {
        do {
            if let id {
                _ = try await post(ConnectionsResponse.self, "/cgi-bin/connections",
                                   ["action": "close", "id": id])
            } else {
                _ = try await post(ConnectionsResponse.self, "/cgi-bin/connections",
                                   ["action": "close_all"])
            }
            Haptics.warning()
            return true
        } catch { fail("conn_close", error); return false }
    }

    // MARK: - Скорость

    func sampleTraffic(keepHistory: Bool = true) async {
        do {
            let sample = try await get(TrafficSample.self, "/cgi-bin/traffic", timeout: 10)
            traffic = sample
            guard keepHistory else { return }
            let point = SpeedPoint(date: Date(), down: sample.downMbps ?? 0,
                                   up: sample.upMbps ?? 0)
            speedSeries.append(point)
            if speedSeries.count > 120 { speedSeries.removeFirst(speedSeries.count - 120) }
        } catch { fail("traffic", error) }
    }

    /// Чистая скорость iPhone ↔ Flint 4: 24 МБ скачивания и 8 МБ отдачи кусками по 48 КБ.
    func testWifiSpeed(megabytes: Int = 24) async {
        isTestingWifi = true
        defer { isTestingWifi = false }
        do {
            var downMbps = 0.0
            if let u = url("/cgi-bin/wifispeed?mb=\(megabytes)") {
                var req = URLRequest(url: u)
                req.timeoutInterval = 90
                let start = Date()
                let (payload, resp) = try await session.data(for: req)
                let seconds = max(0.05, Date().timeIntervalSince(start))
                if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
                    throw ToolsError.http(http.statusCode, "поток не отдался")
                }
                downMbps = Double(payload.count) * 8 / 1_000_000 / seconds
            }
            // отдача: 4 потока по 48 КБ
            let upgradeBytes = 8 * 1024 * 1024
            let chunkSize = 48 * 1024
            let upStart = Date()
            var sent = 0
            while sent < upgradeBytes {
                let group = min(4, max(1, (upgradeBytes - sent) / chunkSize))
                let payload = Data(repeating: 0x5a, count: chunkSize)
                let uploadURL = url("/cgi-bin/wifispeed")
                let upSession = session
                let sentNow = try await withThrowingTaskGroup(of: Int.self) { groupTasks in
                    for _ in 0..<group {
                        groupTasks.addTask {
                            guard let uploadURL else { return 0 }
                            var req = URLRequest(url: uploadURL)
                            req.httpMethod = "POST"
                            req.timeoutInterval = 30
                            let (_, resp) = try await upSession.upload(for: req, from: payload)
                            if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
                                return 0
                            }
                            return chunkSize
                        }
                    }
                    var sum = 0
                    for try await n in groupTasks { sum += n }
                    return sum
                }
                sent += sentNow
                if sentNow == 0 { break }
            }
            let upSeconds = max(0.05, Date().timeIntervalSince(upStart))
            let upMbps = Double(sent) * 8 / 1_000_000 / upSeconds
            wifiSpeed = WifiSpeedResult(downMbps: downMbps, upMbps: upMbps,
                                        at: Date(), megabytes: megabytes)
            Haptics.success()
        } catch {
            fail("wifi_speed", error)
            Haptics.error()
        }
    }

    // MARK: - Тесты

    func testServices() async {
        isTestingServices = true
        defer { isTestingServices = false }
        do {
            let res = try await get(ServicesResponse.self,
                                    "/cgi-bin/netcheck?action=services", timeout: 40)
            services = res.services ?? []
        } catch { fail("services", error) }
    }

    func testLeak() async {
        isTestingLeak = true
        defer { isTestingLeak = false }
        do {
            leak = try await get(LeakResponse.self, "/cgi-bin/netcheck?action=leak",
                                 timeout: 40)
        } catch { fail("leak", error) }
    }

    func scanPorts(ips: [String]? = nil) async {
        isScanningPorts = true
        defer { isScanningPorts = false }
        do {
            var path = "/cgi-bin/ports"
            if let ips, !ips.isEmpty {
                let joined = ips.joined(separator: ",")
                let enc = joined.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                path += "?ips=\(enc)"
            }
            let res = try await get(PortsResponse.self, path, timeout: 60)
            ports = res.hosts ?? []
            if res.ok == false { lastError = res.error }
        } catch { fail("ports", error) }
    }

    // MARK: - Температура, бэкапы, пресеты, события

    func loadTempHistory(sample: Bool = false) async {
        do {
            let path = sample ? "/cgi-bin/temphist?action=sample" : "/cgi-bin/temphist"
            let res = try await get(TempHistory.self, path)
            tempPoints = res.points ?? []
        } catch { fail("temphist", error) }
    }

    func loadBackups() async {
        do {
            let res = try await get(BackupList.self, "/cgi-bin/backup")
            backups = res.backups ?? []
        } catch { fail("backups", error) }
    }

    @discardableResult
    func createBackup() async -> Bool {
        isBackingUp = true
        defer { isBackingUp = false }
        do {
            let res = try await post(BackupList.self, "/cgi-bin/backup",
                                     ["action": "create"], timeout: 120)
            await loadBackups()
            if res.ok == false {
                lastError = res.error ?? "не собрался"
                return false
            }
            message = "Бэкап: \(res.sizeText ?? "")"
            Haptics.success()
            return true
        } catch { fail("backup", error); return false }
    }

    @discardableResult
    func deleteBackup(_ item: BackupItem) async -> Bool {
        do {
            _ = try await post(BackupList.self, "/cgi-bin/backup",
                               ["action": "delete", "name": item.name])
            await loadBackups()
            Haptics.warning()
            return true
        } catch { fail("backup_delete", error); return false }
    }

    func loadPresets() async {
        do { presetState = try await get(PresetState.self, "/cgi-bin/presets") }
        catch { fail("presets", error) }
    }

    @discardableResult
    func applyPreset(_ id: String) async -> Bool {
        presetRunning = id
        presetSteps = []
        defer { presetRunning = nil }
        do {
            let res = try await post(PresetResult.self, "/cgi-bin/presets",
                                     ["action": id], timeout: 120)
            presetSteps = res.steps ?? []
            await loadPresets()
            if res.ok == true { Haptics.success() } else { Haptics.warning() }
            return res.ok == true
        } catch { fail("preset", error); Haptics.error(); return false }
    }

    @Published var eventsHasMore = false
    @Published var eventsLoadingMore = false

    /// v5.2.7: лента с фильтрами и пагинацией. Сервер (`/cgi-bin/events`)
    /// сам отбирает по категории, периоду, дате и поиску, а `before_ts`
    /// отдаёт следующую страницу — так телефон не тянет 90 дней сразу.
    func loadEvents(limit: Int = 120, kind: String = "all", q: String = "",
                    days: Int = 0, date: String = "", beforeTs: Int? = nil,
                    append: Bool = false) async {
        if append { eventsLoadingMore = true } else { isLoadingEvents = true }
        defer {
            if append { eventsLoadingMore = false } else { isLoadingEvents = false }
        }
        var parts = ["limit=\(limit)", "kind=\(kind)"]
        let needle = q.trimmingCharacters(in: .whitespacesAndNewlines)
        if !needle.isEmpty,
           let escaped = needle.addingPercentEncoding(withAllowedCharacters: .alphanumerics) {
            parts.append("q=\(escaped)")
        }
        if days > 0 { parts.append("days=\(days)") }
        if !date.isEmpty { parts.append("date=\(date)") }
        if let beforeTs, beforeTs > 0 { parts.append("before_ts=\(beforeTs)") }
        do {
            let res = try await get(EventsResponse.self,
                                    "/cgi-bin/events?" + parts.joined(separator: "&"))
            let fresh = res.events ?? []
            if append {
                let known = Set(events.map(\.id))
                events.append(contentsOf: fresh.filter { !known.contains($0.id) })
            } else {
                events = fresh
            }
            eventsHasMore = res.hasMore ?? false
        } catch { fail("events", error) }
    }

    func clearEvents() async {
        do {
            _ = try await post(EventsResponse.self, "/cgi-bin/events", ["action": "clear"])
            events = []
            eventsHasMore = false
        } catch { fail("events_clear", error) }
    }

    // MARK: - SQM (приоритет трафика)

    @Published var sqm: SQMState?

    func loadSQM() async {
        do { sqm = try await get(SQMState.self, "/cgi-bin/sqm") }
        catch { fail("sqm", error) }
    }

    @discardableResult
    func setSQM(on: Bool, down: Int = 200) async -> Bool {
        do {
            let res = try await post(SQMState.self, "/cgi-bin/sqm",
                                     on ? ["action": "on", "down": down]
                                        : ["action": "off"], timeout: 40)
            await loadSQM()
            if res.ok == false {
                lastError = res.error ?? "не применилось"
                Haptics.error()
                return false
            }
            message = on ? "Приоритет трафика включён" : "Приоритет трафика выключен"
            Haptics.success()
            return true
        } catch { fail("sqm_set", error); Haptics.error(); return false }
    }

    // MARK: - Логи ошибок

    func fetchRemoteErrorLog() async -> [String] {
        do {
            let res = try await get(ErrorLogLines.self, "/cgi-bin/log_error")
            return res.lines ?? []
        } catch {
            lastError = NetworkErrorFilter.message(for: error)
            return []
        }
    }

    @discardableResult
    func pushErrorLog(_ entries: [[String: Any]]) async -> Int {
        guard !entries.isEmpty else { return 0 }
        do {
            let res = try await post(ErrorLogLines.self, "/cgi-bin/log_error",
                                     ["entries": entries], timeout: 40)
            return res.written ?? 0
        } catch {
            lastError = NetworkErrorFilter.message(for: error)
            return 0
        }
    }

    // MARK: - SSH-ключ на роутере

    struct SimpleResult: Decodable {
        var ok: Bool?
        var error: String?
        var note: String?
    }

    /// Дописывает публичный ключ в /root/.ssh/authorized_keys на роутере.
    func installSSHKey(_ key: String) async -> Bool {
        do {
            let res = try await post(SimpleResult.self, "/cgi-bin/sshkey", ["key": key])
            if res.ok == true {
                message = "Ключ на роутере"
                Haptics.success()
                return true
            }
            lastError = res.error ?? "ключ не добавился"
            Haptics.error()
            return false
        } catch {
            fail("sshkey", error)
            Haptics.error()
            return false
        }
    }

    // MARK: - Проверка обновлений

    struct UpdateCheck {
        var installed: String
        var latest: String?
        var latestBuild: String?
        var note: String?
        var isNewer: Bool
        var error: String?
    }

    func checkUpdates() async -> UpdateCheck {
        let installedVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
        _ = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
        do {
            let data = try await send("/apps.json", timeout: 15)
            let manifest = try toolsDecoder.decode(RepoManifest.self, from: data)
            let app = manifest.apps?.first { ($0.bundleIdentifier ?? "") == "com.fibeo.aghmanager" }
                ?? manifest.apps?.first
            guard let app, let latest = app.version, !latest.isEmpty else {
                return UpdateCheck(installed: installedVersion, latest: nil,
                                   note: nil, isNewer: false,
                                   error: "в источнике нет записи о приложении")
            }
            let newer = latest.compare(installedVersion, options: .numeric) == .orderedDescending
            return UpdateCheck(installed: installedVersion, latest: latest,
                               latestBuild: nil,
                               note: app.versionDescription, isNewer: newer,
                               error: nil)
        } catch {
            ErrorLogStore.shared.add(where_: "update_check", message: error.localizedDescription)
            return UpdateCheck(installed: installedVersion, latest: nil, note: nil,
                               isNewer: false,
                               error: NetworkErrorFilter.message(for: error) ?? "нет связи")
        }
    }

    // MARK: - v4.2.0: здоровье роутера (CPU, SSD, LED)

    @Published var routerHealth: RouterHealth?
    @Published var isLoadingHealth = false
    @Published var ledBusy = false

    func loadRouterHealth() async {
        isLoadingHealth = true
        defer { isLoadingHealth = false }
        do {
            let res = try await get(RouterHealth.self, "/cgi-bin/router_health", timeout: 12)
            if res.ok == false, res.hasAnySensor == false {
                lastError = res.error ?? "датчики не ответили"
                return
            }
            routerHealth = res
            lastError = nil
        } catch {
            // Датчики — не повод для красного баннера на каждом круге:
            // молча показываем «—», ошибку только в журнал.
            ErrorLogStore.shared.add(where_: "router_health",
                                     message: NetworkErrorFilter.quietMessage(for: error) ?? "нет ответа")
            RouteManager.shared.noteFailure()
        }
    }

    /// Включает и выключает индикаторы на корпусе Flint 4.
    @discardableResult
    func setRouterLED(_ on: Bool) async -> String? {
        ledBusy = true
        defer { ledBusy = false }
        do {
            let res = try await post(RouterHealth.self, "/cgi-bin/router_health",
                                     ["led": on], timeout: 20)
            if res.ok == false {
                let text = res.error ?? "LED не переключился"
                lastError = text
                Haptics.error()
                return text
            }
            if routerHealth == nil { routerHealth = RouterHealth() }
            routerHealth?.ledEnabled = res.ledEnabled ?? on
            message = on ? "Индикаторы включены" : "Индикаторы выключены"
            Haptics.success()
            return nil
        } catch {
            let text = NetworkErrorFilter.quietMessage(for: error) ?? "LED не переключился"
            lastError = text
            ErrorLogStore.shared.add(where_: "router_led", message: text)
            Haptics.error()
            return text
        }
    }

    // MARK: - v4.2.0: аварийный рестарт служб ПК

    @Published var pcRescue: PCRescue?
    @Published var rescueWorking: String?

    func loadPCRescue() async {
        do {
            pcRescue = try await get(PCRescue.self, "/cgi-bin/pc_rescue", timeout: 20)
        } catch {
            ErrorLogStore.shared.add(where_: "pc_rescue",
                                     message: NetworkErrorFilter.quietMessage(for: error) ?? "нет ответа")
        }
    }

    /// `restart_vnc` или `restart_bridge`. Пока идёт — статус показывается
    /// как «перезапускается», потом блок перечитывает реальное состояние.
    // MARK: - v4.2.1: рубильник доступа агентов к ПК

    @Published var agentAccess: AgentKillSwitchState?
    /// Что сейчас переключается: `pickle`, `muse` или `all`.
    @Published var agentAccessWorking: String?
    @Published var isLoadingAgentAccess = false

    func loadAgentKillSwitch() async {
        isLoadingAgentAccess = true
        defer { isLoadingAgentAccess = false }
        do {
            let res = try await get(AgentKillSwitchState.self, "/cgi-bin/agent_killswitch",
                                    timeout: 25)
            if res.ok == false {
                lastError = res.error ?? "рубильник не ответил"
                return
            }
            agentAccess = res
        } catch {
            // Рубильник — страховка, а не основной экран: молча показываем
            // «нет данных», ошибку кладём в журнал.
            ErrorLogStore.shared.add(where_: "agent_killswitch",
                                     message: NetworkErrorFilter.quietMessage(for: error) ?? "нет ответа")
        }
    }

    /// `target`: `pickle`, `muse` или `all`. Пока запрос идёт, `agentAccessWorking`
    /// держит назначение, чтобы тумблеры и кнопка не принимали второй тап.
    @discardableResult
    func setAgentAccess(target: String, enabled: Bool) async -> String? {
        agentAccessWorking = target
        defer { agentAccessWorking = nil }
        do {
            // Роутер ходит на ПК по SSH, а на ПК агент ждёт до 45 с —
            // поэтому запас по времени больше, чем у обычных CGI.
            let res = try await post(AgentKillSwitchState.self, "/cgi-bin/agent_killswitch",
                                     ["target": target, "enabled": enabled], timeout: 70)
            if res.ok == false {
                let text = res.error ?? "не удалось переключить доступ"
                lastError = text
                Haptics.error()
                await loadAgentKillSwitch()
                return text
            }
            agentAccess = res
            message = AgentKillSwitchState.message(target: target, enabled: enabled)
            Haptics.success()
            return nil
        } catch {
            let text = NetworkErrorFilter.quietMessage(for: error) ?? "не удалось переключить доступ"
            lastError = text
            ErrorLogStore.shared.add(where_: "agent_killswitch_action", message: text)
            Haptics.error()
            return text
        }
    }

    @discardableResult
    func restartPCRescue(_ action: String) async -> String? {
        rescueWorking = action
        defer { rescueWorking = nil }
        do {
            let res = try await post(PCRescue.self, "/cgi-bin/pc_rescue",
                                     ["action": action], timeout: 45)
            if res.ok == false {
                let text = res.error ?? "не удалось перезапустить"
                lastError = text
                Haptics.error()
                await loadPCRescue()
                return text
            }
            let name = action == "restart_vnc" ? "UltraVNC" : "PickleBridge"
            message = "\(name): \(PCRescue.title(res.status))"
            Haptics.success()
            // Даём службе секунду встать и показываем честный статус.
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            await loadPCRescue()
            return nil
        } catch {
            let text = NetworkErrorFilter.quietMessage(for: error) ?? "не удалось перезапустить"
            lastError = text
            ErrorLogStore.shared.add(where_: "pc_rescue_action", message: text)
            Haptics.error()
            return text
        }
    }

    // MARK: - v6.3: Локатор (`/cgi-bin/locator`)
    //
    // CGI-мост на `:8089` проксирует запросы в сервер Локатора на роутере
    // (`127.0.0.1:8099`) и сам подставляет админ-токен — в приложении его нет.
    //   GET  /cgi-bin/locator?path=/api/state
    //   POST /cgi-bin/locator  {"path": "/api/members", "body": {…}}
    //   POST /cgi-bin/locator  {"path": "/api/members/2", "method": "DELETE"}

    /// Путь сервера уходит в параметр `path` CGI: `?` и `=` внутри него обязаны
    /// быть закодированы, иначе CGI разберёт их как свои параметры.
    func locatorQuote(_ raw: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~/")
        return raw.addingPercentEncoding(withAllowedCharacters: allowed) ?? raw
    }

    func locatorGet<T: Decodable>(_ type: T.Type, _ path: String,
                                  timeout: TimeInterval = 25) async throws -> T {
        let raw = try await send("/cgi-bin/locator?path=" + locatorQuote(path), timeout: timeout)
        do { return try toolsDecoder.decode(T.self, from: raw) }
        catch { throw ToolsError.decoding(String(describing: error).prefix(120).description) }
    }

    func locatorCall<T: Decodable>(_ type: T.Type, _ path: String,
                                   method: String = "POST",
                                   body: [String: Any]? = nil,
                                   timeout: TimeInterval = 30) async throws -> T {
        var payload: [String: Any] = ["path": path, "method": method]
        if let body { payload["body"] = body }
        let raw = try await send("/cgi-bin/locator", method: "POST", body: payload, timeout: timeout)
        do { return try toolsDecoder.decode(T.self, from: raw) }
        catch { throw ToolsError.decoding(String(describing: error).prefix(120).description) }
    }

    /// Всё состояние круга одним запросом. `historyHours > 0` — сразу с треком.
    func fetchLocatorState(historyHours: Int = 24) async {
        if isLoadingLocator { return }
        isLoadingLocator = true
        defer { isLoadingLocator = false }
        let path = historyHours > 0 ? "/api/state?history=1" : "/api/state"
        do {
            let res = try await locatorGet(LocatorState.self, path)
            guard res.ok != false else {
                locatorError = "Локатор на роутере вернул ошибку"
                return
            }
            locatorState = res
            locatorError = nil
            if let rows = res.messages, !rows.isEmpty { locatorMessages = rows }
        } catch {
            fail("locator_state", error)
            locatorError = NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription
        }
    }

    /// Ленты круга: новые сверху (так их отдаёт сервер).
    func fetchLocatorMessages(limit: Int = 60) async {
        do {
            let res = try await locatorGet(LocatorMessagesResponse.self, "/api/messages?limit=\(limit)")
            if let rows = res.messages { locatorMessages = rows }
        } catch {
            fail("locator_messages", error)
        }
    }

    /// Трек участника за N часов — для полилинии на карте.
    @discardableResult
    func fetchLocatorHistory(memberId: Int, hours: Int = 24) async -> [LocatorPoint] {
        do {
            let res = try await locatorGet(LocatorHistoryResponse.self,
                                           "/api/members/\(memberId)/history?hours=\(hours)")
            let points = res.points ?? []
            locatorHistory[memberId] = points
            return points
        } catch {
            fail("locator_history", error)
            return []
        }
    }

    @discardableResult
    func createLocatorMember(name: String, emoji: String = "🙂", tid: String = "",
                             color: String? = nil, barkKey: String = "") async -> LocatorMemberCreated? {
        locatorWorking = true
        defer { locatorWorking = false }
        var body: [String: Any] = ["name": name, "avatar_emoji": emoji]
        let cleanTID = tid.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !cleanTID.isEmpty { body["tid"] = cleanTID }
        if let color, !color.isEmpty { body["color"] = color }
        let key = barkKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty { body["bark_key"] = key }
        do {
            let res = try await locatorCall(LocatorMemberCreated.self, "/api/members", body: body)
            guard res.ok != false else {
                lastError = res.error ?? "не удалось добавить участника"
                Haptics.error()
                return nil
            }
            locatorCreated = res
            Haptics.success()
            await fetchLocatorState()
            return res
        } catch {
            fail("locator_member_create", error)
            Haptics.error()
            return nil
        }
    }

    @discardableResult
    func deleteLocatorMember(id: Int) async -> Bool {
        locatorWorking = true
        defer { locatorWorking = false }
        do {
            let res = try await locatorCall(LocatorAck.self, "/api/members/\(id)", method: "DELETE")
            guard res.ok != false else {
                lastError = res.error ?? "не удалось удалить участника"
                Haptics.error()
                return false
            }
            locatorHistory[id] = nil
            Haptics.success()
            await fetchLocatorState()
            return true
        } catch {
            fail("locator_member_delete", error)
            Haptics.error()
            return false
        }
    }

    /// Новый токен участника: старый конфиг OwnTracks (и его QR) на телефоне умирает.
    @discardableResult
    func rotateLocatorToken(id: Int) async -> LocatorMemberCreated? {
        locatorWorking = true
        defer { locatorWorking = false }
        do {
            let res = try await locatorCall(LocatorMemberCreated.self, "/api/members/\(id)/rotate")
            guard res.ok != false else {
                lastError = res.error ?? "не удалось перевыпустить токен"
                Haptics.error()
                return nil
            }
            locatorCreated = res
            Haptics.success()
            return res
        } catch {
            fail("locator_rotate", error)
            Haptics.error()
            return nil
        }
    }

    @discardableResult
    func createLocatorPlace(name: String, lat: Double, lon: Double, radiusM: Int = 150,
                            icon: String = "📍", isPrivacyZone: Bool = false) async -> Bool {
        locatorWorking = true
        defer { locatorWorking = false }
        var body: [String: Any] = ["name": name, "lat": lat, "lon": lon,
                                   "radius_m": radiusM, "icon": icon]
        if isPrivacyZone { body["is_privacy_zone"] = true }
        do {
            let res = try await locatorCall(LocatorPlaceCreated.self, "/api/places", body: body)
            guard res.ok != false else {
                lastError = res.error ?? "не удалось добавить место"
                Haptics.error()
                return false
            }
            locatorInfo = "Место «\(res.place?.title ?? name)» добавлено"
            Haptics.success()
            await fetchLocatorState()
            return true
        } catch {
            fail("locator_place_create", error)
            Haptics.error()
            return false
        }
    }

    @discardableResult
    func deleteLocatorPlace(id: Int) async -> Bool {
        locatorWorking = true
        defer { locatorWorking = false }
        do {
            let res = try await locatorCall(LocatorAck.self, "/api/places/\(id)", method: "DELETE")
            guard res.ok != false else {
                lastError = res.error ?? "не удалось удалить место"
                Haptics.error()
                return false
            }
            Haptics.success()
            await fetchLocatorState()
            return true
        } catch {
            fail("locator_place_delete", error)
            Haptics.error()
            return false
        }
    }

    /// v6.4: правка участника — имя, эмодзи, цвет, TID и Bark-ключ.
    /// `barkKey == nil` — ключ не трогаем, `""` — очистить.
    @discardableResult
    func updateLocatorMember(id: Int, name: String, emoji: String,
                             color: String, tid: String,
                             barkKey: String? = nil) async -> Bool {
        locatorWorking = true
        defer { locatorWorking = false }
        var body: [String: Any] = [
            "name": name.trimmingCharacters(in: .whitespacesAndNewlines),
            "avatar_emoji": emoji,
            "color": color,
            "tid": tid.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
        ]
        if let barkKey {
            body["bark_key"] = barkKey.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        do {
            let res = try await locatorCall(LocatorMemberCreated.self,
                                           "/api/members/\(id)", method: "POST", body: body)
            guard res.ok != false else {
                lastError = res.error ?? "не удалось сохранить участника"
                Haptics.error()
                return false
            }
            locatorInfo = "Профиль обновлён"
            Haptics.success()
            await fetchLocatorState(historyHours: 0)
            return true
        } catch {
            fail("locator_member_update", error)
            Haptics.error()
            return false
        }
    }

    /// Подписка на события: без `id` — новая, с `id` — правка существующей
    /// (меняются только те поля, что пришли: `onEnter`, `onExit`, `enabled`, тихие часы).
    @discardableResult
    func setLocatorSubscription(id: Int? = nil, targetMemberId: Int, placeId: Int? = nil,
                                onEnter: Bool = true, onExit: Bool = true,
                                quietStartMin: Int? = nil, quietEndMin: Int? = nil,
                                enabled: Bool = true,
                                onMoveStart: Bool? = nil, onStop: Bool? = nil,
                                onSpeedOver: Bool? = nil, speedLimitKmh: Int? = nil,
                                onNewPlace: Bool? = nil,
                                onLowBatteryAway: Bool? = nil) async -> Bool {
        locatorWorking = true
        defer { locatorWorking = false }
        var body: [String: Any] = [
            "target_member_id": targetMemberId,
            "on_enter": onEnter,
            "on_exit": onExit,
            "enabled": enabled,
        ]
        if let placeId { body["place_id"] = placeId }
        if let quietStartMin { body["quiet_start_min"] = quietStartMin }
        if let quietEndMin { body["quiet_end_min"] = quietEndMin }
        // v6.4: триггеры помимо геозон — отправляем только то, что пришло,
        // чтобы переключатель в списке не сбрасывал остальные галочки.
        if let onMoveStart { body["on_move_start"] = onMoveStart }
        if let onStop { body["on_stop"] = onStop }
        if let onSpeedOver { body["on_speed_over"] = onSpeedOver }
        if let speedLimitKmh { body["speed_limit_kmh"] = speedLimitKmh }
        if let onNewPlace { body["on_new_place"] = onNewPlace }
        if let onLowBatteryAway { body["on_low_battery_away"] = onLowBatteryAway }
        let path = id.map { "/api/subscriptions/\($0)" } ?? "/api/subscriptions"
        do {
            let res = try await locatorCall(LocatorAck.self, path, body: body)
            guard res.ok != false else {
                lastError = res.error ?? "не удалось сохранить подписку"
                Haptics.error()
                return false
            }
            Haptics.success()
            await fetchLocatorState()
            return true
        } catch {
            fail("locator_subscription", error)
            Haptics.error()
            return false
        }
    }

    @discardableResult
    func deleteLocatorSubscription(id: Int) async -> Bool {
        locatorWorking = true
        defer { locatorWorking = false }
        do {
            let res = try await locatorCall(LocatorAck.self, "/api/subscriptions/\(id)", method: "DELETE")
            guard res.ok != false else {
                lastError = res.error ?? "не удалось удалить подписку"
                Haptics.error()
                return false
            }
            Haptics.success()
            await fetchLocatorState()
            return true
        } catch {
            fail("locator_subscription_delete", error)
            Haptics.error()
            return false
        }
    }

    /// Временная ссылка для друзей: `ttlSeconds` 1 ч / 24 ч / 7 дней.
    @discardableResult
    func createLocatorShare(memberId: Int, ttlSeconds: Int = 3600) async -> LocatorShareLink? {
        locatorWorking = true
        defer { locatorWorking = false }
        let hours = max(0.02, Double(ttlSeconds) / 3600.0)
        let body: [String: Any] = ["member_id": memberId, "hours": hours]
        do {
            let res = try await locatorCall(LocatorShareCreated.self, "/api/share", body: body)
            guard res.ok != false, let share = res.share else {
                lastError = res.error ?? "не удалось создать ссылку"
                Haptics.error()
                return nil
            }
            // Адрес сервера для ссылок не зашит в код: берём его из ответа и
            // запоминаем, чтобы собрать ссылки из прошлых сессий.
            if let url = share.url, let cut = url.range(of: "/share/") {
                UserDefaults.standard.set(String(url[url.startIndex..<cut.lowerBound]),
                                          forKey: "v63_locator_share_base")
            }
            Haptics.success()
            await fetchLocatorState(historyHours: 0)
            return share
        } catch {
            fail("locator_share", error)
            Haptics.error()
            return nil
        }
    }

    /// Полная ссылка для друзей: из ответа сервера, а для ссылок из прошлых
    /// сессий — из запомненного адреса. Если адреса ещё нет (только поставили),
    /// `nil`: создание новой ссылки заодно его и запомнит.
    func locatorShareURL(_ link: LocatorShareLink) -> String? {
        if let url = link.url, !url.isEmpty { return url }
        let base = UserDefaults.standard.string(forKey: "v63_locator_share_base") ?? ""
        guard !base.isEmpty else { return nil }
        return base + "/share/" + link.token
    }

    /// `id` — сам токен ссылки (сервер отзывает по нему).
    @discardableResult
    func revokeLocatorShare(id: String) async -> Bool {
        locatorWorking = true
        defer { locatorWorking = false }
        do {
            let res = try await locatorCall(LocatorAck.self, "/api/share/\(id)", method: "DELETE")
            guard res.ok != false else {
                lastError = res.error ?? "не удалось отозвать ссылку"
                Haptics.error()
                return false
            }
            Haptics.success()
            await fetchLocatorState(historyHours: 0)
            return true
        } catch {
            fail("locator_share_revoke", error)
            Haptics.error()
            return false
        }
    }

    @discardableResult
    func sendLocatorCheckin(memberId: Int, note: String? = nil) async -> LocatorPushResult? {
        await locatorSignal(memberId: memberId, note: note, sos: false)
    }

    @discardableResult
    func sendLocatorSOS(memberId: Int, note: String? = nil) async -> LocatorPushResult? {
        await locatorSignal(memberId: memberId, note: note, sos: true)
    }

    /// «Я в порядке» и «SOS»: админ-запрос за выбранного участника (CGI уже
    /// подставляет админ-токен), SOS уходит критичным пушем с пробитием «Не беспокоить».
    private func locatorSignal(memberId: Int, note: String?, sos: Bool) async -> LocatorPushResult? {
        locatorWorking = true
        defer { locatorWorking = false }
        var body: [String: Any] = ["member_id": memberId]
        let text = (note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { body["message"] = text }
        if sos { body["level"] = "critical" }
        do {
            let res = try await locatorCall(LocatorPushResult.self,
                                           sos ? "/api/sos" : "/api/checkin",
                                           body: body, timeout: 40)
            guard res.ok != false else {
                lastError = res.error ?? "не удалось отправить"
                Haptics.error()
                return nil
            }
            locatorLastPush = res
            Haptics.success()
            return res
        } catch {
            fail(sos ? "locator_sos" : "locator_checkin", error)
            Haptics.error()
            return nil
        }
    }

    @discardableResult
    func sendLocatorMessage(memberId: Int, text: String, recipientId: Int? = nil) async -> LocatorMessage? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        var body: [String: Any] = ["sender_id": memberId, "text": clean]
        if let recipientId { body["recipient_id"] = recipientId }
        do {
            let res = try await locatorCall(LocatorMessageCreated.self, "/api/messages", body: body)
            guard res.ok != false, let message = res.message else {
                lastError = res.error ?? "сообщение не ушло"
                Haptics.error()
                return nil
            }
            locatorMessages.insert(message, at: 0)
            Haptics.success()
            return message
        } catch {
            fail("locator_message", error)
            Haptics.error()
            return nil
        }
    }

    /// Защита от глушилок GPS: `gps_filter_enabled` (1 — включена).
    @discardableResult
    func setLocatorGpsFilter(_ enabled: Bool) async -> Bool {
        await setLocatorSettings(["gps_filter_enabled": enabled ? 1 : 0])
    }

    /// Настройки сервера: порог низкого заряда (`low_battery_pct`, 0 — выключить)
    /// и повторы «нет связи» (`offline_repeat_hours`).
    @discardableResult
    func setLocatorSettings(_ body: [String: Any]) async -> Bool {
        do {
            let res = try await locatorCall(LocatorAck.self, "/api/settings", body: body)
            guard res.ok != false else {
                lastError = res.error ?? "настройка не применилась"
                Haptics.error()
                return false
            }
            Haptics.success()
            return true
        } catch {
            fail("locator_settings", error)
            Haptics.error()
            return false
        }
    }

    // MARK: - v6.5: Локатор — включение/выключение службы на роутере

    @Published var locatorService: LocatorServiceState?
    @Published var locatorServiceWorking = false

    /// Включена ли служба `locator` на Flint 4 (без обращения к её API).
    func loadLocatorService() async {
        do {
            let res = try await get(LocatorServiceState.self, "/cgi-bin/locator?action=service",
                                    timeout: 15)
            locatorService = res
            if res.running == false {
                // Служба выключена: состояние круга больше не актуально.
                locatorState = nil
                locatorMessages = []
                locatorHistory = [:]
            }
        } catch {
            // Молча: экран Локатора покажет состояние «нет связи».
        }
    }

    /// Полное включение/отключение Локатора (`/etc/init.d/locator start|stop`).
    @discardableResult
    func setLocatorService(on: Bool) async -> Bool {
        locatorServiceWorking = true
        defer { locatorServiceWorking = false }
        do {
            let res = try await post(LocatorServiceState.self, "/cgi-bin/locator",
                                     ["action": "service", "run": on], timeout: 90)
            locatorService = res
            guard res.ok != false, (res.running ?? false) == on else {
                lastError = res.error ?? (on ? "Локатор не включился" : "Локатор не выключился")
                Haptics.error()
                return false
            }
            if !on {
                locatorState = nil
                locatorMessages = []
                locatorHistory = [:]
            }
            Haptics.success()
            return true
        } catch {
            fail("locator_service", error)
            Haptics.error()
            return false
        }
    }

    // MARK: - v6.5: общий доступ к SSD — ссылки на файлы и SFTPGo

    @Published var fileLinks: [FileShareLink] = []
    @Published var fileLinksHost = ""
    @Published var isLoadingLinks = false
    @Published var linksWorking = false

    @Published var sftpgo: SftpgoState?
    @Published var isLoadingSftpgo = false
    @Published var sftpgoWorking = false

    /// Все созданные ссылки на файлы SSD (`/cgi-bin/links?action=list`).
    func loadFileLinks() async {
        isLoadingLinks = true
        defer { isLoadingLinks = false }
        do {
            let res = try await get(FileShareLinks.self, "/cgi-bin/links?action=list", timeout: 20)
            fileLinks = res.links ?? []
            fileLinksHost = res.host ?? fileLinksHost
            if res.ok == false { lastError = res.error }
        } catch { fail("links", error) }
    }

    /// Новая ссылка на файл: `days` (1–30) и лимит скачиваний.
    @discardableResult
    func createFileLink(path: String, days: Int, downloads: Int, name: String?) async -> FileShareLinks? {
        linksWorking = true
        defer { linksWorking = false }
        var body: [String: Any] = ["action": "create", "path": path, "days": days,
                                   "downloads": downloads]
        if let name, !name.isEmpty { body["name"] = name }
        do {
            let res = try await post(FileShareLinks.self, "/cgi-bin/links", body, timeout: 45)
            guard res.ok != false, (res.token ?? "").isEmpty == false else {
                lastError = res.error ?? "ссылка не создалась"
                Haptics.error()
                return nil
            }
            Haptics.success()
            await loadFileLinks()
            return res
        } catch {
            fail("links_create", error)
            Haptics.error()
            return nil
        }
    }

    @discardableResult
    func deleteFileLink(token: String) async -> Bool {
        linksWorking = true
        defer { linksWorking = false }
        do {
            let res = try await post(SharingActionReply.self, "/cgi-bin/links",
                                     ["action": "delete", "token": token], timeout: 25)
            guard res.ok != false else {
                lastError = res.error ?? "ссылка не удалилась"
                Haptics.error()
                return false
            }
            fileLinks.removeAll { $0.token == token }
            Haptics.success()
            return true
        } catch {
            fail("links_delete", error)
            Haptics.error()
            return false
        }
    }

    /// SFTPGo: служба, пользователи и ссылки на папки (`/cgi-bin/sftpgo`).
    func loadSftpgo() async {
        isLoadingSftpgo = true
        defer { isLoadingSftpgo = false }
        do {
            sftpgo = try await get(SftpgoState.self, "/cgi-bin/sftpgo", timeout: 40)
            if sftpgo?.ok == false { lastError = sftpgo?.error }
        } catch { fail("sftpgo", error) }
    }

    @discardableResult
    func sftpgoService(on: Bool) async -> Bool {
        sftpgoWorking = true
        defer { sftpgoWorking = false }
        do {
            let res = try await post(SftpgoState.self, "/cgi-bin/sftpgo",
                                     ["action": on ? "start" : "stop"], timeout: 60)
            sftpgo = res
            Haptics.success()
            return res.ok != false
        } catch {
            fail("sftpgo_service", error)
            Haptics.error()
            return false
        }
    }

    @discardableResult
    func sftpgoCreateUser(name: String, path: String, write: Bool, days: Int,
                          password: String?) async -> SftpgoState? {
        sftpgoWorking = true
        defer { sftpgoWorking = false }
        var body: [String: Any] = ["action": "user_create", "name": name, "path": path,
                                   "perm": write ? "rw" : "ro", "days": days]
        if let password, !password.isEmpty { body["password"] = password }
        do {
            let res = try await post(SftpgoState.self, "/cgi-bin/sftpgo", body, timeout: 90)
            guard res.ok != false else {
                lastError = res.error ?? "пользователь не создался"
                Haptics.error()
                return nil
            }
            Haptics.success()
            await loadSftpgo()
            return res
        } catch {
            fail("sftpgo_user", error)
            Haptics.error()
            return nil
        }
    }

    @discardableResult
    func sftpgoDeleteUser(name: String) async -> Bool {
        sftpgoWorking = true
        defer { sftpgoWorking = false }
        do {
            let res = try await post(SharingActionReply.self, "/cgi-bin/sftpgo",
                                     ["action": "user_delete", "name": name], timeout: 40)
            guard res.ok != false else {
                lastError = res.error ?? "пользователь не удалился"
                Haptics.error()
                return false
            }
            await loadSftpgo()
            Haptics.success()
            return true
        } catch {
            fail("sftpgo_user_delete", error)
            Haptics.error()
            return false
        }
    }

    @discardableResult
    func sftpgoCreateShare(user: String, path: String, days: Int, downloads: Int,
                           password: String?) async -> SftpgoState? {
        sftpgoWorking = true
        defer { sftpgoWorking = false }
        var body: [String: Any] = ["action": "share_create", "user": user, "path": path,
                                   "days": days, "max_downloads": downloads]
        if let password, !password.isEmpty { body["password"] = password }
        do {
            let res = try await post(SftpgoState.self, "/cgi-bin/sftpgo", body, timeout: 90)
            guard res.ok != false else {
                lastError = res.error ?? "ссылка на папку не создалась"
                Haptics.error()
                return nil
            }
            Haptics.success()
            await loadSftpgo()
            return res
        } catch {
            fail("sftpgo_share", error)
            Haptics.error()
            return nil
        }
    }

    @discardableResult
    func sftpgoDeleteShare(id: String) async -> Bool {
        sftpgoWorking = true
        defer { sftpgoWorking = false }
        do {
            let res = try await post(SharingActionReply.self, "/cgi-bin/sftpgo",
                                     ["action": "share_delete", "id": id], timeout: 40)
            guard res.ok != false else {
                lastError = res.error ?? "ссылка не удалилась"
                Haptics.error()
                return false
            }
            await loadSftpgo()
            Haptics.success()
            return true
        } catch {
            fail("sftpgo_share_delete", error)
            Haptics.error()
            return false
        }
    }

    // MARK: - v6.6: тест скорости DoH (`/cgi-bin/doh_bench`)

    @Published var dohServers: [DohBenchServer] = []
    @Published var dohTestedAt: Date?
    @Published var dohElapsedMs: Double?
    @Published var dohProxy: String?
    @Published var isLoadingDohList = false
    @Published var isRunningDohTest = false
    @Published var isApplyingDoh = false
    @Published var dohError: String?
    @Published var dohMessage: String?
    @Published var dohLastApply: DohApplyResponse?

    /// Быстрый список DoH-серверов и их статус `enabled` в OpenClash (без замера).
    @discardableResult
    func loadDohList() async -> Bool {
        isLoadingDohList = true
        defer { isLoadingDohList = false }
        do {
            let res = try await get(DohBenchResponse.self, "/cgi-bin/doh_bench?action=list",
                                    timeout: 15)
            guard res.ok != false else {
                dohError = res.error ?? "список DoH не пришёл"
                return false
            }
            let incoming = res.servers ?? []
            if dohServers.isEmpty || dohTestedAt == nil {
                dohServers = incoming
            } else {
                // Результаты замера сохраняем, обновляем только состояние UCI.
                var byID = Dictionary(uniqueKeysWithValues: dohServers.map { ($0.id, $0) })
                var merged: [DohBenchServer] = []
                for fresh in incoming {
                    if var old = byID.removeValue(forKey: fresh.id) {
                        old.name = fresh.name
                        old.url = fresh.url
                        old.host = fresh.host
                        old.path = fresh.path
                        old.enabled = fresh.enabled
                        old.uciIndex = fresh.uciIndex
                        old.group = fresh.group
                        merged.append(old)
                    } else {
                        merged.append(fresh)
                    }
                }
                dohServers = merged
            }
            dohError = nil
            return true
        } catch {
            fail("doh_list", error)
            dohError = NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription
            return false
        }
    }

    /// Живой замер через OpenClash (127.0.0.1:7893): cold_ms, warm_ms, loss_pct.
    @discardableResult
    func runDohTest() async -> Bool {
        isRunningDohTest = true
        dohMessage = nil
        defer { isRunningDohTest = false }
        do {
            // Сервер меряет все серверы параллельно с лимитом 4 с на каждый.
            let res = try await get(DohBenchResponse.self, "/cgi-bin/doh_bench?action=run",
                                    timeout: 45)
            guard res.ok != false else {
                dohError = res.error ?? "тест не запустился"
                Haptics.error()
                return false
            }
            dohServers = res.servers ?? dohServers
            dohElapsedMs = res.elapsedMs
            dohProxy = res.proxy
            dohTestedAt = Date()
            dohError = nil
            Haptics.success()
            return true
        } catch {
            fail("doh_run", error)
            dohError = NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription
            Haptics.error()
            return false
        }
    }

    /// Применить выбранные DoH URL в OpenClash (POST action=apply).
    /// Роутер сам делает бэкап, обновляет `enabled` в UCI и перезапускает
    /// OpenClash в фоне (~25 с).
    @discardableResult
    func applyDohServers(_ urls: [String]) async -> DohApplyResponse? {
        isApplyingDoh = true
        dohMessage = nil
        defer { isApplyingDoh = false }
        do {
            let res = try await post(DohApplyResponse.self, "/cgi-bin/doh_bench",
                                     ["action": "apply", "urls": urls], timeout: 45)
            dohLastApply = res
            guard res.ok != false else {
                dohError = res.error ?? "выбор не применился"
                Haptics.error()
                return res
            }
            dohError = nil
            Haptics.success()
            return res
        } catch {
            fail("doh_apply", error)
            dohError = NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription
            Haptics.error()
            return nil
        }
    }

    // MARK: - v6.7: «Ключи и CID» (`/cgi-bin/pkey`)

    @Published var pkeyItems: [PKeyItem] = []
    @Published var pkeyFeedsBrief: PKeyFeedsBrief?
    @Published var pkeyFeedPkeytool: [PKeyFeedEntry] = []
    @Published var pkeyFeedKichhoat: [PKeyFeedEntry] = []
    @Published var pkeyFeedJike: [PKeyFeedEntry] = []
    /// v6.9: запрос, по которому сервер уже отфильтровал текущие ленты (`feeds&q=`).
    @Published var pkeyFeedsQuery = ""
    @Published var pkeyFeedsTs: Int?
    @Published var pkeyFeedsError: String?
    @Published var pkeyCidHistory: [PKeyCidHistoryItem] = []
    @Published var isLoadingPKeyHistory = false
    @Published var pkeyCid: PKeyCidResponse?
    @Published var pkeyCheck: PKeyCheckResponse?
    @Published var isLoadingPKey = false
    @Published var isLoadingPKeyCid = false
    @Published var isLoadingPKeyCheck = false
    @Published var isLoadingPKeyFeeds = false
    @Published var pkeyWorking = false
    @Published var pkeyError: String?
    @Published var pkeyMessage: String?

    private func pkeyEncode(_ value: String) -> String {
        var cs = CharacterSet.urlQueryAllowed
        cs.subtract(CharacterSet(charactersIn: "&=?+"))
        return value.addingPercentEncoding(withAllowedCharacters: cs) ?? ""
    }

    /// Сохранённые ключи/CID (с серверным поиском по слову `q`).
    @discardableResult
    func loadPKey(q: String = "") async -> Bool {
        isLoadingPKey = true
        defer { isLoadingPKey = false }
        do {
            let qq = q.isEmpty ? "" : "&q=\(pkeyEncode(q))"
            let res = try await get(PKeyListResponse.self, "/cgi-bin/pkey?action=list\(qq)", timeout: 15)
            guard res.ok != false else {
                pkeyError = res.error ?? "список ключей не пришёл"
                return false
            }
            pkeyItems = res.items ?? []
            pkeyFeedsBrief = res.feeds
            pkeyError = nil
            return true
        } catch {
            fail("pkey_list", error)
            pkeyError = NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription
            return false
        }
    }

    /// CID по IID (ntriver.org API; расходует слот активации Microsoft).
    /// v6.8: необязательный `key` — от какого ключа получен IID; уходит в историю на SSD.
    @discardableResult
    func pkeyGetCid(iid: String, key: String = "") async -> PKeyCidResponse? {
        isLoadingPKeyCid = true
        pkeyMessage = nil
        defer { isLoadingPKeyCid = false }
        do {
            let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
            var path = "/cgi-bin/pkey?action=cid&iid=\(pkeyEncode(iid))"
            if !cleanKey.isEmpty { path += "&key=\(pkeyEncode(cleanKey))" }
            let res = try await get(PKeyCidResponse.self, path, timeout: 45)
            pkeyCid = res
            if res.ok == true { pkeyError = nil; Haptics.success() }
            else { pkeyError = res.error ?? "CID не получен"; Haptics.error() }
            return res
        } catch {
            fail("pkey_cid", error)
            pkeyError = NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription
            Haptics.error()
            return nil
        }
    }

    /// v6.8: история получения CID за 30 дней (SSD роутера).
    @discardableResult
    func loadPKeyCidHistory() async -> Bool {
        isLoadingPKeyHistory = true
        defer { isLoadingPKeyHistory = false }
        do {
            let res = try await get(PKeyCidHistoryResponse.self,
                                    "/cgi-bin/pkey?action=cid_history", timeout: 20)
            guard res.ok != false else {
                pkeyError = res.error ?? "история CID не пришла"
                return false
            }
            pkeyCidHistory = res.items ?? []
            pkeyError = nil
            return true
        } catch {
            fail("pkey_cid_history", error)
            pkeyError = NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription
            return false
        }
    }

    /// Проверка ключа: продукт, тип (MAK/Retail/OEM), остаток MAK-активаций.
    @discardableResult
    func pkeyCheckKey(_ key: String) async -> PKeyCheckResponse? {
        isLoadingPKeyCheck = true
        pkeyMessage = nil
        defer { isLoadingPKeyCheck = false }
        do {
            let res = try await get(PKeyCheckResponse.self,
                                    "/cgi-bin/pkey?action=check&key=\(pkeyEncode(key))", timeout: 45)
            pkeyCheck = res
            if res.ok == true { pkeyError = nil; Haptics.success() }
            else { pkeyError = res.error ?? "ключ не проверен"; Haptics.error() }
            return res
        } catch {
            fail("pkey_check", error)
            pkeyError = NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription
            Haptics.error()
            return nil
        }
    }

    /// Живые ленты ключей (pkeytool.com + kichhoat24h.com + jike.info, v6.8), кэш на SSD.
    /// `q` — поиск по продукту/типу/ключу на сервере.
    @discardableResult
    func loadPKeyFeeds(q: String = "", refresh: Bool = false) async -> Bool {
        isLoadingPKeyFeeds = true
        defer { isLoadingPKeyFeeds = false }
        do {
            let cleanQ = q.trimmingCharacters(in: .whitespacesAndNewlines)
            var path = "/cgi-bin/pkey?action=feeds"
            if !cleanQ.isEmpty { path += "&q=\(pkeyEncode(cleanQ))" }
            if refresh { path += "&refresh=1" }
            let res = try await get(PKeyFeedsResponse.self, path, timeout: 60)
            guard res.ok != false else {
                pkeyError = res.error ?? "ленты не пришли"
                return false
            }
            pkeyFeedPkeytool = res.pkeytool?.entries ?? []
            pkeyFeedKichhoat = res.kichhoat?.entries ?? []
            pkeyFeedJike = res.jike?.entries ?? []
            pkeyFeedsQuery = cleanQ.lowercased()
            pkeyFeedsTs = res.ts
            let errs = [res.pkeytool?.error, res.kichhoat?.error, res.jike?.error]
                .compactMap { $0 }.filter { !$0.isEmpty }
            pkeyFeedsError = errs.isEmpty ? nil : errs.joined(separator: " · ")
            pkeyError = nil
            return true
        } catch {
            fail("pkey_feeds", error)
            pkeyError = NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription
            return false
        }
    }

    /// Сохранить CID на SSD (POST). v6.8: `key` — от какого ключа получен CID.
    @discardableResult
    func pkeySaveCid(iid: String, cid: String, title: String, product: String,
                     key: String = "") async -> PKeySaveResponse? {
        pkeyWorking = true
        defer { pkeyWorking = false }
        do {
            var body: [String: Any] = [
                "action": "save", "kind": "cid", "title": title,
                "iid": iid, "cid": cid, "product": product
            ]
            let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanKey.isEmpty { body["key"] = cleanKey }
            let res = try await post(PKeySaveResponse.self, "/cgi-bin/pkey", body, timeout: 25)
            if res.ok == true {
                pkeyMessage = res.duplicate == true ? (res.message ?? "Уже сохранено") : "CID сохранён на SSD"
                pkeyError = nil
                Haptics.success()
                _ = await loadPKey()
            } else {
                pkeyError = res.error ?? "не сохранилось"
                Haptics.error()
            }
            return res
        } catch {
            fail("pkey_save_cid", error)
            pkeyError = NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription
            Haptics.error()
            return nil
        }
    }

    /// Сохранить ключ на SSD (POST).
    @discardableResult
    func pkeySaveKey(key: String, title: String, product: String,
                     type: String, remaining: Int?) async -> PKeySaveResponse? {
        pkeyWorking = true
        defer { pkeyWorking = false }
        do {
            var body: [String: Any] = [
                "action": "save", "kind": "key", "title": title,
                "key": key, "product": product, "type": type
            ]
            if let remaining { body["remaining"] = remaining }
            let res = try await post(PKeySaveResponse.self, "/cgi-bin/pkey", body, timeout: 25)
            if res.ok == true {
                pkeyMessage = res.duplicate == true ? (res.message ?? "Уже сохранено") : "Ключ сохранён на SSD"
                pkeyError = nil
                Haptics.success()
                _ = await loadPKey()
            } else {
                pkeyError = res.error ?? "не сохранилось"
                Haptics.error()
            }
            return res
        } catch {
            fail("pkey_save_key", error)
            pkeyError = NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription
            Haptics.error()
            return nil
        }
    }

    /// Удалить запись из сохранённых (POST).
    @discardableResult
    func pkeyDelete(id: String) async -> Bool {
        pkeyWorking = true
        defer { pkeyWorking = false }
        do {
            let res = try await post(PKeyDeleteResponse.self, "/cgi-bin/pkey",
                                     ["action": "delete", "id": id], timeout: 25)
            if res.ok == true {
                Haptics.success()
                _ = await loadPKey()
                return true
            }
            pkeyError = res.error ?? "не удалилось"
            Haptics.error()
            return false
        } catch {
            fail("pkey_delete", error)
            pkeyError = NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription
            Haptics.error()
            return false
        }
    }

    // MARK: - v6.7: двойной Speedtest (`/cgi-bin/speedtest`)

    @Published var speedtestResult: SpeedtestRunResponse?
    @Published var speedtestHistory: [SpeedtestHistoryItem] = []
    @Published var isRunningSpeedtest = false
    @Published var isLoadingSpeedtestHistory = false
    @Published var speedtestError: String?

    /// Оба замера разом: Прямой РФ (Selectel, DIRECT) и VPN (Cloudflare через OpenClash).
    @discardableResult
    func runSpeedtest() async -> Bool {
        isRunningSpeedtest = true
        speedtestError = nil
        defer { isRunningSpeedtest = false }
        do {
            let res = try await get(SpeedtestRunResponse.self, "/cgi-bin/speedtest?action=run", timeout: 90)
            guard res.ok != false else {
                speedtestError = res.error ?? "замер не прошёл"
                Haptics.error()
                return false
            }
            speedtestResult = res
            Haptics.success()
            _ = await loadSpeedtestHistory()
            return true
        } catch {
            fail("speedtest_run", error)
            speedtestError = NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription
            Haptics.error()
            return false
        }
    }

    @discardableResult
    func loadSpeedtestHistory() async -> Bool {
        isLoadingSpeedtestHistory = true
        defer { isLoadingSpeedtestHistory = false }
        do {
            let res = try await get(SpeedtestHistoryResponse.self,
                                    "/cgi-bin/speedtest?action=history", timeout: 15)
            guard res.ok != false else { return false }
            speedtestHistory = res.items ?? []
            return true
        } catch {
            fail("speedtest_history", error)
            return false
        }
    }

    // MARK: - v6.7: почта @kiski.loc.cc (`/cgi-bin/tempmail`)

    @Published var tempMailboxes: [TempMailbox] = []
    @Published var tempMailHiddenCount = 0
    @Published var tempMailShowHidden = false
    @Published var tempMailDomain = "kiski.loc.cc"
    @Published var tempMailMessages: [TempMailMessageSummary] = []
    @Published var tempMailMessagesBoxId: String?
    @Published var tempMailOpened: TempMailMessage?
    @Published var isLoadingTempMail = false
    @Published var isLoadingTempMailMessages = false
    @Published var isLoadingTempMailMessage = false
    @Published var tempMailWorking = false
    @Published var tempMailError: String?

    @discardableResult
    func loadTempMailList(showHidden: Bool? = nil) async -> Bool {
        isLoadingTempMail = true
        defer { isLoadingTempMail = false }
        let show = showHidden ?? tempMailShowHidden
        tempMailShowHidden = show
        do {
            let res = try await get(TempMailListResponse.self,
                                    "/cgi-bin/tempmail?action=list" + (show ? "&show_hidden=1" : ""),
                                    timeout: 15)
            guard res.ok != false else {
                tempMailError = res.error ?? "список ящиков не пришёл"
                return false
            }
            tempMailboxes = res.mailboxes ?? []
            tempMailHiddenCount = res.hiddenCount ?? 0
            if let dom = res.domain, !dom.isEmpty { tempMailDomain = dom }
            tempMailError = nil
            return true
        } catch {
            fail("tempmail_list", error)
            tempMailError = NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription
            return false
        }
    }

    @discardableResult
    func createTempMailbox(name: String = "") async -> TempMailbox? {
        tempMailWorking = true
        defer { tempMailWorking = false }
        do {
            let res = try await post(TempMailboxResponse.self, "/cgi-bin/tempmail",
                                     ["action": "create", "name": name], timeout: 20)
            if res.ok == true {
                tempMailError = nil
                Haptics.success()
                _ = await loadTempMailList()
                return res.mailbox
            }
            tempMailError = res.error ?? "ящик не создан"
            Haptics.error()
            return nil
        } catch {
            fail("tempmail_create", error)
            tempMailError = NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription
            Haptics.error()
            return nil
        }
    }

    /// Запасной адрес на mail.tm.
    @discardableResult
    func createTempMailTM() async -> TempMailbox? {
        tempMailWorking = true
        defer { tempMailWorking = false }
        do {
            let res = try await post(TempMailboxResponse.self, "/cgi-bin/tempmail",
                                     ["action": "create_mailtm"], timeout: 50)
            if res.ok == true {
                tempMailError = nil
                Haptics.success()
                _ = await loadTempMailList()
                return res.mailbox
            }
            tempMailError = res.error ?? "адрес mail.tm не создан"
            Haptics.error()
            return nil
        } catch {
            fail("tempmail_mailtm", error)
            tempMailError = NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription
            Haptics.error()
            return nil
        }
    }

    @discardableResult
    func setTempMailboxHidden(id: String, hidden: Bool) async -> Bool {
        tempMailWorking = true
        defer { tempMailWorking = false }
        do {
            let res = try await post(TempMailboxResponse.self, "/cgi-bin/tempmail",
                                     ["action": "hide", "id": id, "hidden": hidden], timeout: 20)
            if res.ok == true {
                tempMailError = nil
                Haptics.success()
                _ = await loadTempMailList()
                return true
            }
            tempMailError = res.error ?? "не изменилось"
            Haptics.error()
            return false
        } catch {
            fail("tempmail_hide", error)
            tempMailError = NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription
            Haptics.error()
            return false
        }
    }

    @discardableResult
    func loadTempMailMessages(boxId: String) async -> Bool {
        isLoadingTempMailMessages = true
        tempMailMessagesBoxId = boxId
        defer { isLoadingTempMailMessages = false }
        do {
            let path = "/cgi-bin/tempmail?action=messages&id=\(pkeyEncode(boxId))"
            let res = try await get(TempMailMessagesResponse.self, path, timeout: 40)
            guard res.ok != false else {
                tempMailError = res.error ?? "письма не пришли"
                return false
            }
            tempMailMessages = res.messages ?? []
            tempMailError = nil
            return true
        } catch {
            fail("tempmail_messages", error)
            tempMailError = NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription
            return false
        }
    }

    @discardableResult
    func loadTempMailMessage(boxId: String, msgId: String) async -> TempMailMessage? {
        isLoadingTempMailMessage = true
        defer { isLoadingTempMailMessage = false }
        do {
            let path = "/cgi-bin/tempmail?action=message&id=\(pkeyEncode(boxId))&msg=\(pkeyEncode(msgId))"
            let res = try await get(TempMailMessageResponse.self, path, timeout: 40)
            guard res.ok == true, let m = res.message else {
                tempMailError = res.error ?? "письмо не получено"
                return nil
            }
            tempMailOpened = m
            tempMailError = nil
            return m
        } catch {
            fail("tempmail_message", error)
            tempMailError = NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription
            return nil
        }
    }

    // MARK: - v6.8: пульт ТВ (`/cgi-bin/tv_remote`)

    @Published var tvRemoteStatus: TVRemoteStatusResponse?
    @Published var tvRemoteDevices: [TVRemoteDevice] = []
    @Published var isLoadingTVRemote = false
    @Published var tvRemoteWorking = false
    @Published var tvWorkingKey: String?
    @Published var tvRemoteError: String?
    @Published var tvRemoteMessage: String?
    @Published var tvPairResult: TVRemoteActionResponse?

    private func tvQuery(_ items: [String: String]) -> String {
        items.filter { !$0.value.isEmpty }
            .map { "\(pkeyEncode($0.key))=\(pkeyEncode($0.value))" }
            .sorted()
            .joined(separator: "&")
    }

    @discardableResult
    func loadTVRemoteStatus() async -> Bool {
        isLoadingTVRemote = true
        defer { isLoadingTVRemote = false }
        do {
            let res = try await get(TVRemoteStatusResponse.self,
                                    "/cgi-bin/tv_remote?action=status", timeout: 45)
            tvRemoteStatus = res
            tvRemoteDevices = res.all
            if res.ok == false {
                tvRemoteError = res.error ?? res.message ?? "пульт ТВ не ответил"
                return false
            }
            tvRemoteError = nil
            return true
        } catch {
            fail("tv_remote_status", error)
            tvRemoteError = NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription
            return false
        }
    }

    /// Кнопка пульта: навигация, пауза/плей, громкость, HDMI (`key=set_input` + `input`), питание.
    @discardableResult
    func tvRemoteKey(device: String, key: String, input: String = "") async -> TVRemoteActionResponse? {
        tvRemoteWorking = true
        tvWorkingKey = input.isEmpty ? key : "\(key):\(input)"
        tvRemoteMessage = nil
        defer { tvRemoteWorking = false; tvWorkingKey = nil }
        do {
            var params = ["action": "key", "device": device, "target": device, "key": key]
            if !input.isEmpty { params["input"] = input }
            let q = tvQuery(params)
            let res = try await get(TVRemoteActionResponse.self, "/cgi-bin/tv_remote?\(q)", timeout: 35)
            if res.ok == false {
                tvRemoteError = res.error ?? res.message ?? "кнопка не сработала"
                Haptics.error()
            } else {
                tvRemoteError = nil
                if let m = res.message, !m.isEmpty { tvRemoteMessage = m }
                Haptics.tap()
            }
            return res
        } catch {
            fail("tv_remote_key", error)
            tvRemoteError = NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription
            Haptics.error()
            return nil
        }
    }

    /// v6.10: движение/скролл тачпада LG C3 — `key=move&dx=..&dy=..` и
    /// `key=scroll&dx=..&dy=..`. Не трогает `tvRemoteWorking`, чтобы
    /// перетаскивание пальца не блокировало кнопки и не дёргало спиннер.
    @discardableResult
    func tvRemotePointer(device: String, key: String, dx: Int, dy: Int) async -> TVRemoteActionResponse? {
        do {
            let q = tvQuery(["action": "key", "device": device, "target": device,
                             "key": key, "dx": String(dx), "dy": String(dy)])
            let res = try await get(TVRemoteActionResponse.self, "/cgi-bin/tv_remote?\(q)", timeout: 10)
            if res.ok == false {
                if let err = res.error, !err.isEmpty { tvRemoteError = err }
            } else {
                tvRemoteError = nil
            }
            return res
        } catch {
            // Ошибки сети при движении не спамим: тачпад и так шлёт пачками.
            return nil
        }
    }

    /// Запуск приложения на ТВ (bundle id / app id из списка устройства):
    /// CGI ждёт `action=key&key=launch&app=<id>` (apple_tv — bundle id, lg_tv — app id).
    @discardableResult
    func tvRemoteLaunch(device: String, app: String) async -> TVRemoteActionResponse? {
        tvRemoteWorking = true
        tvWorkingKey = "app:\(app)"
        tvRemoteMessage = nil
        defer { tvRemoteWorking = false; tvWorkingKey = nil }
        do {
            let q = tvQuery(["action": "key", "device": device, "target": device,
                             "key": "launch", "app": app])
            let res = try await get(TVRemoteActionResponse.self, "/cgi-bin/tv_remote?\(q)", timeout: 45)
            if res.ok == false {
                tvRemoteError = res.error ?? res.message ?? "приложение не запустилось"
                Haptics.error()
            } else {
                tvRemoteError = nil
                Haptics.success()
                if let m = res.message, !m.isEmpty { tvRemoteMessage = m }
            }
            return res
        } catch {
            fail("tv_remote_launch", error)
            tvRemoteError = NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription
            Haptics.error()
            return nil
        }
    }

    /// Шаг 1 привязки: на Apple TV появится код, на LG — запрос «Разрешить».
    @discardableResult
    func tvPairStart(device: String) async -> TVRemoteActionResponse? {
        tvRemoteWorking = true
        tvRemoteMessage = nil
        defer { tvRemoteWorking = false }
        do {
            let q = tvQuery(["action": "pair_start", "device": device, "target": device])
            let res = try await get(TVRemoteActionResponse.self, "/cgi-bin/tv_remote?\(q)", timeout: 50)
            tvPairResult = res
            if res.ok == false {
                tvRemoteError = res.error ?? res.message ?? "привязка не началась"
                Haptics.error()
            } else {
                tvRemoteError = nil
                tvRemoteMessage = res.prompt ?? res.instructions ?? res.message
                Haptics.success()
            }
            return res
        } catch {
            fail("tv_pair_start", error)
            tvRemoteError = NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription
            Haptics.error()
            return nil
        }
    }

    /// Шаг 2 привязки: код с экрана ТВ (Apple TV) или подтверждение на LG.
    @discardableResult
    func tvPairFinish(device: String, pin: String = "", session: String = "") async -> TVRemoteActionResponse? {
        tvRemoteWorking = true
        tvRemoteMessage = nil
        defer { tvRemoteWorking = false }
        do {
            var params = ["action": "pair_finish", "device": device, "target": device]
            let cleanPin = pin.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanPin.isEmpty { params["pin"] = cleanPin; params["code"] = cleanPin }
            if !session.isEmpty { params["session"] = session }
            let q = tvQuery(params)
            let res = try await get(TVRemoteActionResponse.self, "/cgi-bin/tv_remote?\(q)", timeout: 55)
            tvPairResult = res
            if res.ok == false {
                tvRemoteError = res.error ?? res.message ?? "не привязалось"
                Haptics.error()
            } else {
                tvRemoteError = nil
                tvRemoteMessage = res.message ?? "Готово — устройство привязано"
                Haptics.success()
                _ = await loadTVRemoteStatus()
            }
            return res
        } catch {
            fail("tv_pair_finish", error)
            tvRemoteError = NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription
            Haptics.error()
            return nil
        }
    }

    // MARK: - v6.8: скачивание видео по ссылке (`/cgi-bin/ytdl`)

    @Published var videoInfo: VideoInfoResponse?
    @Published var ytdlJobs: [YtdlJob] = []
    @Published var isVideoInfoLoading = false
    @Published var isYtdlStarting = false
    @Published var isLoadingYtdlStatus = false
    @Published var ytdlError: String?
    @Published var ytdlMessage: String?

    @discardableResult
    func fetchVideoInfo(url: String) async -> VideoInfoResponse? {
        let clean = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        isVideoInfoLoading = true
        ytdlError = nil
        defer { isVideoInfoLoading = false }
        do {
            let res = try await get(VideoInfoEnvelope.self,
                                    "/cgi-bin/ytdl?action=info&url=\(pkeyEncode(clean))", timeout: 90)
            if res.ok == false {
                ytdlError = res.error ?? "ссылка не разобрана"
                Haptics.error()
                return nil
            }
            // CGI кладёт поля в `info`; на всякий случай поддержим и плоский ответ
            let info = res.info
            videoInfo = info
            Haptics.success()
            return info
        } catch {
            fail("ytdl_info", error)
            ytdlError = NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription
            Haptics.error()
            return nil
        }
    }

    /// Запустить скачивание на SSD: `dest` — "Movies" (видео) или "Music" (аудио).
    @discardableResult
    func startVideoDownload(url: String, dest: String, mode: String,
                            quality: String = "", title: String = "") async -> Bool {
        let clean = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        isYtdlStarting = true
        ytdlError = nil
        defer { isYtdlStarting = false }
        do {
            let q = tvQuery(["action": "download", "url": clean, "dest": dest,
                             "mode": mode, "quality": quality, "title": title])
            let res = try await get(YtdlActionResponse.self, "/cgi-bin/ytdl?\(q)", timeout: 60)
            if res.ok == false {
                ytdlError = res.error ?? res.message ?? "скачивание не запустилось"
                Haptics.error()
                return false
            }
            ytdlError = nil
            ytdlMessage = res.message ?? "Скачиваю на SSD…"
            Haptics.success()
            _ = await loadYtdlStatus()
            return true
        } catch {
            fail("ytdl_download", error)
            ytdlError = NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription
            Haptics.error()
            return false
        }
    }

    /// Статус загрузок: сам разбираю форму ответа (`jobs`/`items`/`queue` или
    /// одиночный `job`), чтобы не зависеть от версии CGI.
    @discardableResult
    func loadYtdlStatus() async -> Bool {
        isLoadingYtdlStatus = true
        defer { isLoadingYtdlStatus = false }
        do {
            let data = try await send("/cgi-bin/ytdl?action=status", timeout: 25)
            let dec = toolsDecoder
            var jobs: [YtdlJob] = []
            if let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                if root["ok"] as? Bool == false {
                    ytdlError = (root["error"] as? String) ?? "статус не пришёл"
                    return false
                }
                for key in ["jobs", "items", "tasks", "queue", "list", "downloads"] {
                    if let arr = root[key] as? [Any] {
                        for item in arr {
                            if let d = try? JSONSerialization.data(withJSONObject: item),
                               let job = try? dec.decode(YtdlJob.self, from: d) { jobs.append(job) }
                        }
                        break
                    }
                }
                if jobs.isEmpty {
                    for key in ["job", "current"] {
                        if let obj = root[key] as? [String: Any],
                           let d = try? JSONSerialization.data(withJSONObject: obj),
                           let job = try? dec.decode(YtdlJob.self, from: d) {
                            jobs = [job]
                            break
                        }
                    }
                }
                // Текущий CGI отвечает плоско: сам ответ — одна загрузка
                // (`job_id`, `state`, `progress`, `file`, ...) или idle.
                if jobs.isEmpty {
                    let state = (root["state"] as? String ?? "").lowercased()
                    let jobID = root["job_id"] as? String ?? ""
                    if !jobID.isEmpty || (state != "" && state != "idle") {
                        if let d = try? JSONSerialization.data(withJSONObject: root),
                           let job = try? dec.decode(YtdlJob.self, from: d) {
                            jobs = [job]
                        }
                    }
                }
            }
            ytdlJobs = jobs
            return true
        } catch {
            fail("ytdl_status", error)
            ytdlError = NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription
            return false
        }
    }

    /// Список папки SSD без изменения состояния «Файлов» (для выбора пути).
    func listing(_ path: String) async throws -> FileListing {
        let enc = path.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        return try await get(FileListing.self, "/cgi-bin/files?path=\(enc)", timeout: 25)
    }

    // MARK: - v6.16: «Расширения и память» (`/cgi-bin/extensions`)

    /// Свежая память роутера (МБ) из последнего ответа CGI `extensions`.
    @Published var extensionsMemory: ExtensionsMemory?
    @Published var extensions: [ExtensionInfo] = []
    @Published var isLoadingExtensions = false
    /// id расширения, которое прямо сейчас переключается (вместо тумблера — спиннер).
    @Published var extensionWorking: String?
    /// Когда список расширений обновлялся последний раз.
    var extensionsLoadedAt = Date.distantPast

    /// Прочитать расширения и память (`GET /cgi-bin/extensions?action=list`).
    func loadExtensions() async {
        isLoadingExtensions = true
        defer { isLoadingExtensions = false }
        do {
            let res = try await get(ExtensionsListResponse.self,
                                    "/cgi-bin/extensions?action=list", timeout: 18)
            if res.ok == false {
                lastError = res.error ?? "роутер не отдал список расширений"
                return
            }
            if let mem = res.memory { extensionsMemory = mem }
            if let list = res.extensions { extensions = list }
            extensionsLoadedAt = Date()
        } catch { fail("extensions", error) }
    }

    /// Включить / выключить расширение (`POST ?action=set`).
    /// Возвращает `nil` при успехе или понятный текст ошибки для алерта.
    func setExtension(_ id: String, enabled: Bool) async -> String? {
        if extensionWorking != nil { return "Уже идёт переключение другого расширения — подожди секунду" }
        extensionWorking = id
        defer { extensionWorking = nil }
        do {
            let res = try await post(ExtensionSetResponse.self, "/cgi-bin/extensions?action=set",
                                     ["id": id, "enabled": enabled], timeout: 35)
            if let mem = res.memory { extensionsMemory = mem }
            if let item = res.item {
                if let idx = extensions.firstIndex(where: { $0.id == item.id }) {
                    extensions[idx] = item
                } else {
                    extensions.append(item)
                }
            }
            if res.ok == true {
                if let msg = res.message { message = msg }
                return nil
            }
            return res.error ?? "роутер не подтвердил состояние"
        } catch {
            fail("extensions_set", error)
            return lastError ?? "роутер не ответил"
        }
    }
}

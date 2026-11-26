import Foundation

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

@MainActor
final class AGHClient: ObservableObject {
    @Published var config: ServerConfig?
    @Published var status: AGHStatus?
    @Published var stats: AGHStats?
    @Published var queryLog: [QueryLogItem] = []
    @Published var queryLogOldest: String?
    @Published var isLoadingMoreLog = false
    @Published var filtering: FilteringStatus?
    @Published var clients: ClientsResponse?
    @Published var dnsInfo: DNSInfo?
    @Published var isLoading = false
    @Published var lastError: String?

    private var glSid: String?
    private var standardCookie: String?
    private let session: URLSession

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 10
        cfg.httpCookieAcceptPolicy = .always
        self.session = URLSession(configuration: cfg)
        self.config = KeychainStore.shared.loadConfig()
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
            let sid = try await GLNetAuth.login(routerURL: cfg.routerURL, username: cfg.username, password: cfg.password)
            self.glSid = sid
        case .standard:
            let base = cfg.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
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

    private func request(_ path: String, method: String = "GET", body: Any? = nil, retryOn401: Bool = true) async throws -> Data {
        guard let cfg = config else { throw AGHError.notConfigured }
        let base = cfg.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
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

    func refreshQueryLogOnly() async {
        guard let data = try? await request("/control/querylog?limit=120"),
              let decoded = try? JSONDecoder().decode(QueryLogResponse.self, from: data) else {
            return
        }
        if self.queryLog.count <= 120 {
            self.queryLog = decoded.data
            self.queryLogOldest = decoded.oldest
        } else {
            let freshIDs = Set(decoded.data.map { $0.id })
            let tail = self.queryLog.filter { !freshIDs.contains($0.id) }
            self.queryLog = decoded.data + tail
        }
    }

    func loadMoreQueryLog() async {
        guard !isLoadingMoreLog,
              let oldest = queryLogOldest,
              !oldest.isEmpty,
              let encoded = oldest.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            return
        }
        isLoadingMoreLog = true
        defer { isLoadingMoreLog = false }
        guard let data = try? await request("/control/querylog?older_than=\(encoded)&limit=100"),
              let decoded = try? JSONDecoder().decode(QueryLogResponse.self, from: data) else {
            return
        }
        let existingIDs = Set(self.queryLog.map { $0.id })
        let older = decoded.data.filter { !existingIDs.contains($0.id) }
        self.queryLog.append(contentsOf: older)
        self.queryLogOldest = decoded.oldest
    }

    func deviceName(for ip: String) -> String? {
        if let saved = clients?.clients?.first(where: { $0.ids.contains(ip) }), !saved.name.isEmpty {
            return saved.name
        }
        if let auto = clients?.auto_clients?.first(where: { $0.ip == ip }),
           let name = auto.name, !name.isEmpty {
            return name
        }
        return nil
    }

    func refreshAll() async {
        isLoading = true
        lastError = nil
        defer { isLoading = false }
        do {
            async let stData = request("/control/status")
            async let statsData = request("/control/stats")
            async let logData = request("/control/querylog?limit=120")
            async let filtData = request("/control/filtering/status")
            async let cliData = request("/control/clients")
            async let dnsData = request("/control/dns_info")

            let decoder = JSONDecoder()
            self.status = try decoder.decode(AGHStatus.self, from: try await stData)
            self.stats = try decoder.decode(AGHStats.self, from: try await statsData)
            let logResp = try decoder.decode(QueryLogResponse.self, from: try await logData)
            self.queryLog = logResp.data
            self.queryLogOldest = logResp.oldest
            self.filtering = try decoder.decode(FilteringStatus.self, from: try await filtData)
            self.clients = try? decoder.decode(ClientsResponse.self, from: try await cliData)
            self.dnsInfo = try? decoder.decode(DNSInfo.self, from: try await dnsData)
        } catch {
            self.lastError = error.localizedDescription
        }
    }

    func setProtection(enabled: Bool, durationMs: Int64? = nil) async {
        do {
            var body: [String: Any] = ["enabled": enabled]
            if let d = durationMs { body["duration"] = d }
            _ = try await request("/control/protection", method: "POST", body: body)
            await refreshAll()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func clearCache() async {
        do {
            _ = try await request("/control/cache_clear", method: "POST", body: [:])
            await refreshAll()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func refreshFilters() async {
        do {
            _ = try await request("/control/filtering/refresh", method: "POST", body: ["whitelist": false])
            await refreshAll()
        } catch {
            lastError = error.localizedDescription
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
            lastError = error.localizedDescription
        }
    }

    func addUserRule(_ rule: String) async {
        do {
            var current = filtering?.user_rules ?? []
            if !current.contains(rule) {
                current.append(rule)
            }
            _ = try await request("/control/filtering/set_rules", method: "POST", body: ["rules": current])
            await refreshAll()
        } catch {
            lastError = error.localizedDescription
        }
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

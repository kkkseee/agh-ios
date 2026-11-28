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

/// Всё, что делает вкладку «Роутер»: статус Flint 4, узлы xfizz.cc и рейтинг DoH.
@MainActor
final class RouterClient: ObservableObject {
    @Published var status: RouterStatus?
    @Published var subs: XraySubs?
    @Published var activeNode: String = ""
    @Published var doh: DohRace?
    @Published var speed: [String: Double] = [:]

    @Published var isLoadingStatus = false
    @Published var isLoadingNodes = false
    @Published var isLoadingDoh = false
    @Published var isRunningDoh = false
    @Published var testingNode: String?
    @Published var restartingService: String?
    @Published var switchingNode: String?
    @Published var message: String?
    @Published var lastError: String?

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
        let clean = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard !clean.isEmpty else { return nil }
        return URL(string: clean + ":8089" + path)
    }

    private func send(_ path: String, method: String = "GET", body: [String: Any]? = nil,
                      timeout: TimeInterval = 15) async throws -> Data {
        guard let url = makeURL(path) else { throw RouterError.badURL }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = timeout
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
        return try JSONDecoder().decode(T.self, from: clean)
    }

    // MARK: Статус

    func loadStatus() async {
        isLoadingStatus = true
        defer { isLoadingStatus = false }
        do {
            let data = try await send("/cgi-bin/router_status", timeout: 20)
            status = try decode(RouterStatus.self, from: data)
            lastError = nil
        } catch {
            lastError = error.localizedDescription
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
            message = "Ошибка перезапуска: \(error.localizedDescription)"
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
            lastError = error.localizedDescription
        }
        await loadActiveNode()
    }

    func loadActiveNode() async {
        do {
            let data = try await send("/cgi-bin/xray_switch", timeout: 10)
            if let res = try? decode(XraySwitchResult.self, from: data), let now = res.now {
                activeNode = now
            }
        } catch {
            // активный узел просто останется прежним
        }
    }

    func switchNode(_ name: String) async {
        switchingNode = name
        defer { switchingNode = nil }
        do {
            let data = try await send("/cgi-bin/xray_switch", method: "POST",
                                      body: ["name": name], timeout: 15)
            let res = try decode(XraySwitchResult.self, from: data)
            if res.ok == true {
                activeNode = res.now ?? name
                message = "Узел: \(activeNode)"
            } else {
                message = "Не переключилось: \(res.error ?? "ошибка")"
            }
        } catch {
            message = "Ошибка: \(error.localizedDescription)"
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
            message = "Ошибка теста: \(error.localizedDescription)"
        }
    }

    // MARK: Рейтинг DoH

    func loadDoh(run: Bool = false) async {
        if run {
            isRunningDoh = true
        } else {
            isLoadingDoh = true
        }
        defer {
            isRunningDoh = false
            isLoadingDoh = false
        }
        do {
            let data = try await send(run ? "/cgi-bin/doh_race?run=1" : "/cgi-bin/doh_race",
                                      timeout: run ? 40 : 12)
            doh = try decode(DohRace.self, from: data)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func refreshAll() async {
        async let a: Void = loadStatus()
        async let b: Void = loadNodes()
        async let c: Void = loadDoh()
        _ = await (a, b, c)
    }
}

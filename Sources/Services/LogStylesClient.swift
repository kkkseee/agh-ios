import Foundation

// MARK: - v6.25 (build 82): именованные стили вида Журнала на SSD роутера
//
// CGI `/cgi-bin/log_styles` на Flint 4 хранит JSON-стили в
// `/tmp/mountd/disk1_part1/Pickle/agh_styles/<slug>.json`:
//   GET  ?action=list           → { ok, styles: [{ name, slug, updatedAt }] }
//   GET  ?action=get&slug=…     → { ok, name, slug, updatedAt, light, dark }
//   POST ?action=save  {name, light, dark} → { ok, slug, name, updatedAt }
//   POST ?action=delete {slug}  → { ok }
//
// Транспорт тот же, что у `ToolsClient`: `:8089`, `?token=` (uhttpd на :8089
// теряет заголовок X-AGH-Token) + заголовок X-AGH-Token для HTTPS-путей,
// адрес — через активный маршрут `RouteManager.shared.rewrite`.

struct V5LogStyleSummary: Codable, Identifiable, Equatable {
    let name: String
    let slug: String
    let updatedAt: String?

    var id: String { slug }
}

struct V5LogStyleListResponse: Codable {
    let ok: Bool?
    let styles: [V5LogStyleSummary]?
    let error: String?
}

struct V5LogStylePayload: Codable {
    let name: String
    let slug: String?
    let updatedAt: String?
    let light: V5LogAppearance
    let dark: V5LogAppearance
}

struct V5LogStyleGetResponse: Codable {
    let ok: Bool?
    let name: String?
    let slug: String?
    let updatedAt: String?
    let light: V5LogAppearance?
    let dark: V5LogAppearance?
    let error: String?
}

struct V5LogStyleSaveResponse: Codable {
    let ok: Bool?
    let name: String?
    let slug: String?
    let updatedAt: String?
    let error: String?
}

struct V5LogStyleDeleteResponse: Codable {
    let ok: Bool?
    let error: String?
}

private struct V5LogStyleSaveBody: Encodable {
    let name: String
    let light: V5LogAppearance
    let dark: V5LogAppearance
}

private struct V5LogStyleDeleteBody: Encodable {
    let slug: String
}

/// Сетевой клиент CGI `log_styles`. Один на приложение: лист «Вид Журнала»
/// вызывает его напрямую (без `ToolsClient`).
@MainActor
final class V5LogStylesClient {
    static let shared = V5LogStylesClient()

    private let session: URLSession
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()

    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 30
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: cfg)
    }

    private func endpoint(_ query: String) throws -> URL {
        let base = RouteManager.shared.rewrite(AGHTokenStore.shared.baseURL)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let u0 = URL(string: base + ":8089/cgi-bin/log_styles?" + query) else {
            throw ToolsError.badURL
        }
        return AGHTokenStore.shared.urlWithToken(u0)
    }

    private func request(_ query: String, method: String = "GET", body: Data? = nil) async throws -> Data {
        var req = URLRequest(url: try endpoint(query))
        req.httpMethod = method
        AGHTokenStore.shared.apply(to: &req)
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = body
        }
        let (data, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let text = String(data: data.prefix(200), encoding: .utf8) ?? ""
            throw ToolsError.http(http.statusCode, text)
        }
        return data
    }

    func list() async throws -> [V5LogStyleSummary] {
        let data = try await request("action=list")
        let res = try decoder.decode(V5LogStyleListResponse.self, from: data)
        if res.ok == false { throw ToolsError.decoding(res.error ?? "ошибка списка стилей") }
        return res.styles ?? []
    }

    func get(slug: String) async throws -> V5LogStylePayload {
        let enc = slug.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? slug
        let data = try await request("action=get&slug=\(enc)")
        let res = try decoder.decode(V5LogStyleGetResponse.self, from: data)
        guard res.ok != false, let name = res.name,
              let light = res.light, let dark = res.dark else {
            throw ToolsError.decoding(res.error ?? "стиль не найден")
        }
        return V5LogStylePayload(name: name, slug: res.slug ?? slug, updatedAt: res.updatedAt,
                                 light: light, dark: dark)
    }

    @discardableResult
    func save(name: String, light: V5LogAppearance,
              dark: V5LogAppearance) async throws -> V5LogStyleSummary {
        let body = try encoder.encode(V5LogStyleSaveBody(name: name, light: light, dark: dark))
        let data = try await request("action=save", method: "POST", body: body)
        let res = try decoder.decode(V5LogStyleSaveResponse.self, from: data)
        guard res.ok != false, let slug = res.slug else {
            throw ToolsError.decoding(res.error ?? "стиль не сохранился")
        }
        return V5LogStyleSummary(name: res.name ?? name, slug: slug, updatedAt: res.updatedAt)
    }

    func delete(slug: String) async throws {
        let body = try encoder.encode(V5LogStyleDeleteBody(slug: slug))
        let data = try await request("action=delete", method: "POST", body: body)
        let res = try decoder.decode(V5LogStyleDeleteResponse.self, from: data)
        if res.ok == false { throw ToolsError.decoding(res.error ?? "стиль не удалился") }
    }
}

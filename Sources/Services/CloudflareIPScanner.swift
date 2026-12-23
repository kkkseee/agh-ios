import Foundation
import Combine
import Network
import Security

// MARK: - v6.22: честный 4-этапный сканер живых адресов Cloudflare (WS + XHTTP)
//
// ТСПУ на московском LTE пропускает TCP-рукопожатие к Cloudflare (поэтому
// TCP-пинг показывает красивые 65 мс), но замораживает поток после ~16–100 КБ
// внутри TLS. Поэтому у каждого адреса четыре этапа:
//   1) TCP :443 (таймаут 2 с);
//   2) настоящий TLS с SNI выбранного профиля (WS или XHTTP — параметры
//      приходят с роутера в `/cgi-bin/cf_ips?transport=…`) + GET
//      `https://<sni>/cdn-cgi/trace` → обязательный HTTP 200 и `colo` (FRA/ARN/DME);
//   3) для WS — настоящий WebSocket Upgrade на путь WS (`Sec-WebSocket-Key`,
//      `Sec-WebSocket-Version: 13`) → ждём `HTTP 101 Switching Protocols` от
//      xray_sr через туннель (не заглушку Cloudflare); для XHTTP — HTTP-проба
//      на путь `xh-…`: живой ответ от xray без сброса/заморозки;
//   4) скачивание 256 КБ (`speed.cloudflare.com/__down?bytes=262144`) через тот
//      же IP — отсекает заморозку на ~16–100 КБ и даёт реальную скорость КБ/с.
// Всё строго на фоне (Task group, ≤ 5 параллельных проверок), таймауты 2–5 с.

/// Транспорт туннеля «с улицы»: WS (стабильный, по умолчанию) или XHTTP.
enum CloudflareTransport: String, CaseIterable, Identifiable, Sendable {
    case ws
    case xhttp

    var id: String { rawValue }
    var title: String { self == .ws ? "WS" : "XHTTP" }
    var subtitle: String { self == .ws ? "стабильный для LTE" : "прямой" }
}

/// Итог проверки одного адреса.
enum CloudflareIPStatus: Equatable, Sendable {
    case idle              // ещё не проверялся
    case checking          // проверяется прямо сейчас
    case aliveWS           // «Жив (WS 101 + 256 КБ)»
    case alive             // «Жив (TLS + 256 КБ)»
    case tlsOnly           // «TLS ок (заморозка <256 КБ)»
    case frozen            // «Заморозка ТСПУ»
    case wsError           // «Ошибка WS»
    case tcpTimeout        // «Таймаут TCP»
    case tlsError          // «Ошибка TLS»

    var label: String {
        switch self {
        case .idle: return "ожидает"
        case .checking: return "проверяется…"
        case .aliveWS: return "Жив (WS 101 + 256 КБ)"
        case .alive: return "Жив (TLS + 256 КБ)"
        case .tlsOnly: return "TLS ок (заморозка <256 КБ)"
        case .frozen: return "Заморозка ТСПУ"
        case .wsError: return "Ошибка WS"
        case .tcpTimeout: return "Таймаут TCP"
        case .tlsError: return "Ошибка TLS"
        }
    }

    var isAlive: Bool { self == .aliveWS || self == .alive }
    var passedTLS: Bool { isAlive || self == .tlsOnly }
}

/// Строка списка адресов: адрес, его подсеть и результат проверки.
struct CloudflareScanEntry: Identifiable, Equatable {
    let ip: String
    let subnet: String        // CIDR подсети или «роутер»
    let priority: Bool        // приоритетная подсеть с форумов
    let note: String?         // подпись подсети
    let isBase: Bool          // базовый адрес с роутера (`cf_ips`)
    var status: CloudflareIPStatus = .idle
    var tcpMs: Int? = nil
    var httpCode: Int? = nil      // этап 2: код ответа `/cdn-cgi/trace`
    var tunnelCode: Int? = nil    // этап 3: 101 для WS / код ответа xray для XHTTP
    var colo: String? = nil       // этап 2: код площадки Cloudflare (FRA, ARN, DME…)
    var bytes: Int = 0            // этап 4: сколько байт тела скачано
    var speedKBps: Double? = nil  // этап 4: реальная скорость КБ/с
    var errorDetail: String? = nil

    var id: String { ip }
}

/// Параметры проверки (SNI/Host/путь берутся из ответа роутера `/cgi-bin/cf_ips`).
struct CloudflareProbeConfig: Sendable {
    var transport: CloudflareTransport = .ws
    var sni: String = ""
    var host: String = ""
    /// Путь туннеля до xray_sr: `/ws-sr` для WS или `/xh-…` для XHTTP.
    var tunnelPath: String = "/"
    /// Этап 2: trace на настоящем домене профиля (SNI = Host = домен профиля).
    var tracePath: String = "/cdn-cgi/trace"
    /// Этап 4: большой ответ с того же IP (256 КБ, а не 32 КБ).
    var dataHost: String = "speed.cloudflare.com"
    var dataPath: String = "/__down?bytes=262144"
    var dataBytes: Int = 262144
    var tcpTimeout: TimeInterval = 2
    var tlsTimeout: TimeInterval = 4
    var wsTimeout: TimeInterval = 4
    var httpTimeout: TimeInterval = 4
    var dataTimeout: TimeInterval = 5
}

/// Результат четырёхэтапной проверки одного IP.
struct CloudflareProbeOutcome: Sendable {
    let status: CloudflareIPStatus
    let tcpMs: Int?
    let httpCode: Int?
    let tunnelCode: Int?
    let colo: String?
    let bytes: Int
    let speedKBps: Double?
    let detail: String?
}

// MARK: - Проверка одного адреса

enum CloudflareProbe {
    /// Максимум одновременных проверок — чтобы не словить лимит и лаг на LTE.
    static let maxConcurrent = 5

    static func probe(ip: String, config: CloudflareProbeConfig) async -> CloudflareProbeOutcome {
        let cancelled = cancelledOutcome()
        if Task.isCancelled { return cancelled }
        // SNI/Host/путь приходят с роутера (`/cgi-bin/cf_ips`) — без них ни один
        // этап невозможен (домен туннеля в исходниках приложения не хранится).
        guard !config.sni.isEmpty, !config.host.isEmpty else {
            return CloudflareProbeOutcome(status: .tlsError, tcpMs: nil, httpCode: nil, tunnelCode: nil,
                                          colo: nil, bytes: 0, speedKBps: nil, detail: "нет SNI/Host с роутера")
        }

        // Этап 1 — быстрый TCP :443, таймаут 2 с.
        guard let tcpMs = await TCPPing.measure(host: ip, port: 443, timeout: config.tcpTimeout) else {
            return CloudflareProbeOutcome(status: .tcpTimeout, tcpMs: nil, httpCode: nil, tunnelCode: nil,
                                          colo: nil, bytes: 0, speedKBps: nil, detail: nil)
        }
        if Task.isCancelled { return cancelled }

        // Этап 2 — настоящий TLS (SNI профиля) + GET https://<sni>/cdn-cgi/trace → 200 + colo.
        let trace = await CloudflareTLSSession.trace(ip: ip, sni: config.sni, host: config.host,
                                                      path: config.tracePath, timeout: config.tlsTimeout)
        if Task.isCancelled { return cancelled }
        guard let traceCode = CloudflareTLSSession.parseHTTPStatus(trace.head) else {
            if trace.tlsReady {
                let detail = trace.error ?? (trace.timedOut ? "нет ответа после TLS" : "соединение закрыто без ответа")
                return CloudflareProbeOutcome(status: .frozen, tcpMs: tcpMs, httpCode: nil, tunnelCode: nil,
                                              colo: nil, bytes: 0, speedKBps: nil, detail: detail)
            }
            if trace.timedOut {
                return CloudflareProbeOutcome(status: .frozen, tcpMs: tcpMs, httpCode: nil, tunnelCode: nil,
                                              colo: nil, bytes: 0, speedKBps: nil, detail: "TLS не ответил")
            }
            return CloudflareProbeOutcome(status: .tlsError, tcpMs: tcpMs, httpCode: nil, tunnelCode: nil,
                                          colo: nil, bytes: 0, speedKBps: nil, detail: trace.error ?? "TLS не установился")
        }
        guard traceCode == 200 else {
            return CloudflareProbeOutcome(status: .tlsError, tcpMs: tcpMs, httpCode: traceCode, tunnelCode: nil,
                                          colo: nil, bytes: 0, speedKBps: nil, detail: "trace HTTP \(traceCode)")
        }
        let colo = CloudflareTLSSession.parseColo(trace.head)

        // Этап 3 — путь до xray_sr через туннель.
        switch config.transport {
        case .ws:
            // Настоящий WebSocket Upgrade на путь WS → ждём 101 Switching Protocols.
            let upgrade = await CloudflareTLSSession.webSocketUpgrade(ip: ip, sni: config.sni, host: config.host,
                                                                       path: config.tunnelPath, timeout: config.wsTimeout)
            if Task.isCancelled { return cancelled }
            let code = CloudflareTLSSession.parseHTTPStatus(upgrade.head)
            guard code == 101 else {
                let detail: String
                if let code { detail = "WS HTTP \(code), не 101" }
                else if let err = upgrade.error { detail = "WS сброс: \(err)" }
                else if upgrade.timedOut { detail = "WS таймаут" }
                else { detail = "WS закрыт без ответа" }
                return CloudflareProbeOutcome(status: .wsError, tcpMs: tcpMs, httpCode: traceCode, tunnelCode: code,
                                              colo: colo, bytes: 0, speedKBps: nil, detail: detail)
            }
            return await stage4(ip: ip, config: config, tcpMs: tcpMs, traceCode: traceCode,
                                tunnelCode: 101, colo: colo, aliveStatus: .aliveWS)

        case .xhttp:
            // HTTP-проба на путь xh-…: живой ответ xray (любой < 500), без сброса/заморозки.
            let probe = await CloudflareTLSSession.httpStatus(ip: ip, sni: config.sni, host: config.host,
                                                               path: config.tunnelPath, timeout: config.httpTimeout)
            if Task.isCancelled { return cancelled }
            let code = CloudflareTLSSession.parseHTTPStatus(probe.head)
            if let code, code < 500 {
                return await stage4(ip: ip, config: config, tcpMs: tcpMs, traceCode: traceCode,
                                    tunnelCode: code, colo: colo, aliveStatus: .alive)
            }
            let detail: String
            if let code { detail = "xhttp HTTP \(code)" }
            else if let err = probe.error { detail = "xhttp сброс: \(err)" }
            else if probe.timedOut { detail = "xhttp таймаут" }
            else { detail = "xhttp закрыт без ответа" }
            return CloudflareProbeOutcome(status: .frozen, tcpMs: tcpMs, httpCode: traceCode, tunnelCode: code,
                                          colo: colo, bytes: 0, speedKBps: nil, detail: detail)
        }
    }

    /// Этап 4 — скачивание 256 КБ с того же IP (`speed.cloudflare.com`).
    private static func stage4(ip: String, config: CloudflareProbeConfig, tcpMs: Int?, traceCode: Int,
                               tunnelCode: Int?, colo: String?, aliveStatus: CloudflareIPStatus) async -> CloudflareProbeOutcome {
        let result = await CloudflareTLSSession.download(ip: ip, sni: config.dataHost,
                                                          host: config.dataHost, path: config.dataPath,
                                                          expected: config.dataBytes,
                                                          timeout: config.dataTimeout)
        if Task.isCancelled { return cancelledOutcome() }
        let body = CloudflareTLSSession.bodyBytes(head: result.head, total: result.bytes)
        if body >= config.dataBytes {
            let seconds = max(0.001, result.transferTime)
            let kbps = Double(body) / 1024.0 / seconds
            return CloudflareProbeOutcome(status: aliveStatus, tcpMs: tcpMs, httpCode: traceCode,
                                          tunnelCode: tunnelCode, colo: colo, bytes: body,
                                          speedKBps: kbps, detail: nil)
        }
        let detail: String
        if body > 0 {
            detail = result.timedOut ? "замерло на \(body) Б" : "получено \(body) Б"
        } else if result.timedOut {
            detail = "256 КБ: 0 Б, таймаут"
        } else if let err = result.error {
            detail = "256 КБ: \(err)"
        } else {
            detail = "256 КБ: 0 Б"
        }
        // TLS прошёл, но 256 КБ не дошли: частично (замерло на N Б) — «TLS ок
        // (заморозка <256 КБ)», ноль байт и таймаут после TLS — «Заморозка ТСПУ».
        if body > 0 || !result.timedOut {
            return CloudflareProbeOutcome(status: .tlsOnly, tcpMs: tcpMs, httpCode: traceCode,
                                          tunnelCode: tunnelCode, colo: colo, bytes: body,
                                          speedKBps: nil, detail: detail)
        }
        return CloudflareProbeOutcome(status: .frozen, tcpMs: tcpMs, httpCode: traceCode,
                                      tunnelCode: tunnelCode, colo: colo, bytes: body,
                                      speedKBps: nil, detail: detail)
    }

    private static func cancelledOutcome() -> CloudflareProbeOutcome {
        CloudflareProbeOutcome(status: .idle, tcpMs: nil, httpCode: nil, tunnelCode: nil,
                               colo: nil, bytes: 0, speedKBps: nil, detail: nil)
    }
}

// MARK: - Одно TLS-соединение к IP: NWConnection + SNI + разбор HTTP

/// Итог одного соединения (TLS + запрос).
struct CloudflareWireResult: Sendable {
    let tlsReady: Bool
    let bytes: Int        // всего принято байт (заголовки + тело)
    let head: Data        // первые ~2 КБ ответа (для разбора статуса/заголовков)
    let timedOut: Bool
    let error: String?
    let reachedGoal: Bool
    /// Сколько прошло от готовности TLS до конца обмена (для скорости КБ/с).
    let transferTime: TimeInterval
}

/// Разделяемое состояние одного соединения: все колбэки NWConnection и таймер
/// идут на одной последовательной очереди, поэтому гонок нет (замок — только
/// на «резюмировать continuation ровно один раз»).
private final class CloudflareWireState: @unchecked Sendable {
    private let lock = NSLock()
    private var resumed = false
    var tlsReady = false
    var bytes = 0
    var head = Data()
    var timedOut = false
    var error: String?
    var readyAt: Date?

    func claimResume() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if resumed { return false }
        resumed = true
        return true
    }
}

enum CloudflareTLSSession {
    static let headLimit = 2048
    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    /// Этап 2: TLS с SNI профиля + GET `/cdn-cgi/trace` → 200 + `colo`.
    /// Читает ответ, пока не появится `colo=` (или соединение не закроется).
    static func trace(ip: String, sni: String, host: String, path: String,
                      timeout: TimeInterval) async -> CloudflareWireResult {
        let safePath = path.hasPrefix("/") ? path : "/" + path
        let request = [
            "GET \(safePath) HTTP/1.1",
            "Host: \(host)",
            "User-Agent: \(userAgent)",
            "Accept: */*",
            "Accept-Language: ru,en;q=0.8",
            "Accept-Encoding: identity",
            "Connection: close",
            "", "",
        ].joined(separator: "\r\n")
        return await run(ip: ip, sni: sni, request: request, timeout: timeout) { head, _ in
            CloudflareTLSSession.parseHTTPStatus(head) == 200 && CloudflareTLSSession.parseColo(head) != nil
        }
    }

    /// Этап 3 (WS): настоящий WebSocket Upgrade на путь WS через этот IP.
    /// Успех — `HTTP/1.1 101 Switching Protocols` от xray_sr через туннель.
    static func webSocketUpgrade(ip: String, sni: String, host: String, path: String,
                                 timeout: TimeInterval) async -> CloudflareWireResult {
        let safePath = path.hasPrefix("/") ? path : "/" + path
        var keyBytes = [UInt8](repeating: 0, count: 16)
        for index in keyBytes.indices { keyBytes[index] = UInt8.random(in: 0...255) }
        let key = Data(keyBytes).base64EncodedString()
        let request = [
            "GET \(safePath) HTTP/1.1",
            "Host: \(host)",
            "Upgrade: websocket",
            "Connection: Upgrade",
            "Sec-WebSocket-Key: \(key)",
            "Sec-WebSocket-Version: 13",
            "User-Agent: \(userAgent)",
            "Accept-Encoding: identity",
            "", "",
        ].joined(separator: "\r\n")
        return await run(ip: ip, sni: sni, request: request, timeout: timeout) { head, _ in
            CloudflareTLSSession.parseHTTPStatus(head) != nil
        }
    }

    /// Этап 3 (XHTTP): HTTP-проба на путь `xh-…` — живой ответ xray.
    static func httpStatus(ip: String, sni: String, host: String, path: String,
                           timeout: TimeInterval) async -> CloudflareWireResult {
        let safePath = path.hasPrefix("/") ? path : "/" + path
        let request = [
            "GET \(safePath) HTTP/1.1",
            "Host: \(host)",
            "User-Agent: \(userAgent)",
            "Accept: */*",
            "Accept-Language: ru,en;q=0.8",
            "Accept-Encoding: identity",
            "Connection: close",
            "", "",
        ].joined(separator: "\r\n")
        return await run(ip: ip, sni: sni, request: request, timeout: timeout) { head, _ in
            CloudflareTLSSession.parseHTTPStatus(head) != nil
        }
    }

    /// Этап 4: скачивание `expected` байт тела с того же IP (256 КБ).
    static func download(ip: String, sni: String, host: String, path: String,
                         expected: Int, timeout: TimeInterval) async -> CloudflareWireResult {
        let request = [
            "GET \(path) HTTP/1.1",
            "Host: \(host)",
            "User-Agent: \(userAgent)",
            "Accept: */*",
            "Accept-Encoding: identity",
            "Connection: close",
            "", "",
        ].joined(separator: "\r\n")
        return await run(ip: ip, sni: sni, request: request, timeout: timeout) { head, total in
            CloudflareTLSSession.bodyBytes(head: head, total: total) >= expected
        }
    }

    /// Одно соединение: TCP → TLS (SNI) → отправка запроса → приём, пока
    /// `onData(head, total)` не вернёт `true` либо не сработает таймаут/ошибка.
    private static func run(ip: String, sni: String, request: String, timeout: TimeInterval,
                            onData: @escaping @Sendable (Data, Int) -> Bool) async -> CloudflareWireResult {
        let queue = DispatchQueue(label: "agh.cfscan.\(ip)", qos: .userInitiated)
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions, sni)
        // Проверяем проходимость пути, а не цепочку сертификатов: ТСПУ рвёт
        // соединение молча, сертификат не подменяет. SNI при этом настоящий.
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, _, complete in
            complete(true)
        }, queue)
        let params = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        guard let port = NWEndpoint.Port(rawValue: 443) else {
            return CloudflareWireResult(tlsReady: false, bytes: 0, head: Data(),
                                        timedOut: false, error: "port", reachedGoal: false, transferTime: 0)
        }
        let connection = NWConnection(host: NWEndpoint.Host(ip), port: port, using: params)
        let state = CloudflareWireState()
        let maxHead = headLimit

        return await withCheckedContinuation { (continuation: CheckedContinuation<CloudflareWireResult, Never>) in
            func finish(reachedGoal: Bool) {
                guard state.claimResume() else { return }
                connection.stateUpdateHandler = nil
                connection.cancel()
                let transfer = state.readyAt.map { Date().timeIntervalSince($0) } ?? 0
                continuation.resume(returning: CloudflareWireResult(tlsReady: state.tlsReady,
                                                                     bytes: state.bytes,
                                                                     head: state.head,
                                                                     timedOut: state.timedOut,
                                                                     error: state.error,
                                                                     reachedGoal: reachedGoal,
                                                                     transferTime: transfer))
            }

            func receiveLoop() {
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
                    if let data, !data.isEmpty {
                        state.bytes += data.count
                        if state.head.count < maxHead {
                            state.head.append(contentsOf: data.prefix(maxHead - state.head.count))
                        }
                        if onData(state.head, state.bytes) {
                            finish(reachedGoal: true)
                            return
                        }
                    }
                    if let error {
                        state.error = CloudflareTLSSession.describe(error)
                        finish(reachedGoal: false)
                        return
                    }
                    if isComplete {
                        finish(reachedGoal: false)
                        return
                    }
                    receiveLoop()
                }
            }

            connection.stateUpdateHandler = { connectionState in
                switch connectionState {
                case .ready:
                    state.tlsReady = true
                    state.readyAt = Date()
                    connection.send(content: Data(request.utf8), completion: .contentProcessed { sendError in
                        if let sendError {
                            state.error = CloudflareTLSSession.describe(sendError)
                            finish(reachedGoal: false)
                        } else {
                            receiveLoop()
                        }
                    })
                case .failed(let error):
                    state.error = CloudflareTLSSession.describe(error)
                    finish(reachedGoal: false)
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) {
                state.timedOut = true
                finish(reachedGoal: false)
            }
        }
    }

    /// Первая строка ответа «HTTP/1.1 404 …» → код (100…599).
    static func parseHTTPStatus(_ data: Data) -> Int? {
        guard let newline = data.firstIndex(of: 0x0A) else { return nil }
        guard let line = String(data: data[..<newline], encoding: .isoLatin1) else { return nil }
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2, parts[0].hasPrefix("HTTP/") else { return nil }
        guard let code = Int(parts[1]), (100...599).contains(code) else { return nil }
        return code
    }

    /// Длина блока заголовков (до пустой строки) в первых байтах ответа.
    static func headerLength(in head: Data) -> Int? {
        if let range = head.range(of: Data("\r\n\r\n".utf8)) {
            return head.distance(from: head.startIndex, to: range.upperBound)
        }
        if let range = head.range(of: Data("\n\n".utf8)) {
            return head.distance(from: head.startIndex, to: range.upperBound)
        }
        return nil
    }

    /// Сколько байт тела уже пришло (всего принято минус заголовки).
    static func bodyBytes(head: Data, total: Int) -> Int {
        guard let header = headerLength(in: head) else { return 0 }
        return max(0, total - header)
    }

    /// `colo=FRA` из тела ответа `/cdn-cgi/trace`.
    static func parseColo(_ head: Data) -> String? {
        guard let header = headerLength(in: head), head.count > header else { return nil }
        let body = Data(head.dropFirst(header))
        guard let text = String(data: body, encoding: .utf8) else { return nil }
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = String(rawLine).trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("colo=") {
                let value = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                return value.isEmpty ? nil : value.uppercased()
            }
        }
        return nil
    }

    private static func describe(_ error: Error) -> String {
        if let nw = error as? NWError {
            switch nw {
            case .posix(let code): return "posix \(code.rawValue)"
            case .dns(let code): return "dns \(code)"
            case .tls(let status): return "tls \(status)"
            default: return "\(nw)"
            }
        }
        return "\(error)"
    }
}

// MARK: - Модель экрана: выборка, очередь, прогресс

/// Режим сканирования: быстрый (50 случайных IP) или глубокий (до 250,
/// автостоп на 5 реально живых). Вынесен из @MainActor-модели, чтобы
/// свободно использоваться в @State экрана.
enum CloudflareScanMode: String, CaseIterable, Identifiable {
    case fast
    case deep
    var id: String { rawValue }
    var shortTitle: String { self == .fast ? "Быстрый · 50" : "Глубокий · до 250" }
    var title: String { self == .fast ? "Быстрый скан" : "Глубокий скан" }
    var subtitle: String { self == .fast ? "50 случайных IP" : "до 250 IP · автостоп на 5 живых" }
    var target: Int { self == .fast ? 50 : 250 }
    var aliveTarget: Int? { self == .deep ? 5 : nil }
}

@MainActor
final class CloudflareScanModel: ObservableObject {

    @Published private(set) var entries: [CloudflareScanEntry] = []
    @Published private(set) var isScanning = false
    @Published private(set) var stopNote: String?
    @Published var selectedIP: String?
    @Published private(set) var transport: CloudflareTransport = .ws

    private var config = CloudflareProbeConfig()
    private var indexByIP: [String: Int] = [:]
    private var scanTask: Task<Void, Never>?
    private var runID = UUID()
    private var selectionLocked = false
    private var lastMode: CloudflareScanMode = .fast

    // MARK: Сводка

    var checkedCount: Int {
        entries.reduce(0) { partial, entry in
            partial + ((entry.status == .idle || entry.status == .checking) ? 0 : 1)
        }
    }
    var aliveCount: Int {
        entries.reduce(0) { $0 + ($1.status.isAlive ? 1 : 0) }
    }
    var totalCount: Int { entries.count }

    /// Самый быстрый живой адрес (по TCP-задержке).
    var bestAliveIP: String? {
        let alive = entries.enumerated().filter { $0.element.status.isAlive }
        let sorted = alive.sorted { a, b in
            let am = a.element.tcpMs ?? Int.max
            let bm = b.element.tcpMs ?? Int.max
            if am != bm { return am < bm }
            return a.offset < b.offset
        }
        guard let first = sorted.first else { return nil }
        return first.element.ip
    }

    /// Живые (WS 101 / TLS + 256 КБ) — сверху по задержке, дальше «TLS ок»,
    /// проверяемые, ожидающие и отсеянные (заморозка/ошибка WS/таймаут).
    var sortedEntries: [CloudflareScanEntry] {
        entries.enumerated()
            .sorted { a, b in
                let ra = rank(a.element.status), rb = rank(b.element.status)
                if ra != rb { return ra < rb }
                let am = a.element.tcpMs ?? Int.max
                let bm = b.element.tcpMs ?? Int.max
                if am != bm { return am < bm }
                return a.offset < b.offset
            }
            .map { $0.element }
    }

    private func rank(_ status: CloudflareIPStatus) -> Int {
        switch status {
        case .aliveWS, .alive: return 0
        case .tlsOnly: return 1
        case .checking: return 2
        case .idle: return 3
        case .frozen: return 4
        case .wsError: return 5
        case .tcpTimeout: return 6
        case .tlsError: return 7
        }
    }

    // MARK: Настройка с роутера

    /// Профиль выбранного транспорта с роутера (`cf_ips?transport=ws|xhttp`).
    func configure(transport: CloudflareTransport, sni: String, host: String, path: String) {
        self.transport = transport
        config.transport = transport
        config.sni = sni
        config.host = host.isEmpty ? sni : host
        let p = path.isEmpty ? "/" : path
        config.tunnelPath = p.hasPrefix("/") ? p : "/" + p
    }

    /// Переключатель WS/XHTTP: старые результаты другого транспорта сбрасываются.
    func setTransport(_ next: CloudflareTransport) {
        guard transport != next else { return }
        if isScanning { stop() }
        transport = next
        config.transport = next
        resetResults()
    }

    private func resetResults() {
        for index in entries.indices {
            entries[index].status = .idle
            entries[index].tcpMs = nil
            entries[index].httpCode = nil
            entries[index].tunnelCode = nil
            entries[index].colo = nil
            entries[index].bytes = 0
            entries[index].speedKBps = nil
            entries[index].errorDetail = nil
        }
        stopNote = nil
        selectedIP = nil
        selectionLocked = false
    }

    /// Стартовый список — 4 базовых адреса с роутера (`cf_ips`); уже
    /// сгенерированные адреса сохраняются следом.
    func setBase(_ edges: [CloudflareEdge]) {
        let baseIPs = edges.map(\.ip)
        let baseSet = Set(baseIPs)
        var next: [CloudflareScanEntry] = []
        for ip in baseIPs {
            if let old = entries.first(where: { $0.ip == ip && $0.isBase }) {
                next.append(old)
            } else {
                next.append(CloudflareScanEntry(ip: ip, subnet: "роутер", priority: false,
                                                note: "базовый", isBase: true))
            }
        }
        next.append(contentsOf: entries.filter { !$0.isBase && !baseSet.contains($0.ip) })
        entries = next
        rebuildIndex()
        if let sel = selectedIP, indexByIP[sel] == nil { selectedIP = nil }
    }

    // MARK: Действия

    /// «Быстрый скан» / «Глубокий скан» / «Новая выборка»: свежая случайная
    /// выборка выбранного режима (базовые 4 адреса — первыми) и запуск.
    func start(mode: CloudflareScanMode) {
        if isScanning { stop() }
        lastMode = mode
        let baseEntries = entries.filter(\.isBase).map { entry -> CloudflareScanEntry in
            var copy = entry
            copy.status = .idle
            copy.tcpMs = nil
            copy.httpCode = nil
            copy.tunnelCode = nil
            copy.colo = nil
            copy.bytes = 0
            copy.speedKBps = nil
            copy.errorDetail = nil
            return copy
        }
        var used = Set(entries.map(\.ip))
        baseEntries.forEach { _ = used.insert($0.ip) }
        let sample = CloudflareIPPool.sample(count: mode.target, excluding: used)
        var next = baseEntries
        next.append(contentsOf: sample.map {
            CloudflareScanEntry(ip: $0.ip, subnet: $0.subnet, priority: $0.priority,
                                note: $0.note, isBase: false)
        })
        entries = next
        rebuildIndex()
        selectedIP = nil
        selectionLocked = false
        stopNote = nil
        launch(ids: entries.map(\.ip), aliveTarget: mode.aliveTarget)
    }

    /// «Ещё 50»: добавить 50 новых случайных адресов и проверить их.
    func addMore(count: Int = 50) {
        guard !isScanning else { return }
        let mode = lastMode
        var used = Set(entries.map(\.ip))
        let sample = CloudflareIPPool.sample(count: count, excluding: used)
        guard !sample.isEmpty else { return }
        sample.forEach { _ = used.insert($0.ip) }
        let firstNew = entries.count
        entries.append(contentsOf: sample.map {
            CloudflareScanEntry(ip: $0.ip, subnet: $0.subnet, priority: $0.priority,
                                note: $0.note, isBase: false)
        })
        rebuildIndex()
        stopNote = nil
        let ids = entries[firstNew...].map(\.ip)
        // В глубоком режиме — автостоп после 5 новых живых сверх уже найденных.
        let target: Int? = (mode == .deep) ? (aliveCount + 5) : nil
        launch(ids: ids, aliveTarget: target)
    }

    /// «Стоп»: прервать скан (результаты в полёте игнорируются).
    func stop() {
        guard isScanning else { return }
        runID = UUID()
        scanTask?.cancel()
        scanTask = nil
        isScanning = false
        stopNote = "остановлено вручную"
        for index in entries.indices where entries[index].status == .checking {
            entries[index].status = .idle
        }
    }

    func select(_ ip: String) {
        selectedIP = ip
        selectionLocked = true
    }

    // MARK: Очередь проверок

    private func rebuildIndex() {
        var map: [String: Int] = [:]
        for (index, entry) in entries.enumerated() { map[entry.ip] = index }
        indexByIP = map
    }

    private func launch(ids: [String], aliveTarget: Int?) {
        guard !ids.isEmpty else { return }
        let myRun = UUID()
        runID = myRun
        isScanning = true
        let cfg = config
        scanTask = Task { [weak self] in
            await self?.runProbes(ids: ids, config: cfg, aliveTarget: aliveTarget, run: myRun)
        }
    }

    private func runProbes(ids: [String], config: CloudflareProbeConfig,
                           aliveTarget: Int?, run: UUID) async {
        var cursor = 0
        var active = 0
        await withTaskGroup(of: (String, CloudflareProbeOutcome).self) { group in
            // Вложенная функция по умолчанию nonisolated — помечаем @MainActor,
            // чтобы она могла трогать entries/indexByIP модели.
            @MainActor func fill() {
                while active < CloudflareProbe.maxConcurrent && cursor < ids.count {
                    let ip = ids[cursor]
                    cursor += 1
                    if let idx = indexByIP[ip] {
                        entries[idx].status = .checking
                    }
                    active += 1
                    group.addTask {
                        let outcome = await CloudflareProbe.probe(ip: ip, config: config)
                        return (ip, outcome)
                    }
                }
            }
            fill()
            while active > 0 {
                guard let pair = await group.next() else { break }
                let ip = pair.0
                let outcome = pair.1
                active -= 1
                guard runID == run else {
                    group.cancelAll()
                    return
                }
                apply(outcome, to: ip, autoSelect: !selectionLocked)
                if let target = aliveTarget, aliveCount >= target {
                    stopNote = "автостоп: найдено \(target) живых"
                    isScanning = false
                    group.cancelAll()
                    return
                }
                fill()
            }
        }
        if runID == run {
            isScanning = false
            if stopNote == nil {
                stopNote = aliveCount > 0 ? "скан завершён" : "живых не найдено"
            }
        }
    }

    private func apply(_ outcome: CloudflareProbeOutcome, to ip: String, autoSelect: Bool) {
        guard let idx = indexByIP[ip] else { return }
        if outcome.status == .idle {
            // Проверка отменена до старта — возвращаем в очередь.
            entries[idx].status = .idle
            return
        }
        entries[idx].status = outcome.status
        entries[idx].tcpMs = outcome.tcpMs
        entries[idx].httpCode = outcome.httpCode
        entries[idx].tunnelCode = outcome.tunnelCode
        entries[idx].colo = outcome.colo
        entries[idx].bytes = outcome.bytes
        entries[idx].speedKBps = outcome.speedKBps
        entries[idx].errorDetail = outcome.detail
        if outcome.status.isAlive, autoSelect, let best = bestAliveIP {
            selectedIP = best
        }
    }
}

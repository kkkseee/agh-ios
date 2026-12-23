import Foundation
import Combine
import Network
import Security

// MARK: - v6.23: сквозной VLESS-внутри-WebSocket сканер живых адресов Cloudflare
//
// ТСПУ на московском LTE пропускает TCP-рукопожатие к Cloudflare, поэтому
// у адреса для WS всего три честных этапа (и ни одного похода на
// speed.cloudflare.com напрямую — всё внутри туннеля Flint 4):
//   1) TCP :443 (таймаут 2 с) + настоящий TLS с SNI = host из `cf_ips`
//      (домен приходит с роутера в ответе `cf_ips`, в исходниках его нет);
//   2) настоящий WebSocket Upgrade (`HTTP 101`) на путь из `cf_ips` (/ws-sr)
//      с `Sec-WebSocket-Key`, `Sec-WebSocket-Version: 13`, `Host` → 101 значит,
//      что запрос дошёл до xray_sr через туннель;
//   3) прямо в этом же открытом WebSocket (RFC 6455 masked client frames)
//      минимальный VLESS v0 заголовок (UUID из ответа `cf_ips` в памяти,
//      TCP, domain `speed.cloudflare.com`:80) + HTTP `GET /__down?bytes=524288`:
//      xray_sr отвечает VLESS `[0x00, 0x00]` и ≥ 512 КБ тела — статус
//      «Жив (VLESS + 512 КБ)», пинг = TTFB внутри VLESS и КБ/с.
// Для XHTTP остаётся прежний 4-этапный тест (TCP → TLS /cdn-cgi/trace →
// HTTP-проба → 256 КБ) — там путь напрямую, без VLESS-заголовка.
// Всё строго на фоне (Task group, ≤ 5 параллельных проверок).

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
    case aliveVLESS        // WS: «Жив (VLESS + 512 КБ)»
    case wsOnly            // WS: «WS ок (заморозка <512 КБ)»
    case vlessError        // WS: «Ошибка VLESS»
    case alive             // XHTTP: «Жив (TLS + 256 КБ)»
    case tlsOnly           // XHTTP: «TLS ок (заморозка <256 КБ)»
    case frozen            // «Заморозка ТСПУ»
    case wsError           // «Ошибка WS»
    case tcpTimeout        // «Таймаут TCP»
    case tlsError          // «Ошибка TLS»

    var label: String {
        switch self {
        case .idle: return "ожидает"
        case .checking: return "проверяется…"
        case .aliveVLESS: return "Жив (VLESS + 512 КБ)"
        case .wsOnly: return "WS ок (заморозка <512 КБ)"
        case .vlessError: return "Ошибка VLESS"
        case .alive: return "Жив (TLS + 256 КБ)"
        case .tlsOnly: return "TLS ок (заморозка <256 КБ)"
        case .frozen: return "Заморозка ТСПУ"
        case .wsError: return "Ошибка WS"
        case .tcpTimeout: return "Таймаут TCP"
        case .tlsError: return "Ошибка TLS"
        }
    }

    var isAlive: Bool { self == .aliveVLESS || self == .alive }
    var passedTLS: Bool {
        switch self {
        case .aliveVLESS, .alive, .tlsOnly, .wsOnly: return true
        default: return false
        }
    }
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
    var ttfbMs: Int? = nil        // этап 3 (WS): TTFB внутри VLESS
    var httpCode: Int? = nil      // этап 2: код ответа `/cdn-cgi/trace` (XHTTP) / HTTP внутри VLESS (WS)
    var tunnelCode: Int? = nil    // этап 3: 101 для WS / код ответа xray для XHTTP
    var colo: String? = nil       // этап 2: код площадки Cloudflare (FRA, ARN, DME…)
    var bytes: Int = 0            // этап 4/3: сколько байт тела скачано
    var speedKBps: Double? = nil  // этап 4/3: реальная скорость КБ/с
    var errorDetail: String? = nil

    var id: String { ip }
}

/// Параметры проверки (SNI/Host/путь/UUID берутся из ответа роутера `/cgi-bin/cf_ips`).
struct CloudflareProbeConfig: Sendable {
    var transport: CloudflareTransport = .ws
    var sni: String = ""
    var host: String = ""
    /// Путь туннеля до xray_sr: `/ws-sr` для WS или `/xh-…` для XHTTP.
    var tunnelPath: String = "/"
    /// v6.23: этап 2 — trace на настоящем домене профиля (SNI = Host = домен профиля).
    var tracePath: String = "/cdn-cgi/trace"
    /// v6.23: UUID из ответа `cf_ips` — только в памяти, для VLESS-запроса.
    var uuid: String = ""
    /// v6.23 (WS): что просим внутри туннеля — HTTP :80 к speed.cloudflare.com.
    var vlessHost: String = "speed.cloudflare.com"
    var vlessPort: Int = 80
    var vlessPath: String = "/__down?bytes=524288"
    var vlessBytes: Int = 524288
    /// XHTTP: большой ответ с того же IP (256 КБ, а не 32 КБ).
    var dataHost: String = "speed.cloudflare.com"
    var dataPath: String = "/__down?bytes=262144"
    var dataBytes: Int = 262144
    var tcpTimeout: TimeInterval = 2
    var tlsTimeout: TimeInterval = 4
    var wsTimeout: TimeInterval = 4
    var vlessTimeout: TimeInterval = 6
    var httpTimeout: TimeInterval = 4
    var dataTimeout: TimeInterval = 5
}

/// Результат проверки одного IP.
struct CloudflareProbeOutcome: Sendable {
    let status: CloudflareIPStatus
    let tcpMs: Int?
    let httpCode: Int?
    let tunnelCode: Int?
    let colo: String?
    let bytes: Int
    let speedKBps: Double?
    let ttfbMs: Int?
    let detail: String?

    init(status: CloudflareIPStatus, tcpMs: Int?, httpCode: Int?, tunnelCode: Int?, colo: String?,
         bytes: Int, speedKBps: Double?, ttfbMs: Int? = nil, detail: String?) {
        self.status = status
        self.tcpMs = tcpMs
        self.httpCode = httpCode
        self.tunnelCode = tunnelCode
        self.colo = colo
        self.bytes = bytes
        self.speedKBps = speedKBps
        self.ttfbMs = ttfbMs
        self.detail = detail
    }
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

        switch config.transport {
        case .ws:
            // v6.23: для WS — ни одного прямого обращения к speed.cloudflare.com:
            // одно соединение TCP+TLS (SNI из cf_ips) → WebSocket Upgrade 101 →
            // VLESS-запрос внутри этого же WebSocket → ≥ 512 КБ через туннель.
            guard let uuidBytes = CloudflareLinkBuilder.uuidBytes(from: config.uuid) else {
                return CloudflareProbeOutcome(status: .vlessError, tcpMs: tcpMs, httpCode: nil, tunnelCode: nil,
                                              colo: nil, bytes: 0, speedKBps: nil, detail: "нет UUID с роутера")
            }
            let result = await CloudflareTLSSession.vlessWebSocket(
                ip: ip, sni: config.sni, host: config.host, path: config.tunnelPath,
                uuid: uuidBytes, vlessHost: config.vlessHost, vlessPort: config.vlessPort,
                vlessPath: config.vlessPath, goal: config.vlessBytes,
                tlsTimeout: config.tlsTimeout,
                handshakeTimeout: config.wsTimeout, vlessTimeout: config.vlessTimeout)
            if Task.isCancelled { return cancelled }

            guard result.tlsReady else {
                let detail = result.timedOut ? "TLS не ответил" : (result.error ?? "TLS не установился")
                return CloudflareProbeOutcome(status: result.timedOut ? .frozen : .tlsError, tcpMs: tcpMs,
                                              httpCode: nil, tunnelCode: nil, colo: nil, bytes: 0,
                                              speedKBps: nil, detail: detail)
            }
            guard let wsCode = result.wsStatus else {
                // TCP и TLS прошли, а ответа на WebSocket Upgrade нет.
                if result.timedOut {
                    return CloudflareProbeOutcome(status: .frozen, tcpMs: tcpMs, httpCode: nil,
                                                  tunnelCode: nil, colo: nil, bytes: 0, speedKBps: nil,
                                                  detail: "WS таймаут после TLS")
                }
                return CloudflareProbeOutcome(status: .wsError, tcpMs: tcpMs, httpCode: nil, tunnelCode: nil,
                                              colo: nil, bytes: 0, speedKBps: nil,
                                              detail: result.error.map { "WS сброс: \($0)" } ?? "WS закрыт без ответа")
            }
            guard wsCode == 101 else {
                return CloudflareProbeOutcome(status: .wsError, tcpMs: tcpMs, httpCode: nil, tunnelCode: wsCode,
                                              colo: nil, bytes: 0, speedKBps: nil,
                                              detail: "WS HTTP \(wsCode), не 101")
            }
            let ttfbMs = result.ttfb.map { max(0, Int(($0 * 1000).rounded())) }
            if result.reachedGoal, result.vlessHeaderOK {
                let seconds = max(0.001, result.transferTime)
                let kbps = Double(result.bodyBytes) / 1024.0 / seconds
                return CloudflareProbeOutcome(status: .aliveVLESS, tcpMs: tcpMs, httpCode: result.httpStatus,
                                              tunnelCode: 101, colo: nil, bytes: result.bodyBytes,
                                              speedKBps: kbps, ttfbMs: ttfbMs, detail: nil)
            }
            if !result.vlessHeaderOK {
                let detail: String
                if result.vlessHeaderSeen {
                    detail = "VLESS ответ 0x\(result.vlessHeaderHex), не 0x0000"
                } else if result.timedOut {
                    // WS 101 прошёл, но VLESS не ответил вовсе — заморозка после WS.
                    return CloudflareProbeOutcome(status: .wsOnly, tcpMs: tcpMs, httpCode: result.httpStatus,
                                                  tunnelCode: 101, colo: nil, bytes: 0, speedKBps: nil,
                                                  ttfbMs: ttfbMs, detail: "VLESS: 0 Б, таймаут")
                } else {
                    detail = result.error.map { "VLESS сброс: \($0)" } ?? "VLESS закрыт без ответа"
                }
                return CloudflareProbeOutcome(status: .vlessError, tcpMs: tcpMs, httpCode: result.httpStatus,
                                              tunnelCode: 101, colo: nil, bytes: result.bodyBytes,
                                              speedKBps: nil, ttfbMs: ttfbMs, detail: detail)
            }
            // VLESS [0x00, 0x00] есть, но 512 КБ не дошли — заморозка/обрыв.
            let detail: String
            if result.bodyBytes > 0 {
                detail = result.timedOut ? "замерло на \(result.bodyBytes / 1024) КБ"
                                         : "получено \(result.bodyBytes / 1024) КБ"
            } else if result.timedOut {
                detail = "512 КБ: 0 Б, таймаут"
            } else {
                detail = "512 КБ: 0 Б"
            }
            return CloudflareProbeOutcome(status: .wsOnly, tcpMs: tcpMs, httpCode: result.httpStatus,
                                          tunnelCode: 101, colo: nil, bytes: result.bodyBytes,
                                          speedKBps: nil, ttfbMs: ttfbMs, detail: detail)

        case .xhttp:
            // XHTTP: прежний 4-этапный тест (TCP → TLS /cdn-cgi/trace → HTTP-проба → 256 КБ).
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

    /// XHTTP этап 4 — скачивание 256 КБ с того же IP (`speed.cloudflare.com`).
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

/// v6.23: итог одного соединения VLESS-внутри-WebSocket (этапы 1–3 для WS).
struct CloudflareVLESSSessionResult: Sendable {
    let tlsReady: Bool
    let wsStatus: Int?
    let vlessHeaderSeen: Bool
    let vlessHeaderOK: Bool
    let vlessHeaderHex: String
    let httpStatus: Int?
    let bodyBytes: Int
    let ttfb: TimeInterval?
    let transferTime: TimeInterval
    let timedOut: Bool
    let error: String?
    let reachedGoal: Bool
}

/// Состояние одного VLESS+WS соединения (вся работа идёт на одной очереди NWConnection).
private final class CloudflareWSState: @unchecked Sendable {
    private let lock = NSLock()
    private var resumed = false
    var tlsReady = false
    var wsStatus: Int?
    var handshakeDone = false
    var vlessSentAt: Date?
    var vlessHeaderSeen = false
    var vlessHeaderOK = false
    var vlessHeaderHex = ""
    var httpStatus: Int?
    var payloadTotal = 0
    var httpHeaderLen: Int?
    var bodyBytes = 0
    var firstByteAt: Date?
    var timedOut = false
    var error: String?
    var reachedGoal = false
    var finished = false
    var handshakeBuf: [UInt8] = []
    var wsBuf: [UInt8] = []
    var hdrBuf: [UInt8] = []
    var vlessHdrDone = false
    var payloadHead: [UInt8] = []

    func claimResume() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if resumed { return false }
        resumed = true
        return true
    }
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

    // MARK: - v6.23: VLESS-внутри-WebSocket (этапы 1–3 для WS)

    /// Одно соединение: TCP+TLS с SNI из `cf_ips` → WebSocket Upgrade (нужен
    /// HTTP 101) → внутри этого же WebSocket — VLESS v0 запрос (masked frames)
    /// к `vlessHost:vlessPort` + HTTP GET и приём ≥ `goal` байт тела.
    static func vlessWebSocket(ip: String, sni: String, host: String, path: String,
                               uuid: [UInt8], vlessHost: String, vlessPort: Int,
                               vlessPath: String, goal: Int,
                               tlsTimeout: TimeInterval,
                               handshakeTimeout: TimeInterval,
                               vlessTimeout: TimeInterval) async -> CloudflareVLESSSessionResult {
        let queue = DispatchQueue(label: "agh.cfwsvless.\(ip)", qos: .userInitiated)
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions, sni)
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, _, complete in
            complete(true)
        }, queue)
        let params = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        guard let port = NWEndpoint.Port(rawValue: 443) else {
            return CloudflareVLESSSessionResult(tlsReady: false, wsStatus: nil, vlessHeaderSeen: false,
                                                vlessHeaderOK: false, vlessHeaderHex: "", httpStatus: nil,
                                                bodyBytes: 0, ttfb: nil, transferTime: 0,
                                                timedOut: false, error: "port", reachedGoal: false)
        }
        let connection = NWConnection(host: NWEndpoint.Host(ip), port: port, using: params)
        let state = CloudflareWSState()
        let safePath = path.hasPrefix("/") ? path : "/" + path

        var keyBytes = [UInt8](repeating: 0, count: 16)
        for index in keyBytes.indices { keyBytes[index] = UInt8.random(in: 0...255) }
        let wsKey = Data(keyBytes).base64EncodedString()
        let upgradeRequest = [
            "GET \(safePath) HTTP/1.1",
            "Host: \(host)",
            "Upgrade: websocket",
            "Connection: Upgrade",
            "Sec-WebSocket-Key: \(wsKey)",
            "Sec-WebSocket-Version: 13",
            "User-Agent: \(userAgent)",
            "Accept-Encoding: identity",
            "", "",
        ].joined(separator: "\r\n")

        // VLESS v0 request header: version(0x00) + UUID(16) + addons len(0) +
        // command TCP(0x01) + port(2 байта BE) + addrType domain(0x02) + len + домен,
        // сразу за ним — обычный HTTP-запрос GET /__down?bytes=524288.
        let vlessHTTP = "GET \(vlessPath) HTTP/1.1\r\nHost: \(vlessHost)\r\nConnection: close\r\n\r\n"
        var vlessRequest = Data([0x00])
        vlessRequest.append(contentsOf: uuid)
        vlessRequest.append(0x00)
        vlessRequest.append(0x01)
        vlessRequest.append(UInt8((vlessPort >> 8) & 0xFF))
        vlessRequest.append(UInt8(vlessPort & 0xFF))
        let domainBytes = Array(vlessHost.utf8)
        vlessRequest.append(0x02)
        vlessRequest.append(UInt8(domainBytes.count))
        vlessRequest.append(contentsOf: domainBytes)
        vlessRequest.append(contentsOf: Data(vlessHTTP.utf8))
        let vlessFrame = CloudflareTLSSession.maskedWSFrame(opcode: 0x02, payload: vlessRequest)

        return await withCheckedContinuation { (continuation: CheckedContinuation<CloudflareVLESSSessionResult, Never>) in
            func finish() {
                guard state.claimResume() else { return }
                state.finished = true
                connection.stateUpdateHandler = nil
                connection.cancel()
                let now = Date()
                let ttfb: TimeInterval?
                if let first = state.firstByteAt, let sent = state.vlessSentAt {
                    ttfb = first.timeIntervalSince(sent)
                } else {
                    ttfb = nil
                }
                let transfer = state.firstByteAt.map { now.timeIntervalSince($0) } ?? 0
                continuation.resume(returning: CloudflareVLESSSessionResult(
                    tlsReady: state.tlsReady,
                    wsStatus: state.wsStatus,
                    vlessHeaderSeen: state.vlessHeaderSeen,
                    vlessHeaderOK: state.vlessHeaderOK,
                    vlessHeaderHex: state.vlessHeaderHex,
                    httpStatus: state.httpStatus,
                    bodyBytes: state.bodyBytes,
                    ttfb: ttfb,
                    transferTime: transfer,
                    timedOut: state.timedOut,
                    error: state.error,
                    reachedGoal: state.reachedGoal))
            }

            func consumeData(_ bytes: [UInt8]) {
                guard !bytes.isEmpty else { return }
                if state.firstByteAt == nil { state.firstByteAt = Date() }
                state.payloadTotal += bytes.count
                if state.payloadHead.count < 2048 {
                    let room = 2048 - state.payloadHead.count
                    state.payloadHead.append(contentsOf: bytes.prefix(room))
                }
                if state.httpHeaderLen == nil,
                   let headerLen = CloudflareTLSSession.headerEnd(inBytes: state.payloadHead) {
                    state.httpHeaderLen = headerLen
                    state.httpStatus = CloudflareTLSSession.parseHTTPStatus(Data(state.payloadHead.prefix(min(headerLen, 256))))
                }
                let body = max(0, state.payloadTotal - (state.httpHeaderLen ?? 0))
                state.bodyBytes = body
                if body >= goal {
                    state.reachedGoal = true
                    finish()
                }
            }

            func handlePayload(_ payload: [UInt8]) {
                if state.vlessHdrDone {
                    consumeData(payload)
                    return
                }
                state.hdrBuf.append(contentsOf: payload)
                guard state.hdrBuf.count >= 2 else { return }
                let version = state.hdrBuf[0]
                let addonsLen = Int(state.hdrBuf[1])
                if !state.vlessHeaderSeen {
                    state.vlessHeaderSeen = true
                    state.vlessHeaderHex = String(format: "%02x%02x", version, addonsLen)
                    state.vlessHeaderOK = (version == 0)
                }
                if version != 0 {
                    state.error = "VLESS версия \(version)"
                    finish()
                    return
                }
                let need = 2 + addonsLen
                guard state.hdrBuf.count >= need else { return }
                let rest = Array(state.hdrBuf[need...])
                state.hdrBuf.removeAll(keepingCapacity: true)
                state.vlessHdrDone = true
                if !rest.isEmpty { consumeData(rest) }
            }

            func processWSFrames() {
                while state.wsBuf.count >= 2 {
                    let b0 = state.wsBuf[0]
                    let b1 = state.wsBuf[1]
                    let opcode = b0 & 0x0F
                    let masked = (b1 & 0x80) != 0
                    var len = Int(b1 & 0x7F)
                    var offset = 2
                    if len == 126 {
                        if state.wsBuf.count < 4 { return }
                        len = Int(state.wsBuf[2]) << 8 | Int(state.wsBuf[3])
                        offset = 4
                    } else if len == 127 {
                        if state.wsBuf.count < 10 { return }
                        var value: UInt64 = 0
                        for index in 2..<10 { value = (value << 8) | UInt64(state.wsBuf[index]) }
                        if value > 8 * 1024 * 1024 {
                            state.error = "WS фрейм > 8 МБ"
                            finish()
                            return
                        }
                        len = Int(value)
                        offset = 10
                    }
                    var maskKey: [UInt8] = []
                    if masked {
                        if state.wsBuf.count < offset + 4 { return }
                        maskKey = Array(state.wsBuf[offset..<(offset + 4)])
                        offset += 4
                    }
                    if state.wsBuf.count < offset + len { return }
                    var payload = Array(state.wsBuf[offset..<(offset + len)])
                    state.wsBuf.removeFirst(offset + len)
                    if masked {
                        for index in payload.indices { payload[index] ^= maskKey[index % 4] }
                    }
                    switch opcode {
                    case 0x09: // ping → pong (тоже masked)
                        let pong = CloudflareTLSSession.maskedWSFrame(opcode: 0x0A, payload: Data(payload))
                        connection.send(content: pong, completion: .contentProcessed { _ in })
                    case 0x08: // close
                        finish()
                        return
                    case 0x02, 0x00, 0x01: // binary / continuation / text
                        handlePayload(payload)
                        if state.finished { return }
                    default:
                        break
                    }
                }
            }

            func ingest(_ data: Data) {
                let bytes = [UInt8](data)
                if !state.handshakeDone {
                    state.handshakeBuf.append(contentsOf: bytes)
                    guard let headerLen = CloudflareTLSSession.headerEnd(inBytes: state.handshakeBuf) else {
                        if state.handshakeBuf.count > 8192 {
                            state.error = "ответ WS слишком длинный"
                            finish()
                        }
                        return
                    }
                    let headerBytes = Array(state.handshakeBuf.prefix(headerLen))
                    let rest = Array(state.handshakeBuf.dropFirst(headerLen))
                    state.handshakeBuf.removeAll(keepingCapacity: false)
                    let code = CloudflareTLSSession.parseHTTPStatus(Data(headerBytes.prefix(256)))
                    state.wsStatus = code
                    guard code == 101 else {
                        finish()
                        return
                    }
                    state.handshakeDone = true
                    state.vlessSentAt = Date()
                    queue.asyncAfter(deadline: .now() + vlessTimeout) {
                        if !state.finished {
                            state.timedOut = true
                            finish()
                        }
                    }
                    connection.send(content: vlessFrame, completion: .contentProcessed { sendError in
                        if let sendError {
                            state.error = CloudflareTLSSession.describe(sendError)
                            finish()
                        }
                    })
                    if !rest.isEmpty {
                        state.wsBuf.append(contentsOf: rest)
                        processWSFrames()
                    }
                    return
                }
                state.wsBuf.append(contentsOf: bytes)
                processWSFrames()
            }

            func receiveLoop() {
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
                    if state.finished { return }
                    if let data, !data.isEmpty { ingest(data) }
                    if state.finished { return }
                    if let error {
                        state.error = CloudflareTLSSession.describe(error)
                        finish()
                        return
                    }
                    if isComplete {
                        finish()
                        return
                    }
                    receiveLoop()
                }
            }

            connection.stateUpdateHandler = { connectionState in
                switch connectionState {
                case .ready:
                    state.tlsReady = true
                    connection.send(content: Data(upgradeRequest.utf8), completion: .contentProcessed { sendError in
                        if let sendError {
                            state.error = CloudflareTLSSession.describe(sendError)
                            finish()
                        } else {
                            receiveLoop()
                        }
                    })
                    queue.asyncAfter(deadline: .now() + handshakeTimeout) {
                        if !state.handshakeDone && !state.finished {
                            state.timedOut = true
                            finish()
                        }
                    }
                case .failed(let error):
                    state.error = CloudflareTLSSession.describe(error)
                    finish()
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + tlsTimeout) {
                if !state.tlsReady && !state.finished {
                    state.timedOut = true
                    finish()
                }
            }
        }
    }

    /// RFC 6455: клиентский фрейм с маской (MASK=1) — binary 0x02 / pong 0x0A.
    static func maskedWSFrame(opcode: UInt8, payload: Data) -> Data {
        var frame = Data()
        frame.append(0x80 | opcode)
        var maskKey = [UInt8](repeating: 0, count: 4)
        for index in maskKey.indices { maskKey[index] = UInt8.random(in: 0...255) }
        let count = payload.count
        if count < 126 {
            frame.append(0x80 | UInt8(count))
        } else if count < 65536 {
            frame.append(0x80 | 126)
            frame.append(UInt8((count >> 8) & 0xFF))
            frame.append(UInt8(count & 0xFF))
        } else {
            frame.append(0x80 | 127)
            let value = UInt64(count)
            for shift in stride(from: 56, through: 0, by: -8) {
                frame.append(UInt8((value >> UInt64(shift)) & 0xFF))
            }
        }
        frame.append(contentsOf: maskKey)
        let bytes = [UInt8](payload)
        var masked = [UInt8](repeating: 0, count: count)
        for index in 0..<count { masked[index] = bytes[index] ^ maskKey[index % 4] }
        frame.append(contentsOf: masked)
        return frame
    }

    /// Конец блока HTTP-заголовков (`\r\n\r\n`, запасной вариант `\n\n`) в байтах.
    static func headerEnd(inBytes bytes: [UInt8]) -> Int? {
        if bytes.count >= 4 {
            var index = 0
            while index + 3 < bytes.count {
                if bytes[index] == 13, bytes[index + 1] == 10,
                   bytes[index + 2] == 13, bytes[index + 3] == 10 {
                    return index + 4
                }
                index += 1
            }
        }
        if bytes.count >= 2 {
            var index = 0
            while index + 1 < bytes.count {
                if bytes[index] == 10, bytes[index + 1] == 10 { return index + 2 }
                index += 1
            }
        }
        return nil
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

    /// Самый быстрый живой адрес (по TTFB внутри VLESS, иначе TCP-задержке).
    var bestAliveIP: String? {
        let alive = entries.enumerated().filter { $0.element.status.isAlive }
        let sorted = alive.sorted { a, b in
            let am = latency(a.element)
            let bm = latency(b.element)
            if am != bm { return am < bm }
            return a.offset < b.offset
        }
        guard let first = sorted.first else { return nil }
        return first.element.ip
    }

    private func latency(_ entry: CloudflareScanEntry) -> Int {
        entry.ttfbMs ?? entry.tcpMs ?? Int.max
    }

    /// Живые (VLESS + 512 КБ / TLS + 256 КБ) — сверху по задержке, дальше «WS ок»
    /// и «TLS ок», проверяемые, ожидающие и отсеянные.
    var sortedEntries: [CloudflareScanEntry] {
        entries.enumerated()
            .sorted { a, b in
                let ra = rank(a.element.status), rb = rank(b.element.status)
                if ra != rb { return ra < rb }
                let am = latency(a.element)
                let bm = latency(b.element)
                if am != bm { return am < bm }
                return a.offset < b.offset
            }
            .map { $0.element }
    }

    private func rank(_ status: CloudflareIPStatus) -> Int {
        switch status {
        case .aliveVLESS, .alive: return 0
        case .wsOnly, .tlsOnly: return 1
        case .checking: return 2
        case .idle: return 3
        case .frozen: return 4
        case .wsError: return 5
        case .vlessError: return 6
        case .tcpTimeout: return 7
        case .tlsError: return 8
        }
    }

    // MARK: Настройка с роутера

    /// Профиль выбранного транспорта с роутера (`cf_ips?transport=ws|xhttp`).
    /// `uuid` (только в памяти) нужен для сквозного VLESS-запроса внутри WS.
    func configure(transport: CloudflareTransport, sni: String, host: String, path: String,
                   uuid: String = "") {
        self.transport = transport
        config.transport = transport
        config.sni = sni
        config.host = host.isEmpty ? sni : host
        let p = path.isEmpty ? "/" : path
        config.tunnelPath = p.hasPrefix("/") ? p : "/" + p
        config.uuid = uuid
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
            entries[index].ttfbMs = nil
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
            copy.ttfbMs = nil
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
        entries[idx].ttfbMs = outcome.ttfbMs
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

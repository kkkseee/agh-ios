import Foundation

enum AuthMode: String, Codable, CaseIterable, Identifiable {
    case glinet = "glinet"
    case standard = "standard"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .glinet: return "GL.iNet (Flint 4 / OpenWrt)"
        case .standard: return "Обычный AdGuard Home"
        }
    }
}

struct ServerConfig: Codable, Equatable {
    var baseURL: String       // e.g. http://192.168.8.1:3000
    var routerURL: String     // e.g. http://192.168.8.1 (for GL.iNet /rpc)
    var username: String
    var password: String
    var authMode: AuthMode
}

struct AGHStatus: Codable, Equatable {
    let protection_enabled: Bool
    let protection_disabled_duration: Int64?
    let running: Bool
    let version: String?
    let dns_port: Int?
}

struct AGHStats: Codable, Equatable {
    let num_dns_queries: Int
    let num_blocked_filtering: Int
    let num_replaced_safebrowsing: Int
    let num_replaced_parental: Int
    let num_replaced_safesearch: Int
    let avg_processing_time: Double
    let dns_queries: [Int]?
    let blocked_filtering: [Int]?
    let top_queried_domains: [[String: Int]]?
    let top_blocked_domains: [[String: Int]]?
    let top_clients: [[String: Int]]?
    /// v6.38: "hours" | "days" — в чём разбиты массивы dns_queries/blocked_filtering.
    /// AGH отдаёт "hours" до 7 суток включительно, "days" — с 8 суток (и для
    /// запроса без recent — весь срок хранения, у Flint 4 это 30 дней).
    var time_units: String? = nil
}

struct QueryLogResponse: Codable {
    let data: [QueryLogItem]
    let oldest: String?
}

struct QueryLogItem: Codable, Identifiable {
    var id: String { "\(time)-\(question.name)-\(client)" }
    let time: String
    let client: String
    let client_proto: String?
    let client_info: ClientInfoShort?
    let question: DNSQuestion
    let reason: String
    let elapsedMs: String?
    let status: String?
    let upstream: String?
    let cached: Bool?
    let rules: [QueryRule]?
    let answer: [DNSAnswer]?

    var isBlocked: Bool {
        reason.hasPrefix("Filtered") || reason == "SafeBrowsing" || reason == "Parental"
    }

    var displayClient: String {
        if let name = client_info?.name, !name.isEmpty { return name }
        return client
    }

    var protocolLabel: String {
        switch (client_proto ?? "").lowercased() {
        case "", "plain": return "Нешифрованный DNS"
        case "doh": return "DNS-over-HTTPS"
        case "dot": return "DNS-over-TLS"
        case "doq": return "DNS-over-QUIC"
        case "dnscrypt": return "DNSCrypt"
        default: return client_proto ?? "DNS"
        }
    }

    var queryDate: Date? {
        Self.isoFractional.date(from: time) ?? Self.isoPlain.date(from: time)
    }

    var formattedTime: String { formattedTime(for: queryDate) }

    /// v6.14: то же время, но по уже разобранной дате — чтобы строка журнала
    /// не разбирала ISO-8601 трижды (время, штамп и дата строки).
    func formattedTime(for date: Date?) -> String {
        if let date = date {
            return Self.hhmmss.string(from: date)
        }
        if let tIdx = time.firstIndex(of: "T") {
            let afterT = time[time.index(after: tIdx)...]
            return String(afterT.prefix(8))
        }
        return ""
    }

    var formattedTimeWithMs: String {
        if let date = queryDate {
            return Self.hhmmssMs.string(from: date)
        }
        return formattedTime
    }

    var formattedDate: String {
        if let date = queryDate {
            return Self.ddmmyyyy.string(from: date)
        }
        return String(time.prefix(10))
    }

    /// Дата и время для строки журнала: «28.11 17:33:59», с годом — если он не текущий.
    var formattedStamp: String { formattedStamp(for: queryDate) }

    /// v6.14: штамп по уже разобранной дате (один ISO-разбор на строку).
    func formattedStamp(for date: Date?) -> String {
        if let date = date {
            let cal = Calendar.current
            let sameYear = cal.component(.year, from: date) == cal.component(.year, from: Date())
            return sameYear ? Self.ddmmhhmmss.string(from: date) : Self.ddmmhhmmssyy.string(from: date)
        }
        let parts = time.split(separator: "T")
        if parts.count == 2 {
            let d = parts[0].split(separator: "-")
            if d.count == 3 {
                return "\(d[2]).\(d[1]) \(parts[1].prefix(8))"
            }
        }
        return time
    }

    private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoPlain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let hhmmss: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private static let hhmmssMs: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    private static let ddmmyyyy: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "dd.MM.yyyy"
        return f
    }()

    private static let ddmmhhmmss: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "dd.MM HH:mm:ss"
        return f
    }()

    private static let ddmmhhmmssyy: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "dd.MM.yy HH:mm:ss"
        return f
    }()
}

struct DNSAnswer: Codable {
    let type: String?
    let value: String?
    let ttl: Int?
}

struct ClientInfoShort: Codable {
    let name: String?
}

struct DNSQuestion: Codable {
    let name: String
    let type: String?
}

struct QueryRule: Codable {
    let text: String?
    let filter_list_id: Int?
}

struct FilteringStatus: Codable {
    let enabled: Bool
    let interval: Int
    let filters: [FilterList]?
    let user_rules: [String]?
}

struct FilterList: Codable, Identifiable {
    let id: Int
    let url: String
    let name: String
    let rules_count: Int
    let enabled: Bool
    let last_updated: String?
}

struct ClientsResponse: Codable {
    let clients: [AGHClientItem]?
    let auto_clients: [AutoClientItem]?
}

struct AGHClientItem: Codable, Identifiable {
    var id: String { name }
    let name: String
    let ids: [String]
    let use_global_settings: Bool?
    let filtering_enabled: Bool?
}

struct AutoClientItem: Codable, Identifiable {
    var id: String { ip }
    let ip: String
    let name: String?
    let source: String?
}

struct DNSInfo: Codable {
    let upstream_mode: String?
    let cache_enabled: Bool?
    let cache_size: Int?
    let cache_ttl_min: Int?
    let cache_ttl_max: Int?
    let cache_optimistic: Bool?
    let ratelimit: Int?
}

struct OnlineDevice: Codable, Identifiable, Equatable {
    var id: String { ip }
    let ip: String
    let mac: String
    let state: String
    let host: String
    /// v4.2.2: человеческое имя с роутера (alias > GL.iNet > AdGuard Home > DHCP),
    /// которое отдаёт /cgi-bin/online. Старые прошивки его не присылают — nil.
    let display: String?
}

struct OnlineDevicesResponse: Codable {
    let online: [OnlineDevice]
    /// v4.2.2: клиенты «с улицы» (VLESS XHTTP / WS через Cloudflare), сводка.
    let street: [StreetClient]?
}

/// Клиент «с улицы»: вход xray_sr через Cloudflare-туннель (XHTTP или WS).
struct StreetClient: Codable, Identifiable, Equatable {
    let id: String
    let name: String
    let proto: String?
    let inbound: String?
    let port: Int?
    let online: Bool?
    let active_socket: Bool?
    let requests_count: Int?
    let domains_count: Int?
    let last_seen: String?
    let last_seen_ts: Int?
    let last_seen_ago: Int?
    let source_ip: String?
    /// v6.8: клиент поставлен на паузу (`xray_sr`, `street_pause`).
    let paused: Bool?

    private enum CodingKeys: String, CodingKey {
        case id, name, inbound, port, online, active_socket, requests_count,
             domains_count, last_seen, last_seen_ts, last_seen_ago, source_ip, paused
        case proto = "protocol"
    }

    var isOnline: Bool { online == true }
    var protocolLabel: String { (proto ?? "XHTTP").uppercased() }

    var lastSeenLabel: String {
        guard let ts = last_seen_ts, ts > 0 else { return "ещё не было запросов" }
        let ago = last_seen_ago ?? Int(Date().timeIntervalSince1970) - ts
        if ago < 60 { return "только что" }
        if ago < 3600 { return "\(ago / 60) мин назад" }
        if ago < 86_400 { return "\(ago / 3600) ч назад" }
        let f = DateFormatter()
        f.dateFormat = "dd.MM HH:mm"
        return f.string(from: Date(timeIntervalSince1970: TimeInterval(ts)))
    }
}

/// Одно обращение клиента «с улицы»: время, домен, порт.
struct StreetDomain: Codable, Identifiable, Equatable {
    var id: String { "\(ts)-\(domain)-\(port)-\(email)" }
    let ts: Int?
    let time: String?
    let date: String?
    let domain: String
    let port: String?
    let proto: String?
    let email: String?
    let name: String?
    let proto_label: String?

    private enum CodingKeys: String, CodingKey {
        case ts, time, date, domain, port, proto, email, name
        case proto_label = "protocol"
    }
}

struct StreetClientsResponse: Codable {
    let ok: Bool?
    let clients: [StreetClient]?
    let domains: [StreetDomain]?
    /// v6.8: id клиентов, поставленных на паузу.
    let paused: [String]?
    let street_paused: [String]?
}

enum StatsPeriod: String, CaseIterable, Identifiable {
    case allTime = "all"
    case today = "today"
    case day = "day"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .allTime: return "Всё время"
        case .today: return "Сегодня"
        case .day: return "За день"
        }
    }
}

/// v6.38: период карточки статистики на «Доме» (меню со стрелочкой).
/// Раньше карточка с заголовком «За 24 часа» показывала сумму за 30 дней хранения AGH.
enum HomeStatsPeriod: String, CaseIterable, Identifiable {
    case day24 = "24h"
    case week = "7d"
    case month = "30d"
    case all = "all"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .day24: return "За 24 часа"
        case .week: return "За неделю"
        case .month: return "За месяц"
        case .all: return "За всё время"
        }
    }

    /// Подпись под графиком: честно говорит, что именно вернул AGH.
    var note: String {
        switch self {
        case .day24: return "Скользящие 24 часа (по часам)"
        case .week: return "Последние 7 суток (168 часов)"
        case .month: return "Последние 30 суток (по дням)"
        case .all: return "Всё время = весь срок хранения AGH (30 дней)"
        }
    }

    /// Параметр `recent` для `/control/stats?recent=<ms>` (кратно 1 часу;
    /// AGH принимает от 1 ч до statistics.interval — у Flint 4 30 дней).
    /// `nil` — без `recent`: AGH отдаёт весь срок хранения статистики.
    var recentMs: Int64? {
        switch self {
        case .day24: return 24 * 3_600_000
        case .week: return 168 * 3_600_000
        case .month: return 720 * 3_600_000
        case .all: return nil
        }
    }
}

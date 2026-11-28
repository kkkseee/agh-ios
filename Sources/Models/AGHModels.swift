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

struct AGHStatus: Codable {
    let protection_enabled: Bool
    let protection_disabled_duration: Int64?
    let running: Bool
    let version: String?
    let dns_port: Int?
}

struct AGHStats: Codable {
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

    var formattedTime: String {
        if let date = queryDate {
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
    var formattedStamp: String {
        if let date = queryDate {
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

struct OnlineDevice: Codable, Identifiable {
    var id: String { ip }
    let ip: String
    let mac: String
    let state: String
    let host: String
}

struct OnlineDevicesResponse: Codable {
    let online: [OnlineDevice]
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

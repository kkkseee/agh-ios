import Foundation

// MARK: - Общие обёртки ответов API NextDNS

struct NextDNSEnvelope<T: Decodable>: Decodable {
    let data: T?
    let meta: NextDNSMeta?
    let errors: [NextDNSErrorItem]?
}

struct NextDNSErrorItem: Decodable {
    let code: String?
    let detail: String?
}

struct NextDNSMeta: Decodable {
    let pagination: NextDNSPagination?
    let series: NextDNSSeriesMeta?
    let stream: NextDNSStreamMeta?
}

struct NextDNSPagination: Decodable {
    let cursor: String?
}

struct NextDNSSeriesMeta: Decodable {
    let times: [String]?
    let interval: Int?
}

struct NextDNSStreamMeta: Decodable {
    let id: String?
}

// MARK: - Профили

struct NextDNSProfile: Decodable, Identifiable, Hashable {
    let id: String
    let name: String?
    let fingerprint: String?
    let role: String?

    var displayName: String {
        let n = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? id : n
    }
}

// MARK: - Аналитика

struct NextDNSStatusRow: Decodable, Identifiable {
    let status: String
    let queries: Int
    var id: String { status }
}

struct NextDNSSeriesRow: Decodable, Identifiable {
    let status: String
    let queries: [Int]
    var id: String { status }
}

struct NextDNSDomainRow: Decodable, Identifiable {
    let domain: String
    let root: String?
    let tracker: String?
    let queries: Int
    var id: String { domain }
}

struct NextDNSReasonRow: Decodable, Identifiable {
    let id: String
    let name: String?
    let queries: Int

    var displayName: String {
        let n = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? id : n
    }
}

struct NextDNSDeviceRow: Decodable, Identifiable {
    let id: String
    let name: String?
    let model: String?
    let localIp: String?
    let queries: Int

    var displayName: String {
        if let n = name, !n.isEmpty { return n }
        if id == "__UNIDENTIFIED__" { return "Неопознанные" }
        return id
    }
}

struct NextDNSProtocolRow: Decodable, Identifiable {
    let name: String
    let queries: Int
    var id: String { name }

    enum CodingKeys: String, CodingKey {
        case name = "protocol"
        case queries
    }
}

// MARK: - Журнал

struct NextDNSLogReason: Decodable, Identifiable, Hashable {
    let id: String
    let name: String?
}

struct NextDNSLogDevice: Decodable, Hashable {
    let id: String?
    let name: String?
    let model: String?
}

struct NextDNSLogItem: Decodable, Identifiable {
    let uid = UUID()
    let timestamp: String
    let domain: String
    let root: String?
    let tracker: String?
    let encrypted: Bool?
    let protocolName: String?
    let clientIp: String?
    let client: String?
    let device: NextDNSLogDevice?
    let status: String
    let reasons: [NextDNSLogReason]?

    var id: UUID { uid }

    enum CodingKeys: String, CodingKey {
        case timestamp, domain, root, tracker, encrypted, clientIp, client, device, status, reasons
        case protocolName = "protocol"
    }

    var isBlocked: Bool { status == "blocked" }

    var statusTitle: String {
        switch status {
        case "blocked": return "Заблокирован"
        case "allowed": return "Разрешён"
        case "error": return "Ошибка"
        default: return "Обычный"
        }
    }

    var displayDevice: String? {
        if let n = device?.name, !n.isEmpty { return n }
        if let d = device?.id, d == "__UNIDENTIFIED__" { return "Неопознанное устройство" }
        if let c = client, !c.isEmpty { return c }
        return nil
    }

    var formattedTime: String {
        guard let date = NextDNSDate.parse(timestamp) else { return "" }
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f.string(from: date)
    }

    var formattedDateTime: String {
        guard let date = NextDNSDate.parse(timestamp) else { return timestamp }
        let f = DateFormatter()
        f.dateFormat = "dd.MM HH:mm:ss"
        return f.string(from: date)
    }

    var reasonNames: [String] {
        (reasons ?? []).map { r in
            let n = (r.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return n.isEmpty ? r.id : n
        }
    }
}

/// Разбор дат NextDNS (ISO 8601 с долями секунды и без).
enum NextDNSDate {
    private static let withFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func parse(_ s: String) -> Date? {
        withFraction.date(from: s) ?? plain.date(from: s)
    }
}

// MARK: - Списки доменов

struct NextDNSListEntry: Decodable, Identifiable, Hashable {
    let id: String
    let active: Bool?
}

enum NextDNSListKind: String, CaseIterable, Identifiable {
    case denylist
    case allowlist

    var id: String { rawValue }
    var title: String {
        switch self {
        case .denylist: return "Чёрный список"
        case .allowlist: return "Белый список"
        }
    }
}

// MARK: - Фильтры

enum NextDNSLogFilter: String, CaseIterable, Identifiable {
    case all
    case blocked
    case allowed
    case defaultOnly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "Все"
        case .blocked: return "Блок"
        case .allowed: return "Разреш."
        case .defaultOnly: return "Обычные"
        }
    }

    /// Значение query-параметра status для API (nil — без фильтра).
    var apiStatus: String? {
        switch self {
        case .all: return nil
        case .blocked: return "blocked"
        case .allowed: return "allowed"
        case .defaultOnly: return "default"
        }
    }
}

enum NextDNSTimeRange: String, CaseIterable, Identifiable {
    case hour
    case day
    case week
    case month

    var id: String { rawValue }

    var title: String {
        switch self {
        case .hour: return "Час"
        case .day: return "Сутки"
        case .week: return "Неделя"
        case .month: return "Месяц"
        }
    }

    var fromParam: String {
        switch self {
        case .hour: return "-1h"
        case .day: return "-1d"
        case .week: return "-7d"
        case .month: return "-30d"
        }
    }

    var intervalParam: String {
        switch self {
        case .hour: return "5m"
        case .day: return "1h"
        case .week: return "1d"
        case .month: return "1d"
        }
    }
}

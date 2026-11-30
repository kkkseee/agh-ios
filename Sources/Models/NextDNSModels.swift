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

/// Расход запросов одного профиля с начала месяца — для виджета лимита.
struct NextDNSProfileUsage: Identifiable, Equatable {
    let id: String
    let used: Int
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

    /// Время записи (NextDNS отдаёт ISO 8601 в UTC).
    var date: Date? { NextDNSDate.parse(timestamp) }

    /// Ключ записи для живого режима: своего id у NextDNS нет, а пара
    /// «время с миллисекундами + домен + клиент» отличает строки между опросами.
    var liveKey: String {
        "\(timestamp)|\(domain)|\(client ?? clientIp ?? "")|\(status)|\(device?.id ?? "")"
    }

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

    /// Дата и время строки журнала в локальной таймзоне: «28.11 17:33:59»,
    /// а если год не текущий — «28.11.25 17:33:59».
    var formattedTime: String {
        guard let date = NextDNSDate.parse(timestamp) else { return "" }
        return NextDNSDate.logStamp(date)
    }

    var formattedDateTime: String {
        guard let date = NextDNSDate.parse(timestamp) else { return timestamp }
        return NextDNSDate.fullStamp(date)
    }

    /// Совпадение строки с датой, набранной в поиске текстом (28.11 / 28.11.25 / 28.11.2025).
    func matches(dayToken token: NextDNSDateToken) -> Bool {
        guard let date = NextDNSDate.parse(timestamp) else { return false }
        let c = Calendar.current.dateComponents([.day, .month, .year], from: date)
        guard c.day == token.day, c.month == token.month else { return false }
        if let year = token.year { return c.year == year }
        return true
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

    private static func formatter(_ format: String, timeZone: TimeZone) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = format
        return f
    }

    private static let logStampSameYear = formatter("dd.MM HH:mm:ss", timeZone: .current)
    private static let logStampOtherYear = formatter("dd.MM.yy HH:mm:ss", timeZone: .current)
    private static let fullStampFormatter = formatter("dd.MM.yyyy HH:mm:ss", timeZone: .current)
    private static let dayMonthFormatter = formatter("dd.MM", timeZone: .current)
    private static let dayMonthYearFormatter = formatter("dd.MM.yy", timeZone: .current)
    private static let isoUTCFormatter = formatter("yyyy-MM-dd'T'HH:mm:ss'Z'", timeZone: TimeZone(secondsFromGMT: 0) ?? .current)

    /// Календарь в UTC: по нему NextDNS считает месячную квоту.
    static let utcCalendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return c
    }()

    /// «28.11 17:33:59», с годом — если он не текущий.
    static func logStamp(_ date: Date) -> String {
        let cal = Calendar.current
        let sameYear = cal.component(.year, from: date) == cal.component(.year, from: Date())
        return sameYear ? logStampSameYear.string(from: date) : logStampOtherYear.string(from: date)
    }

    static func fullStamp(_ date: Date) -> String {
        fullStampFormatter.string(from: date)
    }

    /// «28.11» — для чипа выбранной даты; с годом, если он не текущий.
    static func dayMonth(_ date: Date) -> String {
        let cal = Calendar.current
        let sameYear = cal.component(.year, from: date) == cal.component(.year, from: Date())
        return sameYear ? dayMonthFormatter.string(from: date) : dayMonthYearFormatter.string(from: date)
    }

    /// ISO 8601 в UTC — формат параметров from/to у NextDNS.
    static func isoUTCString(_ date: Date) -> String {
        isoUTCFormatter.string(from: date)
    }
}

/// Дата, набранная в поиске текстом: «28.11», «28.11.25», «28.11.2025».
struct NextDNSDateToken: Equatable {
    let day: Int
    let month: Int
    let year: Int?

    static func parse(_ raw: String) -> NextDNSDateToken? {
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2 || parts.count == 3 else { return nil }
        guard let day = Int(parts[0]), let month = Int(parts[1]),
              (1...31).contains(day), (1...12).contains(month) else { return nil }
        var year: Int?
        if parts.count == 3 {
            let rawYear = parts[2]
            if rawYear.count == 2, let short = Int(rawYear) {
                year = 2000 + short
            } else if rawYear.count == 4, let full = Int(rawYear) {
                year = full
            } else {
                return nil
            }
        }
        return NextDNSDateToken(day: day, month: month, year: year)
    }

    /// Полночь этого дня в локальной таймзоне; nil, если такой даты нет (31.02).
    func date(calendar: Calendar = .current) -> Date? {
        var comps = DateComponents()
        comps.year = year ?? calendar.component(.year, from: Date())
        comps.month = month
        comps.day = day
        guard let date = calendar.date(from: comps) else { return nil }
        let check = calendar.dateComponents([.day, .month, .year], from: date)
        guard check.day == day, check.month == month, check.year == comps.year else { return nil }
        return calendar.startOfDay(for: date)
    }
}

/// Фильтр журнала по дате: сутки считаются в локальной таймзоне устройства,
/// а в NextDNS уходят как from/to в ISO 8601 UTC.
enum NextDNSLogDateFilter: Equatable {
    case all
    case today
    case yesterday
    case day(Date)

    var isCustom: Bool {
        if case .day = self { return true }
        return false
    }

    var title: String {
        switch self {
        case .all: return "Все даты"
        case .today: return "Сегодня"
        case .yesterday: return "Вчера"
        case .day(let d): return NextDNSDate.dayMonth(d)
        }
    }

    /// Для фраз вида «за сегодня записей нет».
    var inPhrase: String {
        switch self {
        case .all: return "выбранный период"
        case .today: return "сегодня"
        case .yesterday: return "вчера"
        case .day(let d): return NextDNSDate.dayMonth(d)
        }
    }

    /// Границы суток в локальной таймзоне, переведённые в ISO 8601 UTC.
    func utcRange(now: Date = Date(), calendar: Calendar = .current) -> (from: String, to: String)? {
        let anchor: Date
        switch self {
        case .all:
            return nil
        case .today:
            anchor = now
        case .yesterday:
            anchor = calendar.date(byAdding: .day, value: -1, to: now) ?? now
        case .day(let d):
            anchor = d
        }
        let start = calendar.startOfDay(for: anchor)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return nil }
        return (NextDNSDate.isoUTCString(start), NextDNSDate.isoUTCString(end))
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

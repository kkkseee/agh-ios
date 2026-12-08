import Foundation

// MARK: - v4.2.4: модели новых CGI (все ответы — с роутера Flint 4)

/// Одна ссылка устройства «с улицы» на конкретный адрес Cloudflare.
struct VLESSDeviceLink: Decodable, Hashable, Identifiable {
    let ip: String
    let primary: Bool?
    let link: String
    var id: String { ip }
}

/// Устройство «с улицы»: основной iPhone или добавленный UUID.
struct VLESSDevice: Decodable, Identifiable, Hashable {
    let email: String
    let uuid: String
    let primary: Bool?
    let name: String
    let created: String?
    let link: String
    let links: [VLESSDeviceLink]?

    var id: String { email }
    var isPrimary: Bool { primary == true }
}

struct VLESSGenResponse: Decodable {
    var ok: Bool?
    var error: String?
    var ts: String?
    var host: String?
    var sni: String?
    var port: Int?
    var path: String?
    var mode: String?
    var count: Int?
    var devices: [VLESSDevice]?
    var template: String?
}

struct VLESSDeviceResult: Decodable {
    var ok: Bool?
    var error: String?
    var detail: String?
    var email: String?
    var uuid: String?
    var name: String?
    var deleted: String?
    var restarted: Bool?
    var backup: String?
}

// MARK: - Режим отъезда

struct TravelQuarantine: Decodable, Identifiable, Hashable {
    let mac: String
    let ip: String?
    let name: String?
    let firstSeen: Int?
    let blocked: Bool?

    var id: String { mac }
    var shownName: String {
        let clean = (name ?? "").trimmingCharacters(in: .whitespaces)
        return clean.isEmpty ? mac : clean
    }
}

struct TravelEvent: Decodable, Identifiable, Hashable {
    let ts: Int
    let kind: String?
    let mac: String?
    let name: String?
    let ip: String?

    var id: String { "\(ts)-\(kind ?? "")-\(mac ?? "")" }
}

struct TravelKnown: Decodable, Identifiable, Hashable {
    let mac: String
    let ip: String?
    let name: String?

    var id: String { mac }
}

struct TravelVNC: Decodable, Hashable {
    let status: String?
    let available: Bool?
    let on: Bool?
    let error: String?
}

struct TravelStatus: Decodable {
    var ok: Bool?
    var error: String?
    var ts: String?
    var enabled: Bool?
    var since: Int?
    var sinceText: String?
    var knownCount: Int?
    var trustedCount: Int?
    var blockedCount: Int?
    var quarantined: [TravelQuarantine]?
    var events: [TravelEvent]?
    var vnc: TravelVNC?
    var known: [TravelKnown]?
}

struct TravelActionResult: Decodable {
    var ok: Bool?
    var error: String?
    var enabled: Bool?
    var knownCount: Int?
    var allowed: String?
    var blocked: String?
    var vnc: String?
    var on: Bool?
    var status: String?
    var quarantine: [String]?
}

// MARK: - Авто-доктор прокси и туннеля

struct DoctorGroup: Decodable, Identifiable, Hashable {
    let name: String
    let delay: Int?
    let ok: Bool?
    let error: String?

    var id: String { name }
}

struct DoctorCF: Decodable, Hashable {
    let ok: Bool?
    let code: Int?
    let ms: Int?
    let connections: String?
    let requests: String?
    let error: String?
}

struct DoctorPoint: Decodable, Identifiable, Hashable {
    let ts: Int
    let cfOk: Bool?
    let cfMs: Int?
    let cfConn: String?
    let groupsOk: Bool?
    let state: String?

    var id: Int { ts }
    var isGood: Bool { (cfOk ?? false) && (groupsOk ?? false) }
}

struct DoctorRestart: Decodable, Identifiable, Hashable {
    let ts: Int
    let reason: String?

    var id: Int { ts }
}

struct DomainTargetOption: Decodable, Identifiable, Hashable {
    let name: String
    let type: String?
    let now: String?

    var id: String { name }
}

struct DomainTargetsResponse: Decodable {
    var ok: Bool?
    var error: String?
    var targets: [DomainTargetOption]?
    var routes: [String: DomainRouteEntry]?
}

struct DomainRouteEntry: Decodable, Hashable {
    let target: String
    let rule: String
    let ts: Int?
    let previous: String?
}

struct DomainRouteResult: Decodable {
    var ok: Bool?
    var error: String?
    var detail: String?
    var domain: String?
    var target: String?
    var rule: String?
    var applied: Bool?
    var previous: String?
    var removed: String?
}

struct DoctorStatus: Decodable {
    var ok: Bool?
    var error: String?
    var ts: String?
    var state: String?
    var cf: DoctorCF?
    var groups: [DoctorGroup]?
    var history: [DoctorPoint]?
    var restarts: [DoctorRestart]?
    var restarts24h: Int?
    var checks24h: Int?
    var badChecks24h: Int?
    var lastBad: Int?
    var autoRestarts24h: Int?
    var targets: [DomainTargetOption]?
}

// MARK: - История температуры, CPU, RAM и SSD

struct MetricsPoint: Decodable, Identifiable, Hashable {
    let ts: Int
    let routerTemp: Double?
    let pcTemp: Double?
    let ramPct: Double?
    let ramFreeMb: Double?
    let cpuPct: Double?
    let ssdFreeGb: Double?
    let ssdTotalGb: Double?

    var id: Int { ts }
}

struct MetricsSeriesPoint: Decodable, Identifiable, Hashable {
    let ts: Int
    let v: Double?

    var id: Int { ts }
}

struct MetricsNow: Decodable, Hashable {
    let routerTemp: Double?
    let pcTemp: Double?
    let ssdFreeGb: Double?
    let ssdTotalGb: Double?
}

struct MetricsHistory: Decodable {
    var ok: Bool?
    var error: String?
    var hours: Int?
    var count: Int?
    var points: [MetricsPoint]?
    var series: [String: [MetricsSeriesPoint]]?
    var last: Int?
    var lastAgo: Int?
    var now: MetricsNow?
    var hint: String?
}

// MARK: - Живые логи

struct LogSourceInfo: Decodable, Identifiable, Hashable {
    let id: String
    let title: String
    let exists: Bool?
}

struct LogsResponse: Decodable {
    var ok: Bool?
    var error: String?
    var source: String?
    var title: String?
    var path: String?
    var lines: [String]?
    var count: Int?
    var bytes: Int?
    var filter: String?
    var hint: String?
    var ts: String?
    var sources: [LogSourceInfo]?
}

// MARK: - Службы ПК

struct PCServiceRow: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let status: String

    var isRunning: Bool { status == "Running" || status == "Ready" }
}

struct PCServices: Decodable {
    var ok: Bool?
    var error: String?
    var ts: String?
    var pcOnline: Bool?
    var bridgeMs: Int?
    var pcOffline: Bool?
    var services: [PCServiceRow]?
    var tookS: Double?
}

// MARK: - Плитки быстрого доступа на «Обзоре»

/// Что можно вынести в быстрые плитки вверху «Обзора».
enum QuickTileKind: String, CaseIterable, Identifiable {
    case pcScreen
    case vless
    case leak
    case travel
    case logs
    case sleep
    case doctor
    case torrents

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pcScreen: return "Экран ПК"
        case .vless: return "Генератор VLESS"
        case .leak: return "Тест утечек"
        case .travel: return "Режим отъезда"
        case .logs: return "Логи"
        case .sleep: return "Таймер музыки"
        case .doctor: return "Авто-доктор"
        case .torrents: return "Торренты"
        }
    }

    var icon: String {
        switch self {
        case .pcScreen: return "display"
        case .vless: return "link.badge.plus"
        case .leak: return "shield.lefthalf.filled"
        case .travel: return "airplane.departure"
        case .logs: return "text.alignleft"
        case .sleep: return "moon.zzz.fill"
        case .doctor: return "wand.and.stars"
        case .torrents: return "arrow.down.circle.fill"
        }
    }

    var tint: String {
        switch self {
        case .pcScreen: return "blue"
        case .vless: return "purple"
        case .leak: return "orange"
        case .travel: return "teal"
        case .logs: return "gray"
        case .sleep: return "indigo"
        case .doctor: return "green"
        case .torrents: return "cyan"
        }
    }
}

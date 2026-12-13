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
///
/// v5.2.5 (build 48): у каждой ссылки своё имя в журнале (`name`), своё имя
/// ссылки в клиенте (`link_name`), транспорт (`ws`/`xhttp`) и 7 разрешений.
struct VLESSDevice: Decodable, Identifiable, Hashable {
    let email: String
    let uuid: String
    let primary: Bool?
    let name: String
    let created: String?
    let link: String
    let links: [VLESSDeviceLink]?
    var linkName: String? = nil
    var transport: String? = nil
    var perms: VLESSPerms? = nil
    var online: Bool? = nil
    var requestsCount: Int? = nil
    var domainsCount: Int? = nil
    var lastSeen: String? = nil
    var sni: String? = nil
    var path: String? = nil

    var id: String { email }
    var isPrimary: Bool { primary == true }

    /// «WS» или «XHTTP» для бейджа.
    var transportLabel: String { (transport ?? "xhttp").uppercased() }
    var isWS: Bool { (transport ?? "").lowercased() == "ws" }
    var isPaused: Bool { perms?.enabled == false }
    var isOnline: Bool { online == true }

    private enum CodingKeys: String, CodingKey {
        case email, uuid, primary, name, created, link, links, transport, perms,
             online, sni, path
        case linkName = "link_name"
        case requestsCount = "requests_count"
        case domainsCount = "domains_count"
        case lastSeen = "last_seen"
    }
}

/// Семь разрешений ссылки VLESS — как тумблеры на роутере.
struct VLESSPerms: Codable, Hashable {
    var enabled: Bool
    var adblock: Bool
    var allow_lan: Bool
    var allow_music: Bool
    var allow_video: Bool
    var block_torrent: Bool
    var web_only: Bool

    init(enabled: Bool = true, adblock: Bool = true, allow_lan: Bool = false,
         allow_music: Bool = false, allow_video: Bool = false,
         block_torrent: Bool = true, web_only: Bool = false) {
        self.enabled = enabled
        self.adblock = adblock
        self.allow_lan = allow_lan
        self.allow_music = allow_music
        self.allow_video = allow_video
        self.block_torrent = block_torrent
        self.web_only = web_only
    }

    /// Шаблон «Для друга (только интернет)» / «Для себя (полный доступ)».
    static let friend = VLESSPerms()
    static let own = VLESSPerms(adblock: true, allow_lan: true, allow_music: true,
                                allow_video: true, block_torrent: false)

    static func preset(_ name: String) -> VLESSPerms {
        name == "self" ? own : friend
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        adblock = try c.decodeIfPresent(Bool.self, forKey: .adblock) ?? true
        allow_lan = try c.decodeIfPresent(Bool.self, forKey: .allow_lan) ?? false
        allow_music = try c.decodeIfPresent(Bool.self, forKey: .allow_music) ?? false
        allow_video = try c.decodeIfPresent(Bool.self, forKey: .allow_video) ?? false
        block_torrent = try c.decodeIfPresent(Bool.self, forKey: .block_torrent) ?? true
        web_only = try c.decodeIfPresent(Bool.self, forKey: .web_only) ?? false
    }

    /// Тело POST для `update_perms`.
    var dict: [String: Bool] {
        ["enabled": enabled, "adblock": adblock, "allow_lan": allow_lan,
         "allow_music": allow_music, "allow_video": allow_video,
         "block_torrent": block_torrent, "web_only": web_only]
    }

    /// Сколько тумблеров включено — короткая подпись «5 из 7».
    var enabledCount: Int { dict.values.filter { $0 }.count }
}

struct VLESSGenResponse: Decodable {
    var ok: Bool?
    var error: String?
    var ts: String?
    var version: String?
    var host: String?
    var sni: String?
    var port: Int?
    var path: String?
    var mode: String?
    var count: Int?
    var devices: [VLESSDevice]?
    var template: String?
    /// v5.2.5: два входа (ws/xhttp) с их хостами и путями.
    var entries: [VLESSEntry]?
    /// Подписи тумблеров — те же, что на роутере.
    var permLabels: [String: String]?

    private enum CodingKeys: String, CodingKey {
        case ok, error, ts, version, host, sni, port, path, mode, count, devices,
             template, entries
        case permLabels = "perm_labels"
    }
}

/// Вход «с улицы»: транспорт, домен, порт и путь.
struct VLESSEntry: Decodable, Hashable, Identifiable {
    let transport: String
    let host: String?
    let port: Int?
    let path: String?
    let inbound: String?

    var id: String { transport }
    var isWS: Bool { transport.lowercased() == "ws" }
    var title: String {
        isWS ? "WS (стабильный для РФ / цепочек)" : "XHTTP (прямой)"
    }
    var shortTitle: String { isWS ? "WS" : "XHTTP" }
}

struct VLESSDeviceResult: Decodable {
    var ok: Bool?
    var error: String?
    var detail: String?
    var email: String?
    var uuid: String?
    var name: String?
    var linkName: String?
    var transport: String?
    var link: String?
    var perms: VLESSPerms?
    var changed: [String]?
    var deleted: String?
    var restarted: Bool?
    var backup: String?

    private enum CodingKeys: String, CodingKey {
        case ok, error, detail, email, uuid, name, transport, link, perms, changed,
             deleted, restarted, backup
        case linkName = "link_name"
    }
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

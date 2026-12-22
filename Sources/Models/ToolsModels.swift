import Foundation

// MARK: - Устройства

struct RouterDevice: Decodable, Identifiable, Hashable {
    var ip: String = ""
    var mac: String = ""
    var leaseName: String = ""
    var glName: String = ""
    var alias: String = ""
    var icon: String = "question"
    var band: String = ""
    var iface: String = ""
    var signalDbm: Double?
    var wired: Bool = false
    var online: Bool = false
    var paused: Bool = false
    var pauseUntil: Int?
    var display: String = ""
    var qos: DeviceQoS?
    var route: DeviceRoute?
    var arp: String?
    var pauseMode: String?
    var lastSeen: Int?

    var id: String { mac.isEmpty ? ip : mac }


    var shownName: String { display.isEmpty ? (ip.isEmpty ? mac : ip) : display }

    var nameSource: String {
        if !alias.isEmpty { return "своё имя" }
        if !glName.isEmpty { return "имя GL.iNet" }
        if !leaseName.isEmpty { return "имя из DHCP" }
        return "без имени"
    }
}

struct DeviceQoS: Decodable, Hashable {
    var ip: String?
    var down: Int?
    var updated: Int?
}

struct DeviceRoute: Decodable, Hashable {
    var ip: String?
    var target: String?
    var updated: Int?
}

struct DeviceListResponse: Decodable {
    var ok: Bool?
    var count: Int?
    var online: Int?
    var counts: [String: Int]?
    var devices: [RouterDevice]?
    var error: String?
}

struct RouteTarget: Decodable, Identifiable, Hashable {
    var name: String
    var type: String?
    var node: Bool?

    var id: String { name }
}

struct RouteTargetsResponse: Decodable {
    var ok: Bool?
    var targets: [RouteTarget]?
    var error: String?
}

// MARK: - Гостевой Wi-Fi

struct GuestBand: Decodable, Hashable, Identifiable {
    var section: String
    var band: String
    var ssid: String?
    var enabled: Bool
    var id: String { section }
}

/// v5.3.3: служба Appleseum на Flint 4 (`/cgi-bin/appleseum`) — установка .ipa
/// с iPhone без App Store. Пока её не включили, она не держит память.
struct AppleseumState: Decodable {
    var ok: Bool?
    var running: Bool?
    var pid: Int?
    var port: Int?
    var url: String?
    var ramMb: Int?
    var enabled: Bool?
    var message: String?
    var error: String?
}

// MARK: - v6.2: аккаунты и добавление приложений по ссылке (Appleseum)

/// Один сохранённый Apple ID в Appleseum. Секретов в ответе нет — только
/// идентификатор сессии, почта, страна и флаг «сессия сохранена».
struct AppleseumAccount: Decodable, Identifiable, Hashable {
    var sessionId: String
    var email: String?
    var name: String?
    var country: String?
    var storefront: String?
    var pinned: Bool?

    var id: String { sessionId }

    /// Что показываем в списке: почта, а если её нет — имя или id.
    var title: String {
        let mail = (email ?? "").trimmingCharacters(in: .whitespaces)
        if !mail.isEmpty { return mail }
        let nick = (name ?? "").trimmingCharacters(in: .whitespaces)
        return nick.isEmpty ? sessionId : nick
    }

    var countryBadge: String? {
        guard let c = country?.uppercased(), !c.isEmpty else { return nil }
        return c
    }

    var isPinned: Bool { pinned == true }
}

struct AppleseumAccountsResponse: Decodable {
    var ok: Bool?
    var accounts: [AppleseumAccount]?
    var activeSessionId: String?
    var appleseumStopped: Bool?
    var seconds: Int?
    var error: String?
}

/// Итог добавления приложения: добавлено / уже было / скачано ли .ipa.
struct AppleseumAcquireResult: Decodable {
    var ok: Bool?
    var appId: String?
    var status: String?
    var accountEmail: String?
    var downloaded: Bool?
    var download: Bool?
    var version: String?
    var name: String?
    var size: Int?
    var seconds: Int?
    var appleseumStopped: Bool?
    var warning: String?
    var error: String?
}

/// Ход операции для живого прогресса (CGI пишет его в файл).
struct AppleseumProgress: Decodable {
    var ok: Bool?
    var stage: String?
    var done: Bool?
    var percent: Int?
    var email: String?
    var appId: String?
    var version: String?
    var downloaded: Bool?
    var bytesTotal: Int?
    var bytesReceived: Int?
    var error: String?
}

struct GuestState: Decodable {
    var ok: Bool?
    var enabled: Bool?
    var ssid: String?
    var bands: [GuestBand]?
    var until: Int?
    var remainingSec: Int?
    var minutes: Int?
    var password: String?
    var reloadS: Double?
    var error: String?
}

// MARK: - Файлы

struct FileEntry: Decodable, Identifiable, Hashable {
    var name: String
    var path: String
    var dir: Bool
    var size: Int
    var sizeText: String
    var mtime: Int
    var ext: String

    var id: String { path }

    var symbol: String {
        if dir { return "folder.fill" }
        switch ext {
        case "mp3", "flac", "m4a", "aac", "ogg", "opus", "wav": return "music.note"
        case "mp4", "mkv", "avi", "mov": return "film"
        case "jpg", "jpeg", "png", "heic", "webp": return "photo"
        case "zip", "tar", "gz", "7z": return "archivebox"
        case "txt", "json", "log", "yaml", "conf", "md": return "doc.text"
        case "ipa": return "shippingbox"
        default: return "doc"
        }
    }
}

struct DiskSpace: Decodable {
    var totalGb: Double?
    var freeGb: Double?
    var usedPct: Double?
}

struct FileListing: Decodable {
    var ok: Bool?
    var path: String?
    var parent: String?
    var entries: [FileEntry]?
    var space: DiskSpace?
    var error: String?
    var sizeText: String?
    var offset: Int?
    var done: Bool?
}

// MARK: - ПК

struct PCProcess: Decodable, Identifiable, Hashable {
    var name: String
    var cpu: Double?
    var ramMb: Double?
    var id: String { name }
}

struct PCStats: Decodable, Equatable {
    var cpuPct: Double?
    var ramPct: Double?
    var ramUsedGb: Double?
    var ramTotalGb: Double?
    var ramFreeGb: Double?
    var uptimeS: Int?
    var processes: [PCProcess]?
    var user: String?
    var host: String?

}

struct PCAck: Decodable, Equatable {
    var id: String?
    var cmd: String?
    var ok: Bool?
    var at: Int?
    var message: String?
}

struct PCPending: Decodable, Equatable {
    var id: String?
    var cmd: String?
    var at: Int?
    var expires: Int?
}

struct PCState: Decodable, Equatable {
    var ok: Bool?
    var online: Bool?
    var sshd: String?
    var ageSec: Int?
    var tempC: Double?
    var stats: PCStats?
    var ack: PCAck?
    var pending: PCPending?
    var hint: String?
    var error: String?
    var queued: PCPending?
    var note: String?
}

// MARK: - Радар соединений

struct ConnectionRow: Decodable, Identifiable, Hashable {
    var id: String
    var host: String
    var destination: String
    var port: String
    var source: String
    var sourcePort: String
    var network: String
    var type: String
    var rule: String
    var rulePayload: String
    var chain: String
    var download: Int
    var upload: Int
    var start: String
    var process: String

    var total: Int { download + upload }
}

struct ConnectionsResponse: Decodable {
    var ok: Bool?
    var count: Int?
    var downloadTotal: Int?
    var uploadTotal: Int?
    var connections: [ConnectionRow]?
    var error: String?
    var closed: String?
}

// MARK: - Скорость сети

struct TrafficSample: Decodable {
    var ok: Bool?
    var dev: String?
    var downMbps: Double?
    var upMbps: Double?
    var rxBytes: Int?
    var txBytes: Int?
    var error: String?
}

// MARK: - Тест сервисов и утечек

struct ServiceCheck: Decodable, Identifiable, Hashable {
    var name: String
    var code: String
    var ms: Int?
    var ok: Bool
    var id: String { name }
}

struct ServicesResponse: Decodable {
    var ok: Bool?
    var via: String?
    var services: [ServiceCheck]?
    var error: String?
}

struct TraceInfo: Decodable {
    var ip: String?
    var country: String?
    var colo: String?
    var http: String?
    var error: String?
}

struct IPv6Info: Decodable {
    var addresses: [String]?
    var external: String?
    var enabled: Bool?
}

struct Verdict: Decodable {
    var vpnActive: Bool?
    var note: String?
}

struct LeakResponse: Decodable {
    var ok: Bool?
    var vpn: TraceInfo?
    var direct: TraceInfo?
    var ipv6: IPv6Info?
    var dnsResolver: String?
    var aghUpstreams: [String]?
    var verdict: Verdict?
    var error: String?
}

// MARK: - Порты

struct OpenPort: Decodable, Identifiable, Hashable {
    var port: Int
    var service: String
    var hint: String
    var id: Int { port }
}

struct HostPorts: Decodable, Identifiable, Hashable {
    var ip: String
    var name: String
    var open: [OpenPort]
    var scanned: Int
    var id: String { ip }
}

struct PortsResponse: Decodable {
    var ok: Bool?
    var count: Int?
    var hosts: [HostPorts]?
    var error: String?
}

// MARK: - Температура, бэкапы, пресеты, события

struct TempPoint: Decodable, Identifiable, Hashable {
    var ts: Int
    var router: Double?
    var pc: Double?
    var id: Int { ts }
    var date: Date { Date(timeIntervalSince1970: TimeInterval(ts)) }
}

struct TempHistory: Decodable {
    var ok: Bool?
    var points: [TempPoint]?
    var routerNow: Double?
    var pcNow: Double?
    var error: String?
}

struct BackupItem: Decodable, Identifiable, Hashable {
    var name: String
    var size: Int
    var sizeText: String
    var mtime: Int
    var iso: String
    var id: String { name }
    var date: Date { Date(timeIntervalSince1970: TimeInterval(mtime)) }
}

struct BackupList: Decodable {
    var ok: Bool?
    var dir: String?
    var count: Int?
    var backups: [BackupItem]?
    var space: DiskSpace?
    var error: String?
    var name: String?
    var sizeText: String?
}

struct PresetInfo: Decodable, Identifiable, Hashable {
    var id: String
    var title: String
    var subtitle: String
}

struct PresetState: Decodable {
    var ok: Bool?
    var clashNow: String?
    var guestEnabled: Bool?
    var pausedDevices: Int?
    var presets: [PresetInfo]?
    var error: String?
}

struct PresetStep: Decodable, Identifiable, Hashable {
    var title: String
    var ok: Bool
    var detail: String
    var id: String { title + detail }
}

struct PresetResult: Decodable {
    var ok: Bool?
    var preset: String?
    var steps: [PresetStep]?
    var error: String?
}

struct HomeEvent: Decodable, Identifiable, Hashable {
    var ts: Int
    var iso: String
    var kind: String
    var title: String
    var detail: String
    var icon: String
    /// v5.2.7: уровень события из ленты на SSD — info / warn / critical / ok.
    var level: String?
    /// v5.2.7: кто записал событие (watch_net, notify-build, app, legacy…).
    var source: String?
    var id: String { "\(ts)-\(title)-\(detail)" }
    var date: Date { Date(timeIntervalSince1970: TimeInterval(ts)) }

    /// Уровень с разумным значением по умолчанию: сервер шлёт его всегда,
    /// но старые ответы его не знали.
    var eventLevel: String {
        let value = (level ?? "").lowercased()
        return ["info", "warn", "critical", "ok"].contains(value) ? value : "info"
    }

    var tint: String {
        switch kind {
        case "vpn": return "purple"
        case "device": return "blue"
        case "guest": return "teal"
        case "preset": return "orange"
        case "backup": return "indigo"
        case "files": return "green"
        case "pc", "pc_rescue": return "gray"
        case "qos": return "pink"
        case "ports": return "red"
        case "network", "wifi", "services", "builds", "security", "system": return "blue"
        default: return "secondary"
        }
    }
}

struct EventsResponse: Decodable {
    var ok: Bool?
    var count: Int?
    var events: [HomeEvent]?
    var error: String?
    /// v5.2.7: есть ли ещё более старые события за последней строкой.
    var hasMore: Bool?

    enum CodingKeys: String, CodingKey {
        case ok, count, events, error
        case hasMore = "has_more"
    }
}

// MARK: - Логи ошибок

struct ErrorLogLines: Decodable {
    var ok: Bool?
    var lines: [String]?
    var file: String?
    var written: Int?
    var error: String?
}

// MARK: - Версия приложения в репозитории

struct RepoApp: Decodable {
    var name: String?
    var bundleIdentifier: String?
    var version: String?
    var versionDate: String?
    var versionDescription: String?
    var size: Int?
}

struct RepoManifest: Decodable {
    var name: String?
    var apps: [RepoApp]?
}

// MARK: - SQM / приоритет трафика

struct SQMState: Decodable {
    var ok: Bool?
    var supported: Bool?
    var active: Bool?
    var qdisc: String?
    var bandwidthMbit: Int?
    var savedDown: Int?
    var deviceLimits: Int?
    var note: String?
    var error: String?
}

// MARK: - Поиск по медиатеке SSD (v3.3)

struct MediaSearchResponse: Decodable {
    var ok: Bool?
    var q: String?
    var kind: String?
    var entries: [FileEntry]?
    var shown: Int?
    var truncated: Bool?
    var scanned: Int?
    var tookMs: Int?
    var error: String?
}

// MARK: - Буфер обмена ПК (v3.3)

struct PCClipState: Decodable {
    var ok: Bool?
    var text: String?
    var id: String?
    var at: String?
    var ageSec: Int?
}

// MARK: - v6.16: «Расширения и память» (`/cgi-bin/extensions`)

/// Память роутера в МБ — те же поля, что CGI `extensions` читает из /proc/meminfo.
struct ExtensionsMemory: Decodable, Equatable {
    var totalMb: Int?
    var availableMb: Int?
    var usedMb: Int?
    var swapUsedMb: Int?
    var swapTotalMb: Int?
}

/// Одно расширение роутера (служба из белого списка CGI `extensions`).
struct ExtensionInfo: Decodable, Identifiable, Equatable {
    var id: String
    var title: String?
    /// `heavy` — тяжёлое, `light` — среднее/лёгкое, `off` — выключено.
    var category: String?
    /// Подробное описание: что это и что именно перестанет работать при выключении.
    var description: String?
    var warning: String?
    var impact: String?
    var running: Bool?
    var enabled: Bool?
    var rssMb: Int?
    var swapMb: Int?
    var pids: [Int]?
    var safeToToggle: Bool?

    /// Включено ли с точки зрения тумблера: работает сейчас или стоит в автозапуске.
    var isOn: Bool { running == true || enabled == true }
}

struct ExtensionsListResponse: Decodable {
    var ok: Bool?
    var error: String?
    var memory: ExtensionsMemory?
    var extensions: [ExtensionInfo]?
    var count: Int?
}

/// Ответ `POST ?action=set`: `extension` — зарезервированное слово Swift,
/// поэтому свойство `item` читает JSON-ключ `extension`.
struct ExtensionSetResponse: Decodable {
    var ok: Bool?
    var error: String?
    var item: ExtensionInfo?
    var memory: ExtensionsMemory?
    var message: String?
    var steps: [String]?

    enum CodingKeys: String, CodingKey {
        case ok, error, memory, message, steps
        case item = "extension"
    }
}

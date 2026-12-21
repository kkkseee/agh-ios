import Foundation

// MARK: - OpenClash: группы, узлы, правила (v3.2)

struct ProxyMember: Decodable, Identifiable, Hashable {
    var name: String
    var type: String = ""
    var delayMs: Int?
    var udp: Bool?

    var id: String { name }

    var delayText: String {
        guard let delayMs, delayMs > 0 else { return "—" }
        return "\(delayMs) мс"
    }

    var delayTint: String {
        guard let delayMs, delayMs > 0 else { return "secondary" }
        if delayMs < 120 { return "green" }
        if delayMs < 300 { return "orange" }
        return "red"
    }
}

struct ProxyGroupInfo: Decodable, Identifiable, Hashable {
    var name: String
    var type: String = ""
    var now: String = ""
    var members: [ProxyMember] = []
    var count: Int = 0
    /// v3.2.1: auto — группа выбирает сама, select/override — ручной выбор
    var mode: String?
    var manualNode: String?

    var id: String { name }

    var isSelector: Bool { type == "Selector" }
    var isAuto: Bool { type == "URLTest" || type == "Fallback" }

    /// Ручной узел включён пользователем (и его можно вернуть к автоподбору).
    var isManual: Bool {
        let value = (mode ?? "auto").lowercased()
        return value == "select" || value == "override"
    }

    var typeTitle: String {
        switch type {
        case "Selector": return "выбор вручную"
        case "URLTest": return "самый быстрый"
        case "Fallback": return "по очереди"
        case "LoadBalance": return "распределение"
        default: return type
        }
    }
}

struct ProxyGroupsResponse: Decodable {
    var ok: Bool?
    var groups: [ProxyGroupInfo]?
    var total: Int?
    var error: String?
}

/// v3.2.1: любой доступный сервер (подписка или свой узел) для любой группы.
struct AvailableNode: Decodable, Identifiable, Hashable {
    var name: String
    var type: String = ""
    var delayMs: Int?
    var provider: String = ""
    var own: Bool = false

    var id: String { name }

    var delayText: String {
        guard let delayMs, delayMs > 0 else { return "—" }
        return "\(delayMs) мс"
    }

    var delayTint: String {
        guard let delayMs, delayMs > 0 else { return "secondary" }
        if delayMs < 120 { return "green" }
        if delayMs < 300 { return "orange" }
        return "red"
    }

    var sourceTitle: String {
        if own { return "свой узел" }
        return provider.isEmpty ? "подписка" : provider
    }
}

struct ManualGroupState: Decodable, Hashable {
    var mode: String?
    var node: String?
}

struct AllNodesResponse: Decodable {
    var ok: Bool?
    var total: Int?
    var alive: Int?
    var nodes: [AvailableNode]?
    var manual: [String: ManualGroupState]?
    var error: String?
}

struct ClashRule: Decodable, Identifiable, Hashable {
    var index: Int
    var rule: String
    var type: String = ""
    var value: String = ""
    var target: String = ""
    var ghm: Bool = false
    /// v6.11: номер строки в `openclash_custom_rules.list` и доп. параметры
    /// правила (`no-resolve` у IP-CIDR) — из исправленного `action=rules`.
    var line: Int? = nil
    var options: [String]? = nil

    var id: Int { index }

    var friendlyType: String {
        switch type.uppercased() {
        case "DOMAIN": return "домен"
        case "DOMAIN-SUFFIX": return "домен и поддомены"
        case "DOMAIN-KEYWORD": return "слово в домене"
        case "DOMAIN-REGEX": return "регулярка"
        case "GEOSITE": return "категория"
        case "GEOIP": return "страна IP"
        case "IP-CIDR", "IP-CIDR6": return "подсеть"
        case "SRC-IP-CIDR": return "IP устройства"
        case "RULE-SET": return "набор правил"
        case "PROCESS-NAME", "PROCESS-PATH": return "программа"
        case "MATCH": return "всё остальное"
        default: return type
        }
    }
}

struct ClashRulesResponse: Decodable {
    var ok: Bool?
    var rules: [ClashRule]?
    var count: Int?
    var file: String?
    var error: String?
}

struct RuleActionResult: Decodable {
    var ok: Bool?
    var rule: String?
    var removed: String?
    var applied: Bool?
    var restartS: Double?
    var already: Bool?
    var error: String?
}

struct NodeSwitchResult: Decodable {
    var ok: Bool?
    var group: String?
    var node: String?
    var previous: String?
    var now: String?
    var restored: String?
    var error: String?
}

struct WhyRule: Decodable, Hashable {
    var type: String
    var payload: String
    var proxy: String
}

struct WhyResult: Decodable {
    var ok: Bool?
    var domain: String?
    var rules: [WhyRule]?
    var group: String?
    var node: String?
    var fallback: Bool?
    var error: String?
}

// MARK: - Tailscale

struct TailscalePeer: Decodable, Identifiable, Hashable {
    var id: String
    var name: String
    var dns: String = ""
    var ip: String = ""
    var os: String = ""
    var online: Bool = false
    var exitNode: Bool = false
    var exitNodeOption: Bool = false
    var lastSeen: String = ""
    var active: Bool = false

    var osIcon: String {
        switch os.lowercased() {
        case "ios": return "iphone"
        case "macos": return "macbook"
        case "windows": return "desktopcomputer"
        case "linux": return "terminal"
        case "android": return "candybarphone"
        default: return "network"
        }
    }

    var lastSeenText: String {
        guard !lastSeen.isEmpty else { return online ? "в сети" : "неизвестно" }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = formatter.date(from: lastSeen) else { return lastSeen }
        return ToolFormat.dayTime(date)
    }
}

struct TailscaleSelf: Decodable, Hashable {
    var name: String = ""
    var ip: String = ""
    var os: String = ""
    var online: Bool = false
}

struct TailscaleInfo: Decodable {
    var ok: Bool?
    var backend: String?
    var peers: [TailscalePeer]?
    var online: Int?
    var total: Int?
    var adminUrl: String?
    var error: String?
    // v4.1.7: узлы из Tailscale Cloud API (включая ожидающих одобрения)
    var devices: [TailscaleDevice]?
    var pending: Int?
    var apiOk: Bool?
    var apiError: String?
    var localOk: Bool?
    var localError: String?
    var tag: String?
}

/// Узел тайлнета из `GET /tailnet/-/devices` (CGI `/cgi-bin/tailscale`).
struct TailscaleDevice: Decodable, Identifiable, Hashable {
    var id: String = ""
    var nodeId: String = ""
    var name: String = ""
    var hostname: String = ""
    var dns: String = ""
    var ip: String = ""
    var ips: [String] = []
    var os: String = ""
    var authorized: Bool = true
    var online: Bool = false
    var connected: Bool = false
    var lastSeen: String = ""
    var created: String = ""
    var expires: String = ""
    var tags: [String] = []
    var clientVersion: String = ""
    var updateAvailable: Bool = false
    var isSelf: Bool = false
    var user: String = ""

    var osIcon: String {
        switch os.lowercased() {
        case "ios": return "iphone"
        case "macos": return "macbook"
        case "windows": return "desktopcomputer"
        case "linux": return "terminal"
        case "android": return "candybarphone"
        case "androidtv": return "appletv"
        case "tvos": return "appletv"
        default: return "network"
        }
    }

    /// «2 дня назад» / «вчера в 21:40» — для офлайн-узлов.
    var lastSeenText: String {
        guard !lastSeen.isEmpty else { return online ? "в сети" : "неизвестно" }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = fractional.date(from: lastSeen) ?? plain.date(from: lastSeen) else {
            return lastSeen
        }
        let relative = RelativeDateTimeFormatter()
        relative.locale = Locale(identifier: "ru_RU")
        relative.unitsStyle = .short
        return relative.localizedString(for: date, relativeTo: Date())
    }
}

/// Ответ на действия с Tailscale (`authorize`, `delete`, `create_key`).
struct TailscaleAction: Decodable {
    var ok: Bool?
    var error: String?
    var message: String?
    var deviceId: String?
    var key: String?
    var id: String?
    var expires: String?
    var expirySeconds: Int?
    var tags: [String]?
    var command: String?
}

/// Одноразовый Auth Key, показанный пользователю.
struct TailscaleAuthKey: Identifiable, Hashable {
    let id: String
    let key: String
    let expires: String
    let seconds: Int

    var expiresText: String {
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        guard let date = plain.date(from: expires) else { return "\(seconds / 60) мин" }
        return ToolFormat.dayTime(date)
    }
}

// MARK: - Кабели, MAC, диск, пинг

struct CablePort: Decodable, Identifiable, Hashable {
    var port: String
    var iface: String
    var up: Bool = false
    var speedMbit: Int?
    var duplex: String = ""

    var id: String { iface }

    var speedText: String {
        guard up else { return "нет линка" }
        guard let speedMbit else { return "линк" }
        if speedMbit >= 1000 { return "\(speedMbit / 1000) Гбит/с" }
        return "\(speedMbit) Мбит/с"
    }

    var isWan: Bool { port.uppercased().hasPrefix("WAN") }
}

struct WanMacInfo: Decodable {
    var ok: Bool?
    var device: String?
    var mac: String?
    var custom: Bool?
    var factory: String?
    var override: String?
    var requested: String?
    var reloadS: Double?
    var error: String?
}

struct SSDInfo: Decodable {
    var ok: Bool?
    var mount: String?
    var totalGb: Double?
    var freeGb: Double?
    var usedPct: Double?
    var device: String?
    var model: String?
    var tempC: String?
    var health: String?
    var smartAvailable: Bool?
    var error: String?
}

struct PingItem: Decodable, Identifiable, Hashable {
    var ok: Bool?
    var host: String
    var avgMs: Double?
    var lossPct: Int?
    var alive: Bool?
    var title: String = ""

    var id: String { host }

    var tint: String {
        guard alive == true, let lossPct, lossPct < 100 else { return "red" }
        guard let avgMs else { return "orange" }
        if avgMs < 30 { return "green" }
        if avgMs < 90 { return "orange" }
        return "red"
    }

    var valueText: String {
        guard alive == true else { return "нет ответа" }
        let avg = avgMs.map { String(format: "%.0f мс", $0) } ?? "—"
        if let lossPct, lossPct > 0 { return "\(avg) · \(lossPct)% потерь" }
        return avg
    }
}

struct PingResponse: Decodable {
    var ok: Bool?
    var items: [PingItem]?
    var ts: String?
    var error: String?
}

struct SysInfo: Decodable {
    var ok: Bool?
    var ts: String?
    var mac: WanMacInfo?
    var cables: [CablePort]?
    var ssd: SSDInfo?
    var cablesError: String?
    var error: String?
}

struct DevicesResponseV32: Decodable {
    var ok: Bool?
    var count: Int?
    var online: Int?
    var counts: [String: Int]?
    var devices: [RouterDevice]?
    var cables: [CablePort]?
    var vpnDefault: String?
    var error: String?
}

// MARK: - AdGuard Home: DNS rewrite и временный белый список

struct AGHRewrite: Codable, Identifiable, Hashable {
    var domain: String
    var answer: String

    var id: String { domain + "|" + answer }
}

struct AGHRewrites: Decodable {
    var rewrites: [AGHRewrite]?
}

struct AGHTempRule: Codable, Identifiable, Hashable {
    var rule: String
    var until: Double
    var domain: String
    var title: String

    var id: String { rule }

    var leftText: String {
        let left = Int(until - Date().timeIntervalSince1970)
        if left <= 0 { return "истекло" }
        if left < 60 { return "\(left) с" }
        if left < 3600 { return "\(left / 60) мин" }
        return "\(left / 3600) ч \((left % 3600) / 60) мин"
    }
}

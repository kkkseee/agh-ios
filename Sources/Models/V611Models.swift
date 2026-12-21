import Foundation

// MARK: - v6.11: правила OpenClash, списки GitHub (RULE-SET) и группы прокси
//
// Контракт — work/oc_edit_20261221/CONTRACT_AGH_611.md (CGI /cgi-bin/openclash).
// Декодер ToolsClient использует .convertFromSnakeCase: ключи `file_exists`,
// `restart_s`, `new_rule` превращаются в `fileExists`, `restartS`, `newRule`,
// а `ruleCount`, `updatedAt`, `hitCount` приходят как есть и декодируются
// свойствами с теми же именами.

struct ClashAllRulesResponse: Decodable {
    var ok: Bool?
    var ts: String?
    var rules: [ClashFullRule]?
    var providers: [ClashRuleProvider]?
    var targets: [ClashRuleTarget]?
    var error: String?
}

struct ClashFullRule: Decodable, Identifiable, Hashable {
    var index: Int
    var type: String = ""
    var payload: String = ""
    var target: String = ""
    var hitCount: Int = 0
    /// `overwrite` | `custom` | `builtin`
    var source: String = ""
    var file: String = ""
    var line: Int?

    var id: Int { index }

    /// Тип правила из mihomo (`RuleSet`, `DomainSuffix`, `IPCIDR`, …) в
    /// каноническую запись строки правила (`RULE-SET`, `DOMAIN-SUFFIX`, `IP-CIDR`).
    var canonicalType: String { ClashRuleType.canonical(type) }

    /// Можно ли править/удалять/перемещать: только активные строки файлов
    /// (`source=custom|overwrite` и известен номер строки). `builtin` —
    /// встроенные правила гео-баз, их не редактируем.
    var editable: Bool {
        line != nil && (source == "custom" || source == "overwrite")
    }

    /// Строка правила как в файле — для поиска и показа.
    var rawLine: String {
        let t = canonicalType
        if t == "MATCH" { return "MATCH,\(target)" }
        return "\(t),\(payload),\(target)"
    }
}

/// Маппинг типов правил между mihomo и записью в файле. Список допустимых
/// типов — `RULE_TYPES` из CGI (`openclash.new`).
enum ClashRuleType {
    static let allowed: [String] = [
        "DOMAIN", "DOMAIN-SUFFIX", "DOMAIN-KEYWORD", "DOMAIN-REGEX",
        "GEOSITE", "GEOIP", "IP-CIDR", "IP-CIDR6", "SRC-IP-CIDR",
        "PROCESS-NAME", "PROCESS-PATH", "RULE-SET", "SRC-PORT",
        "DST-PORT", "NETWORK", "MATCH",
    ]

    static func canonical(_ mihomo: String) -> String {
        switch mihomo {
        case "RuleSet": return "RULE-SET"
        case "DomainSuffix": return "DOMAIN-SUFFIX"
        case "Domain": return "DOMAIN"
        case "DomainKeyword": return "DOMAIN-KEYWORD"
        case "DomainRegex": return "DOMAIN-REGEX"
        case "GeoIP": return "GEOIP"
        case "GeoSite": return "GEOSITE"
        case "IPCIDR": return "IP-CIDR"
        case "IPCIDR6": return "IP-CIDR6"
        case "SrcIPCIDR": return "SRC-IP-CIDR"
        case "SrcPort": return "SRC-PORT"
        case "DstPort": return "DST-PORT"
        case "Match": return "MATCH"
        case "ProcessName": return "PROCESS-NAME"
        case "ProcessPath": return "PROCESS-PATH"
        case "Network": return "NETWORK"
        default: return mihomo.uppercased()
        }
    }
}

struct ClashRuleProvider: Decodable, Identifiable, Hashable {
    var name: String
    var url: String = ""
    var host: String = ""
    var interval: Int?
    var path: String = ""
    var file: String = ""
    var fileExists: Bool?
    var size: Int?
    var behavior: String = ""
    var format: String = ""
    var updatedAt: String?
    var ruleCount: Int?
    var live: Bool?

    var id: String { name }
}

struct ClashRuleTarget: Decodable, Identifiable, Hashable {
    var name: String
    var type: String = ""
    var now: String = ""

    var id: String { name }

    /// Группа прокси (Selector / URLTest / Fallback / LoadBalance) — в отличие
    /// от DIRECT и REJECT. Одиночные узлы сервер в цели правил не даёт.
    var isGroup: Bool {
        let t = type.lowercased()
        return t != "direct" && t != "reject" && t != "reject-drop"
    }

    var typeTitle: String {
        switch type {
        case "Selector": return "выбор вручную"
        case "URLTest": return "самый быстрый"
        case "Fallback": return "по очереди"
        case "LoadBalance": return "распределение"
        case "DIRECT": return "напрямую"
        case "REJECT": return "блокировка"
        default: return type
        }
    }

    /// Короткая метка текущего узла: без длинного полного имени с эмодзи.
    var nowShort: String {
        let value = now.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? "—" : value
    }
}

/// Ответ GET `?action=provider_rules&name=<Name>`.
struct RuleProviderContent: Decodable {
    var ok: Bool?
    var name: String?
    var file: String?
    var fileExists: Bool?
    var size: Int?
    var count: Int?
    var rules: [String]?
    var text: String?
    var truncated: Bool?
    var updatedAt: String?
    var ruleCount: Int?
    var error: String?
}

/// Ответ всех POST-действий v6.11 (`provider_update/add`, `rule_update`,
/// `rule_delete`, `rule_add2`, `rule_move`, `group_create`): одно надмножество
/// полей — у каждого действия свои поля заполнены, остальные nil.
struct ClashRuleActionResult: Decodable {
    var ok: Bool?
    var applied: Bool?
    var already: Bool?
    var changed: Bool?
    var name: String?
    var url: String?
    var interval: Int?
    var ruleCount: Int?
    var updatedAt: String?
    var before: String?
    var file: String?
    var backup: String?
    var restartS: Double?
    var source: String?
    var line: Int?
    var newRule: String?
    var oldRule: String?
    var beforeLine: Int?
    var toLine: Int?
    var rule: String?
    var removed: String?
    var type: String?
    var now: String?
    var members: [String]?
    var error: String?
    var detail: String?

    /// Человекочитаемая причина отказа (с хвостом `clash_meta -t`, если он есть).
    var failureText: String? {
        var parts: [String] = []
        if let error, !error.isEmpty { parts.append(error) }
        if let detail, !detail.isEmpty { parts.append(detail) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

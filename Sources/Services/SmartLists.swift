import Foundation

// MARK: - Умный доп-список (blocklist/ в kkkseee/agh-ios)

/// `blocklist/stats.json` — что собрал скрипт `build_extra.py`.
struct SmartListStats: Decodable {
    struct Source: Decodable, Identifiable {
        let title: String
        let url: String
        let in_source: Int
        let already_in_my: Int
        let new: Int
        var id: String { url }
    }

    struct Totals: Decodable {
        let in_sources: Int
        let already_in_my: Int
        let new_rules: Int
        let new_rules_light: Int
        let nextdns_rules: Int
    }

    struct FileInfo: Decodable {
        let url: String
        let rules: Int
        let bytes: Int
    }

    let generated_at: String
    let generated_note: String
    let my_list_url: String
    let my_rules: Int
    let exclusions: [String]
    let sources: [String: Source]
    let totals: Totals
    let files: [String: FileInfo]

    var light: FileInfo? { files["extra_missing_light.txt"] }
    var full: FileInfo? { files["extra_missing_agh.txt"] }
    var nextdns: FileInfo? { files["extra_nextdns_native.txt"] }

    /// «01.12 14:10» из `2026-12-01T14:10:00Z`.
    var generatedShort: String {
        let iso = ISO8601DateFormatter()
        guard let date = iso.date(from: generated_at) else { return generated_note }
        let f = DateFormatter()
        f.dateFormat = "dd.MM HH:mm"
        return f.string(from: date)
    }
}

enum SmartFormat {
    /// 902460 → «902 460».
    static func number(_ value: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.groupingSeparator = " "
        f.maximumFractionDigits = 0
        return f.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    /// 19 048 874 → «18,2 МБ».
    static func bytes(_ value: Int) -> String {
        let mb = Double(value) / 1_048_576
        if mb >= 1 {
            return String(format: "%.1f МБ", mb).replacingOccurrences(of: ".", with: ",")
        }
        return String(format: "%.0f КБ", Double(value) / 1024)
    }

    /// «2026-11-30T16:31:20.000Z» → «30.11 19:31».
    static func shortDate(_ iso: String?) -> String? {
        guard let iso, !iso.isEmpty else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var date = f.date(from: iso)
        if date == nil {
            f.formatOptions = [.withInternetDateTime]
            date = f.date(from: iso)
        }
        guard let date else { return String(iso.prefix(16)).replacingOccurrences(of: "T", with: " ") }
        let out = DateFormatter()
        out.dateFormat = "dd.MM HH:mm"
        return out.string(from: date)
    }
}

/// Результат проверки домена в AdGuard Home.
struct AGHDomainCheck {
    let domain: String
    let reason: String
    let rules: [String]
    let filterNames: [String]

    var isBlocked: Bool {
        reason.lowercased().contains("filtered") || reason == "SafeBrowsing" || reason == "Parental"
    }

    var title: String {
        if isBlocked { return "Заблокирован" }
        if reason.isEmpty || reason.lowercased() == "notfiltered" { return "Не блокируется" }
        return reason
    }
}

// MARK: - AdGuard Home: проверка домена, КПД фильтров, удаление списка

extension AGHClient {
    /// Проверка домена по всем включённым фильтрам AGH (`/control/filtering/check_host`).
    func checkDomain(_ domain: String) async -> AGHDomainCheck? {
        let name = domain
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .split(separator: "/").first.map(String.init) ?? ""
        guard !name.isEmpty, name.contains(".") else { return nil }
        guard let enc = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let data = try? await request("/control/filtering/check_host?name=\(enc)") else {
            return nil
        }
        let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let reason = (obj?["reason"] as? String) ?? ""
        let rawRules = (obj?["rules"] as? [[String: Any]]) ?? []
        let rules = rawRules.compactMap { $0["text"] as? String }
        let ids = rawRules.compactMap { $0["filter_list_id"] as? Int }
        let names = (filtering?.filters ?? [])
            .filter { ids.contains($0.id) }
            .map { $0.name }
        return AGHDomainCheck(domain: name, reason: reason, rules: rules, filterNames: names)
    }

    /// Сколько реальных блокировок дал каждый фильтр по последним записям журнала.
    func filterEfficiency(limit: Int = 1000) async -> [Int: Int] {
        guard let data = try? await request("/control/querylog?limit=\(limit)"),
              let decoded = try? JSONDecoder().decode(QueryLogResponse.self, from: data) else {
            return [:]
        }
        var counts: [Int: Int] = [:]
        for item in decoded.data where item.isBlocked {
            for rule in item.rules ?? [] {
                if let id = rule.filter_list_id, id > 0 {
                    counts[id, default: 0] += 1
                }
            }
        }
        return counts
    }

    /// Число записей журнала, по которым считался КПД.
    func queryLogSample(limit: Int = 1000) async -> Int {
        guard let data = try? await request("/control/querylog?limit=\(limit)"),
              let decoded = try? JSONDecoder().decode(QueryLogResponse.self, from: data) else {
            return 0
        }
        return decoded.data.count
    }

    /// Удалить блоклист из AGH по URL.
    @discardableResult
    func removeFilterList(url: String) async -> Bool {
        do {
            _ = try await request("/control/filtering/remove_url", method: "POST",
                                  body: ["url": url])
            await loadFiltering()
            return true
        } catch {
            lastError = "Не удалилось: \(NetworkErrorFilter.message(for: error) ?? "")"
            return false
        }
    }

    /// Статистика умного доп-списка с GitHub (публичный файл, без ключей).
    func loadSmartStats() async -> SmartListStats? {
        guard let url = URL(string: "https://raw.githubusercontent.com/kkkseee/agh-ios/main/blocklist/stats.json") else {
            return nil
        }
        guard let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
        return try? JSONDecoder().decode(SmartListStats.self, from: data)
    }
}

// MARK: - NextDNS: встроенные списки и Native Tracking Protection

struct NextDNSBuiltin: Decodable, Identifiable, Hashable {
    let id: String
    let name: String?
    let website: String?
    let entries: Int?
    let updatedOn: String?
    let description: String?

    var title: String {
        let n = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? id : n
    }
}

struct NextDNSNative: Decodable, Identifiable, Hashable {
    let id: String

    var title: String {
        switch id {
        case "apple": return "Apple"
        case "windows": return "Windows"
        case "samsung": return "Samsung"
        case "huawei": return "Huawei"
        case "xiaomi": return "Xiaomi"
        case "roku": return "Roku"
        case "alexa": return "Amazon Alexa"
        case "sonos": return "Sonos"
        default: return id.capitalized
        }
    }
}

/// Ответ `/profiles/{id}/privacy`.
struct NextDNSPrivacy: Decodable {
    let blocklists: [NextDNSBuiltin]?
    let natives: [NextDNSNative]?
    let disguisedTrackers: Bool?
}

/// Подпись встроенного списка NextDNS + частые id каталога `nextdns/blocklists`.
enum NextDNSCatalog {
    static let presets: [(id: String, note: String)] = [
        ("hagezi-multi-ultimate", "HaGeZi Ultimate — максимум рекламы, трекеров и скама"),
        ("hagezi-multi-pro", "HaGeZi Multi PRO — строгая защита с меньшим числом ложных"),
        ("oisd", "OISD — проверенный компромисс"),
        ("adguard-dns-filter", "AdGuard DNS filter — база AdGuard для DNS"),
        ("1hosts-xtra", "1Hosts Xtra — самый широкий, может ломать сайты"),
        ("hblock", "hBlock — 100+ источников, тяжёлый"),
        ("anti-ad", "anti-AD — китайская реклама и трекеры"),
        ("steven-black", "Steven Black — классический hosts"),
        ("notrack-tracker-blocklist", "NoTrack — трекеры и malware"),
        ("perflyst-smarttv", "Perflyst Smart-TV — телеметрия телевизоров"),
        ("adguard-russian-filter", "AdGuard Russian — рунет-реклама"),
        ("ru-adlist", "RU AdList — русские баннеры"),
        ("anudeep-blacklist", "Anudeep — индийская реклама"),
        ("goodbye-ads", "GoodbyeAds — мобильная реклама"),
        ("someonewhocares", "Dan Pollock — проверенный hosts"),
        ("peter-lowe", "Peter Lowe — лёгкий трекер-фильтр"),
        ("adaway", "AdAway — мобильная реклама"),
        ("shadowwhisperer-tracking", "ShadowWhisperer — трекеры")
    ]

    static let natives = ["apple", "windows", "samsung", "huawei", "xiaomi", "roku", "alexa", "sonos"]
}

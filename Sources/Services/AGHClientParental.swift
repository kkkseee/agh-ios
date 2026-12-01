import Foundation

// MARK: - Родительский контроль и каталог блоклистов через API AdGuard Home

/// Один клиент AdGuard Home в том виде, в каком его отдаёт /control/clients.
/// Храним исходный словарь целиком: при сохранении отправляем его же с
/// изменёнными полями, чтобы не потерять незнакомые настройки.
struct ParentalClient: Identifiable, Hashable {
    let name: String
    let ids: [String]
    var parental: Bool
    var safeSearch: Bool
    var safeBrowsing: Bool
    var useGlobalServices: Bool
    var services: Set<String>
    var useGlobalSettings: Bool
    let raw: [String: Any]

    var id: String { name }

    static func == (lhs: ParentalClient, rhs: ParentalClient) -> Bool {
        lhs.name == rhs.name && lhs.parental == rhs.parental
            && lhs.safeSearch == rhs.safeSearch && lhs.services == rhs.services
            && lhs.safeBrowsing == rhs.safeBrowsing
    }

    func hash(into hasher: inout Hasher) { hasher.combine(name) }

    init?(dict: [String: Any]) {
        guard let name = dict["name"] as? String, !name.isEmpty else { return nil }
        self.name = name
        self.ids = (dict["ids"] as? [String]) ?? []
        self.parental = (dict["parental_enabled"] as? Bool) ?? false
        self.safeBrowsing = (dict["safebrowsing_enabled"] as? Bool) ?? false
        self.useGlobalServices = (dict["use_global_blocked_services"] as? Bool) ?? true
        self.services = Set((dict["blocked_services"] as? [String]) ?? [])
        self.useGlobalSettings = (dict["use_global_settings"] as? Bool) ?? true
        let safe = (dict["safe_search"] as? [String: Any]) ?? [:]
        self.safeSearch = (safe["enabled"] as? Bool) ?? false
        self.raw = dict
    }

    /// Тело для POST /control/clients/update
    func payload() -> [String: Any] {
        var data = raw
        data["name"] = name
        data["parental_enabled"] = parental
        data["safebrowsing_enabled"] = safeBrowsing
        data["use_global_blocked_services"] = useGlobalServices
        data["blocked_services"] = services.sorted()
        var safe = (raw["safe_search"] as? [String: Any]) ?? [:]
        safe["enabled"] = safeSearch
        if safe["bing"] == nil { safe["bing"] = true }
        if safe["duckduckgo"] == nil { safe["duckduckgo"] = true }
        if safe["google"] == nil { safe["google"] = true }
        if safe["pixabay"] == nil { safe["pixabay"] = true }
        if safe["yandex"] == nil { safe["yandex"] = true }
        if safe["youtube"] == nil { safe["youtube"] = true }
        data["safe_search"] = safe
        return ["name": name, "data": data]
    }
}

struct BlockedService: Identifiable, Hashable {
    let id: String
    let ruleCount: Int
}

/// Пункт каталога готовых блоклистов.
struct BlocklistPreset: Identifiable, Hashable {
    let id: String
    let title: String
    let url: String
    let note: String
    let icon: String
    let tint: String

    static let catalog: [BlocklistPreset] = [
        .init(id: "hagezi", title: "HaGeZi Multi Pro",
              url: "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/adblock/pro.txt",
              note: "Самая полная защита: реклама, трекеры, скам. Может задеть редкие сайты.",
              icon: "shield.lefthalf.filled", tint: "purple"),
        .init(id: "oisd", title: "OISD Big",
              url: "https://big.oisd.nl/",
              note: "Проверенный компромисс: много рекламы и трекеров, минимум ложных срабатываний.",
              icon: "shield.checkered", tint: "blue"),
        .init(id: "adguard", title: "AdGuard DNS filter",
              url: "https://adguardteam.github.io/HostlistsRegistry/assets/filter_1.txt",
              note: "Базовый список AdGuard — стабильный и лёгкий.",
              icon: "checkmark.shield", tint: "green"),
        .init(id: "phishing", title: "Phishing Army",
              url: "https://phishing.army/download/phishing_army_blocklist_extended.txt",
              note: "Свежий анти-фишинг: PhishTank, OpenPhish, CERT.PL и другие.",
              icon: "exclamationmark.shield", tint: "red"),
        .init(id: "smart-light", title: "Умный доп-список (без дублей с My🩷)",
              url: "https://raw.githubusercontent.com/kkkseee/agh-ios/main/blocklist/extra_missing_light.txt",
              note: "Свой список: только то, чего нет в My🩷 — AdGuard DNS/Russian, Phishing Army, NoCoin, телеметрия Apple/LG/Windows/Xiaomi.",
              icon: "sparkles", tint: "purple"),
        .init(id: "trackers", title: "Трекеры Apple / Smart TV",
              url: "https://raw.githubusercontent.com/AdguardTeam/cname-trackers/master/data/combined_disguised_ads_justdomains.txt",
              note: "Слежка телевизоров и приставок через CNAME-трекеры.",
              icon: "tv.badge.wifi", tint: "orange"),
        .init(id: "tif", title: "Threat Intelligence Feeds",
              url: "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/adblock/tif.txt",
              note: "Домены ботнетов и C2. Тяжёлый список — включайте при желании.",
              icon: "ant", tint: "pink")
    ]
}

extension AGHClient {
    // MARK: Клиенты для родительского контроля

    func loadParentalClients() async -> [ParentalClient] {
        do {
            let data = try await request("/control/clients")
            let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
            let rows = (obj["clients"] as? [[String: Any]]) ?? []
            return rows.compactMap { ParentalClient(dict: $0) }
        } catch {
            lastError = NetworkErrorFilter.message(for: error)
            return []
        }
    }

    @discardableResult
    func saveParental(_ client: ParentalClient) async -> Bool {
        do {
            _ = try await request("/control/clients/update", method: "POST",
                                  body: client.payload())
            return true
        } catch {
            lastError = "Не сохранилось: \(NetworkErrorFilter.message(for: error) ?? "")"
            return false
        }
    }

    func loadBlockedServices() async -> [BlockedService] {
        do {
            let data = try await request("/control/blocked_services/all")
            let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
            let rows = (obj["blocked_services"] as? [[String: Any]]) ?? []
            return rows.compactMap { row in
                guard let id = row["id"] as? String else { return nil }
                let rules = (row["rules"] as? [Any])?.count ?? 0
                return BlockedService(id: id, ruleCount: rules)
            }
        } catch {
            lastError = NetworkErrorFilter.message(for: error)
            return []
        }
    }

    // MARK: Каталог блоклистов

    @discardableResult
    func addFilterList(name: String, url: String) async -> Bool {
        do {
            _ = try await request("/control/filtering/add_url", method: "POST",
                                  body: ["name": name, "url": url, "whitelist": false])
            await loadFiltering()
            return true
        } catch {
            lastError = "Не добавилось: \(NetworkErrorFilter.message(for: error) ?? "")"
            return false
        }
    }

    @discardableResult
    func setFilterEnabled(url: String, enabled: Bool) async -> Bool {
        guard let list = filtering?.filters?.first(where: { $0.url == url }) else {
            return false
        }
        do {
            _ = try await request("/control/filtering/set_url", method: "POST",
                                  body: ["url": url,
                                         "data": ["name": list.name, "url": url,
                                                  "enabled": enabled]])
            await loadFiltering()
            return true
        } catch {
            lastError = "Не переключилось: \(NetworkErrorFilter.message(for: error) ?? "")"
            return false
        }
    }

    func filterList(url: String) -> FilterList? {
        filtering?.filters?.first { $0.url == url }
    }

    func loadFiltering() async {
        do {
            let data = try await request("/control/filtering/status")
            filtering = try? JSONDecoder().decode(FilteringStatus.self, from: data)
        } catch {
            lastError = NetworkErrorFilter.message(for: error)
        }
    }

    // MARK: Общие фильтры

    @discardableResult
    func setFilteringEnabled(_ enabled: Bool) async -> Bool {
        do {
            _ = try await request("/control/filtering/config", method: "POST",
                                  body: ["enabled": enabled,
                                         "interval": filtering?.interval ?? 24])
            await loadFiltering()
            return true
        } catch {
            lastError = NetworkErrorFilter.message(for: error)
            return false
        }
    }
}

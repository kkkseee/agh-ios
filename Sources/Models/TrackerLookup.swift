import Foundation

struct TrackerInfo {
    let name: String
    let category: String
    let source: String
    /// Корневой домен сайта бренда из trackers.json (`entry.url`), если он есть:
    /// `https://www.youtube.com/` → `youtube.com`. Резерв для иконок CDN-доменов.
    let site: String?
}

private struct TrackersRawDB: Decodable {
    let categories: [String: String]
    let trackers: [String: TrackerEntry]
    let trackerDomains: [String: String]

    struct TrackerEntry: Decodable {
        let name: String
        let categoryId: Int
        let url: String?
    }
}

enum TrackerLookup {
    private static let categoryLabels: [String: String] = [
        "audio_video_player": "Audio / Video Player",
        "comments": "Comments",
        "customer_interaction": "Customer Interaction",
        "pornvertising": "Pornvertising",
        "advertising": "Advertising",
        "essential": "Essential",
        "site_analytics": "Site Analytics",
        "social_media": "Social Media",
        "misc": "Misc",
        "cdn": "CDN",
        "hosting": "Hosting",
        "unknown": "Unknown",
        "extensions": "Extensions",
        "email": "Email",
        "consent": "Consent",
        "telemetry": "Telemetry",
        "mobile_analytics": "Mobile Analytics",
    ]

    /// v6.29: готовый индекс «домен → TrackerInfo» собирается один раз при
    /// декодировании trackers.json (в фоне, `warmUp`). Поиск — только словарь
    /// и обход родителей, без повторного разбора URL/категорий на каждый
    /// вызов (раньше `find` делал это для каждой ячейки/иконки).
    private static let index: [String: TrackerInfo]? = {
        guard let url = Bundle.main.url(forResource: "trackers", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let raw = try? JSONDecoder().decode(TrackersRawDB.self, from: data) else {
            return nil
        }
        var byTracker: [String: TrackerInfo] = [:]
        var out: [String: TrackerInfo] = [:]
        out.reserveCapacity(raw.trackerDomains.count)
        for (domain, key) in raw.trackerDomains {
            if let cached = byTracker[key] {
                out[domain] = cached
                continue
            }
            guard let entry = raw.trackers[key] else { continue }
            let rawCat = raw.categories[String(entry.categoryId)] ?? "unknown"
            let catName = categoryLabels[rawCat] ?? rawCat.replacingOccurrences(of: "_", with: " ").capitalized
            var site: String?
            if let rawURL = entry.url, let host = URL(string: rawURL)?.host?.lowercased() {
                let root = DomainRoot.of(host)
                if !root.isEmpty { site = root }
            }
            let info = TrackerInfo(name: entry.name, category: catName,
                                   source: "Whotracks.me", site: site)
            byTracker[key] = info
            out[domain] = info
        }
        return out
    }()

    /// v6.17: прогрев `trackers.json` (686 КБ) в фоне на старте приложения —
    /// первая прокрутка Журнала не декодирует его на главном потоке.
    static func warmUp() {
        _ = Task.detached(priority: .utility) {
            _ = index
        }
    }

    static func find(_ domain: String) -> TrackerInfo? {
        guard let index else { return nil }
        let host = domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
        guard !host.isEmpty else { return nil }
        // Точный домен, затем поднимаемся по родителям (как trackers.ts):
        // a.b.example.com → b.example.com → example.com → com.
        var candidate = host[...]
        while true {
            if let info = index[String(candidate)] { return info }
            guard let dot = candidate.firstIndex(of: ".") else { return nil }
            let next = candidate.index(after: dot)
            if next >= candidate.endIndex { return nil }
            candidate = candidate[next...]
        }
    }
}

import Foundation

struct TrackerInfo {
    let name: String
    let category: String
    let source: String
    /// Корневой домен сайта бренда из trackers.json (`entry.url`), если он есть:
    /// `https://www.youtube.com/` → `youtube.com`. Резерв для иконок CDN-доменов.
    let site: String?
}

private struct TrackersDB: Decodable {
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
    private static let db: TrackersDB? = {
        guard let url = Bundle.main.url(forResource: "trackers", withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        return try? JSONDecoder().decode(TrackersDB.self, from: data)
    }()

    /// v6.17: прогрев `trackers.json` (686 КБ) в фоне на старте приложения —
    /// первая прокрутка Журнала не декодирует его на главном потоке.
    static func warmUp() {
        _ = Task.detached(priority: .utility) {
            _ = db
        }
    }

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

    static func find(_ domain: String) -> TrackerInfo? {
        guard let db else { return nil }
        let host = domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
        let parts = host.split(separator: ".").map(String.init)
        guard !parts.isEmpty else { return nil }

        // Match exact domain first, then walk up parent domains (matches AdGuardHome trackers.ts)
        for i in 0..<parts.count {
            let candidate = parts[i...].joined(separator: ".")
            if let trackerKey = db.trackerDomains[candidate],
               let entry = db.trackers[trackerKey] {
                let rawCat = db.categories[String(entry.categoryId)] ?? "unknown"
                let catName = categoryLabels[rawCat] ?? rawCat.replacingOccurrences(of: "_", with: " ").capitalized
                var site: String?
                if let rawURL = entry.url, let host = URL(string: rawURL)?.host?.lowercased() {
                    let root = DomainRoot.of(host)
                    if !root.isEmpty { site = root }
                }
                return TrackerInfo(name: entry.name, category: catName,
                                   source: "Whotracks.me", site: site)
            }
        }
        return nil
    }
}

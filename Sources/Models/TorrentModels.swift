import Foundation

// MARK: - Мультипоиск раздач (v4.0)

/// Одна раздача из мультипоиска на роутере: Knaben, APIBay, RuTracker, RuTor.
struct TorrentHit: Decodable, Identifiable, Hashable {
    var name: String
    var magnet: String
    var info_hash: String
    var size: Int
    var size_text: String
    var seeders: Int
    var leechers: Int
    var category: String
    var source: String
    var uploader: String
    var torrent_id: String
    /// Готовые бейджи с роутера: FLAC, Hi-Res, 4K, HDR, Remux…
    var tags: [String]
    var quality_rank: Int
    /// movie / tv / music
    var kind: String
    /// Такой файл уже лежит на SSD.
    var on_disk: Bool

    var id: String { info_hash.isEmpty ? name + source : info_hash }

    var canDownload: Bool { !magnet.isEmpty }

    var isMusic: Bool { kind == "music" }
    var isVideo: Bool { kind == "movie" || kind == "tv" }

    var seedersText: String { seeders > 999 ? "\(seeders / 1000)K" : "\(seeders)" }

    /// Цвет бейджа качества: FLAC/Hi-Res — золото и фиолетовый, 4K — синий.
    func tagColor(_ tag: String) -> Int {
        switch tag {
        case "FLAC", "ALAC": return 0
        case "Hi-Res": return 1
        case "Lossless": return 2
        case "4K", "HDR", "Remux": return 3
        case "Vinyl": return 4
        default: return 5
        }
    }

    enum CodingKeys: String, CodingKey {
        case name, magnet, info_hash, size, size_text, seeders, leechers
        case category, source, uploader, torrent_id, tags, quality_rank, kind, on_disk
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        magnet = try c.decodeIfPresent(String.self, forKey: .magnet) ?? ""
        info_hash = try c.decodeIfPresent(String.self, forKey: .info_hash) ?? ""
        size = try c.decodeIfPresent(Int.self, forKey: .size) ?? 0
        size_text = try c.decodeIfPresent(String.self, forKey: .size_text) ?? ""
        seeders = try c.decodeIfPresent(Int.self, forKey: .seeders) ?? 0
        leechers = try c.decodeIfPresent(Int.self, forKey: .leechers) ?? 0
        category = try c.decodeIfPresent(String.self, forKey: .category) ?? ""
        source = try c.decodeIfPresent(String.self, forKey: .source) ?? ""
        uploader = try c.decodeIfPresent(String.self, forKey: .uploader) ?? ""
        torrent_id = try c.decodeIfPresent(String.self, forKey: .torrent_id) ?? ""
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        quality_rank = try c.decodeIfPresent(Int.self, forKey: .quality_rank) ?? 0
        kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? ""
        on_disk = try c.decodeIfPresent(Bool.self, forKey: .on_disk) ?? false
    }
}

struct TorrentSearchResponse: Decodable {
    var ok: Bool?
    var q: String?
    var cat: String?
    var quality: String?
    var results: [TorrentHit]?
    var total: Int?
    /// Состояние источников: ok / blocked / needs_account / no_credentials / unreachable.
    var sources: [String: String]?
    var cached_on_disk: Int?
    var took_ms: Int?
    var error: String?
}

struct TorrentProgress: Decodable {
    var progress: Double = 0
    var dlspeed: Int = 0
    var state: String = ""
    var name: String = ""

    var percent: Int { Int(progress.rounded()) }
    var speedText: String {
        guard dlspeed > 0 else { return "" }
        let mb = Double(dlspeed) / 1_048_576.0
        return mb >= 1 ? String(format: "%.1f МБ/с", mb) : String(format: "%.0f КБ/с", Double(dlspeed) / 1024.0)
    }

    var isFinished: Bool {
        progress >= 100 || state.hasPrefix("uploading") || state.hasPrefix("stalledUP")
            || state.hasPrefix("pausedUP") || state.hasPrefix("queuedUP")
    }
}

struct TorrentStatusResponse: Decodable {
    var ok: Bool?
    var torrents: [String: TorrentProgress]?
    var dl_speed: Double?
    var error: String?
}

struct RecentFiles: Decodable {
    var ok: Bool?
    var days: Int?
    var count: Int?
    var entries: [FileEntry]?
}

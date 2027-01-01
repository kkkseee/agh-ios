import Foundation

// MARK: - Статус роутера (/cgi-bin/router_status)

struct RouterStatus: Codable, Equatable {
    struct Mem: Codable, Equatable {
        var total_mb: Double?
        var available_mb: Double?
        var free_mb: Double?
        var buffers_mb: Double?
        var swap_total_mb: Double?
        var swap_free_mb: Double?
        var used_pct: Double?
    }

    struct CPU: Codable, Equatable {
        var percent: Double?
    }

    struct Service: Codable, Identifiable, Equatable {
        var id: String
        var name: String
        var running: Bool?
        var procs: Double?
        var restartable: Bool?
        var http: Bool?
    }

    var ok: Bool?
    var ts: String?
    var uptime_s: Double?
    var mem: Mem?
    var cpu: CPU?
    var services: [Service]?
    // v3.0: температуры и «в сети ли ПК»
    var router_uptime_sec: Double?
    var router_temp_c: Double?
    var pc_temp_c: Double?
    var pc_temp_age_sec: Double?
    var pc_online: Bool?
    var pc_temp_at: String?
}

// MARK: - Узлы xfizz.cc (/xray_subs.json)

struct XraySubs: Codable {
    struct Node: Codable, Identifiable {
        var id: String { name }
        var name: String
        var proto: String?
        var host: String?
        var port: Double?
        var transport: String?
        var security: String?
        var flow: String?
        var sni: String?
        var fp: String?
        var mode: String?
        var ping_ms: Double?
        var ping_mode: String?
    }

    var updated_at: String?
    var expire_label: String?
    var used_gb: Double?
    var total: Double?
    var online: Double?
    var nodes: [Node]?
}

struct XraySwitchResult: Codable {
    var ok: Bool?
    var now: String?
    var name: String?
    var error: String?
    // v3.0: таймер автовозврата узла
    var timer: OpenClashStatus.Timer?
    var reverted_to: String?
    var minutes: Int?
}

struct XraySpeedResult: Codable {
    var ok: Bool?
    var name: String?
    var mbps: Double?
    var error: String?
}

struct RouterActionResult: Codable {
    var ok: Bool?
    var restarted: String?
    var took_s: Double?
    var service: RouterStatus.Service?
    var error: String?
}

// MARK: - OpenClash (/cgi-bin/openclash)

struct OpenClashStatus: Codable {
    struct Timer: Codable {
        var target: String?
        var revert_to: String?
        var minutes: Int?
        var expires_at: Double?
        var remaining_sec: Double?
        var active: Bool?
    }

    struct Service: Codable, Identifiable {
        var id: String
        var name: String
        var running: Bool?
    }

    var ok: Bool?
    var ts: String?
    var fallback_now: String?
    var auto_now: String?
    var se1_now: String?
    var auto_chain: [String]?
    var on_reserve: Bool?
    var reserve_node: String?
    var pinned: Bool?
    var timer: Timer?
    var services: [Service]?
    var error: String?
}

struct OpenClashServers: Codable {
    struct Server: Codable, Identifiable {
        var name: String
        var delay_ms: Int?
        var id: String { name }
    }

    var ok: Bool?
    var source: String?
    var total: Int?
    var alive: Int?
    var active: String?
    var primary: String?
    var auto: String?
    var servers: [Server]?
    var error: String?
}

struct OpenClashSelectResult: Codable {
    var ok: Bool?
    var switched: Bool?
    var node: String?
    var current_before: String?
    var revert_to: String?
    var fallback_now: String?
    var minutes: Int?
    var timer: OpenClashStatus.Timer?
    var error: String?
}

struct OpenClashRevertResult: Codable {
    var ok: Bool?
    var reverted_to: String?
    var fallback_now: String?
    var error: String?
}

struct OpenClashSimpleResult: Codable {
    var ok: Bool?
    var target: String?
    var mbps: Double?
    var servers: Int?
    var error: String?
}

// MARK: - Кто в Wi-Fi (/cgi-bin/openclash?action=wifi)

struct WifiClientsResponse: Codable {
    struct Client: Codable, Identifiable {
        var ip: String = ""
        var mac: String?
        var host: String?
        /// v3.2.1: имя с сервера (alias > host > ip)
        var display: String?
        var alias: String?
        var band: String?
        var iface: String?
        var signal_dbm: Double?
        var wired: Bool?
        /// v6.38: один клиент без `ip` больше не валит декодирование всего
        /// ответа (раньше `wifi` оставался `nil` и карточка показывала 0).
        var id: String { ip.isEmpty ? (mac ?? host ?? "client") : ip }

        enum CodingKeys: String, CodingKey {
            case ip, mac, host, display, alias, band, iface, signal_dbm, wired
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            ip = (try? c.decodeIfPresent(String.self, forKey: .ip)) ?? ""
            mac = try? c.decodeIfPresent(String.self, forKey: .mac)
            host = try? c.decodeIfPresent(String.self, forKey: .host)
            display = try? c.decodeIfPresent(String.self, forKey: .display)
            alias = try? c.decodeIfPresent(String.self, forKey: .alias)
            band = try? c.decodeIfPresent(String.self, forKey: .band)
            iface = try? c.decodeIfPresent(String.self, forKey: .iface)
            wired = try? c.decodeIfPresent(Bool.self, forKey: .wired)
            // signal_dbm на роутере бывает числом или строкой — понимаем оба вида.
            if let v = try? c.decodeIfPresent(Double.self, forKey: .signal_dbm) {
                signal_dbm = v
            } else if let s = try? c.decodeIfPresent(String.self, forKey: .signal_dbm) {
                signal_dbm = Double(s)
            }
        }

        /// Человеческое имя: display > alias > host > ip.
        var shownName: String {
            for value in [display, alias, host] {
                if let value, !value.trimmingCharacters(in: .whitespaces).isEmpty {
                    return value
                }
            }
            return ip
        }
    }

    var ok: Bool?
    var clients: [Client]?
    var count: Int?
    var counts: [String: Int]?
    var pc_temp_c: Double?
    var error: String?
}

// MARK: - Внешний IP (/cgi-bin/openclash?action=extip)

struct ExternalIPInfo: Codable {
    var ok: Bool?
    var ip: String?
    var country: String?
    var colo: String?
    var warp: String?
    var ping_cloudflare_ms: Double?
    var ping_google_ms: Double?
    var error: String?
}

// MARK: - Медиа: Navidrome и TorrServer (/cgi-bin/media)

struct MediaState: Codable {
    struct Navidrome: Codable {
        var ok: Bool?
        var db: Bool?
        var tracks: Int?
        var albums: Int?
        var artists: Int?
        var running: Bool?
        var error: String?
    }

    struct TorrServer: Codable {
        struct Item: Codable, Identifiable {
            var title: String?
            var hash: String?
            var size: Double?
            var stat: Int?
            var loaded: Bool?
            var id: String { hash ?? (title ?? UUID().uuidString) }
        }

        var ok: Bool?
        var running: Bool?
        var count: Int?
        var torrents: [Item]?
        var url: String?
        var error: String?
    }

    var ok: Bool?
    var navidrome: Navidrome?
    var torrserver: TorrServer?
    var error: String?
}

// MARK: - qBittorrent (/cgi-bin/qbit)

struct QbitList: Codable {
    struct Torrent: Codable, Identifiable {
        var hash: String
        var name: String
        var progress: Double?
        var dlspeed: Double?
        var upspeed: Double?
        var size: Double?
        var state: String?
        var eta: Double?
        var ratio: Double?
        var added_on: Double?
        var save_path: String?
        var id: String { hash }
    }

    var ok: Bool?
    var auth_required: Bool?
    var banned: Bool?
    var error: String?
    var count: Int?
    var dl_speed: Double?
    var up_speed: Double?
    var torrents: [Torrent]?
    var states_ru: [String: String]?
    var webui: String?
    // v4.2.4: режим лимита скорости и сами лимиты из /transfer/info
    var speed_mode: Bool?
    var dl_limit: Double?
    var up_limit: Double?
    var connection_status: String?
}

struct QbitActionResult: Codable {
    var ok: Bool?
    var action: String?
    var removed: Int?
    var http_code: Int?
    var detail: String?
    var banned: Bool?
    var deleted: String?
    var files: Bool?
    var auth_required: Bool?
    var error: String?
}

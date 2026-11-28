import Foundation

// MARK: - Статус роутера (/cgi-bin/router_status)

struct RouterStatus: Codable {
    struct Mem: Codable {
        var total_mb: Double?
        var available_mb: Double?
        var free_mb: Double?
        var buffers_mb: Double?
        var swap_total_mb: Double?
        var swap_free_mb: Double?
        var used_pct: Double?
    }

    struct CPU: Codable {
        var percent: Double?
    }

    struct Service: Codable, Identifiable {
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
}

struct XraySpeedResult: Codable {
    var ok: Bool?
    var name: String?
    var mbps: Double?
    var error: String?
}

// MARK: - Рейтинг DoH (/cgi-bin/doh_race)

struct DohRace: Codable {
    struct Server: Codable, Identifiable {
        var id: String
        var name: String
        var host: String?
        var url: String?
        var ok: Bool?
        var last_ms: Double?
        var avg_ms: Double?
        var best_ms: Double?
        var wins: Double?
        var runs: Double?
        var fails: Double?
        var note: String?
    }

    var ok: Bool?
    var updated_at: String?
    var run_no: Double?
    var query: String?
    var last_winner: String?
    var last_winner_ms: Double?
    var servers: [Server]?
    var error: String?
}

struct RouterActionResult: Codable {
    var ok: Bool?
    var restarted: String?
    var took_s: Double?
    var service: RouterStatus.Service?
    var error: String?
}

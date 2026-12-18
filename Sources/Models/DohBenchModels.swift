import Foundation

/// Один DoH-сервер из `/cgi-bin/doh_bench` (list / run).
struct DohBenchServer: Decodable, Identifiable, Hashable {
    var id: String
    var name: String
    var url: String
    var host: String?
    var path: String?
    var enabled: Bool?
    var uciIndex: Int?
    var group: String?
    // Поля живого замера (action=run)
    var ok: Bool?
    var coldMs: Double?
    var warmMs: Double?
    var lossPct: Double?
    var status: Int?
    var error: String?
}

/// Ответ `/cgi-bin/doh_bench?action=list` и `?action=run`.
struct DohBenchResponse: Decodable {
    var ok: Bool?
    var elapsedMs: Double?
    var ts: String?
    var proxy: String?
    var count: Int?
    var enabledCount: Int?
    var servers: [DohBenchServer]?
    var error: String?
}

/// Одно изменение в UCI после `action=apply`.
struct DohApplyChange: Decodable {
    var index: Int?
    var section: String?
    var url: String?
    var enabled: Bool?
}

/// Ответ `/cgi-bin/doh_bench` `{"action":"apply","urls":[…]}`.
struct DohApplyResponse: Decodable {
    var ok: Bool?
    var noop: Bool?
    var restarting: Bool?
    var restartEtaS: Int?
    var enabledNs: Int?
    var backup: String?
    var message: String?
    var error: String?
    var applied: [String]?
    var changed: [DohApplyChange]?
    var added: [DohApplyChange]?
}

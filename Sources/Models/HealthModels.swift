import Foundation

// MARK: - v4.2.0: датчики Flint 4 и аварийный рестарт служб ПК

/// Ответ `/cgi-bin/router_health`. Любое поле, кроме `ok`, может быть `null`:
/// на роутере не всякий датчик доступен (SSD спит, LED-контроллера нет и т.п.).
struct RouterHealth: Codable {
    var ok: Bool?
    var cpuTemp: Double?
    var ssdTemp: Double?
    var ssdWearPct: Double?
    var ledEnabled: Bool?
    var error: String?

    var hasAnySensor: Bool {
        cpuTemp != nil || ssdTemp != nil || ssdWearPct != nil || ledEnabled != nil
    }
}

/// Ответ `/cgi-bin/pc_rescue`: статусы UltraVNC и PickleBridge.
struct PCRescue: Codable {
    var ok: Bool?
    var vnc: String?
    var bridge: String?
    /// Приходит в ответе на рестарт.
    var action: String?
    var status: String?
    var error: String?

    /// «Running» / «Stopped» / «Unknown» → подпись и цвет.
    static func isRunning(_ value: String?) -> Bool {
        (value ?? "").lowercased() == "running"
    }

    static func isStopped(_ value: String?) -> Bool {
        (value ?? "").lowercased() == "stopped"
    }

    static func title(_ value: String?) -> String {
        switch (value ?? "").lowercased() {
        case "running": return "работает"
        case "stopped": return "остановлен"
        case "starting": return "запускается"
        case "restarting": return "перезапускается"
        case "": return "нет данных"
        default: return value ?? "нет данных"
        }
    }
}

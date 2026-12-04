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

/// v4.2.1: рубильник доступа агентов к ПК. Отвечает и `GET`, и `POST`
/// `/cgi-bin/agent_killswitch` в одном формате:
/// `{"ok": true, "pickle": true|false, "muse": true|false}`.
/// `pickle` — мост PickleBridge и облачный доступ к ПК,
/// `muse` — SSH-доступ Muse через службу sshd.
struct AgentKillSwitchState: Codable {
    var ok: Bool?
    var pickle: Bool?
    var muse: Bool?
    var error: String?

    /// Пока роутер не ответил, считаем доступ включённым: пустой тумблер
    /// не должен выглядеть как «всё уже выключено».
    var isPickleOn: Bool { pickle ?? true }
    var isMuseOn: Bool { muse ?? true }
    var allOff: Bool { !isPickleOn && !isMuseOn }

    static func message(target: String, enabled: Bool) -> String {
        switch (target, enabled) {
        case ("pickle", false): return "Pickle: доступ к ПК отключён"
        case ("pickle", true): return "Pickle: доступ к ПК включён"
        case ("muse", false): return "Muse: SSH-доступ отключён"
        case ("muse", true): return "Muse: SSH-доступ включён"
        case ("all", false): return "Все агенты отключены от ПК"
        case ("all", true): return "Доступ агентов к ПК включён"
        default: return enabled ? "Доступ включён" : "Доступ отключён"
        }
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

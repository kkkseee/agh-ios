import Foundation

// MARK: - v5.0.2: Wi-Fi-журнал с роутера (`/cgi-bin/wifi_events`)
//
// Серверная часть (сборщик + CGI) сделана в build 40 и живёт на Flint 4.
// Контракт: `handoffs/📶-wi-fi-журнал-серверная-часть/wifi-events-api.md`.
// Здесь только модели ответа, без выдуманных полей: чего роутер не прислал — то nil.

struct WifiJournalResponse: Codable {
    let ok: Bool?
    let updated: Int?          // epoch последней сборки журнала; 0 — сборщик не запускался
    let pollOk: Bool?          // последний опрос hostapd по ubus удался
    let count: Int?
    let total: Int?
    let events: [WifiJournalEvent]?
    let clients: [WifiJournalClient]?
}

/// Одно событие Wi-Fi: подключился, отключился, выкинул hostapd, ассоциация.
struct WifiJournalEvent: Codable, Identifiable {
    let ts: String?
    let epoch: Int?
    let event: String
    let mac: String?
    let iface: String?
    let ssid: String?
    let band: String?
    let signal: Int?
    let ip: String?
    let host: String?
    let name: String?
    let src: String?           // poll | log | init
    let reason: String?        // только у deauth
    let fromIface: String?     // роуминг между диапазонами

    var id: String { "\(epoch ?? 0)|\(mac ?? "")|\(event)|\(src ?? "")" }

    var date: Date? {
        guard let epoch, epoch > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(epoch))
    }

    /// Имя для ленты: имя устройства → host → MAC.
    var shownName: String {
        let candidates = [name, host, mac]
        for item in candidates {
            if let item, !item.isEmpty { return item }
        }
        return "неизвестное устройство"
    }

    var bandLabel: String {
        guard let band, !band.isEmpty else { return "" }
        return band == "2.4" ? "2.4G" : band + "G"
    }

    /// `src:"init"` — первый снимок журнала, а не настоящее событие.
    var isInitialSnapshot: Bool { (src ?? "") == "init" }

    var title: String {
        switch event {
        case "connect": return "Подключился"
        case "disconnect": return "Отключился"
        case "deauth": return "Выкинул роутер"
        case "new": return "Ассоциация"
        default: return event
        }
    }

    var icon: String {
        switch event {
        case "connect": return "wifi"
        case "disconnect": return "wifi.slash"
        case "deauth": return "exclamationmark.triangle.fill"
        case "new": return "dot.radiowaves.left.and.right"
        default: return "circle"
        }
    }
}

/// Кто сейчас в Wi-Fi (снимок с hostapd через ubus).
struct WifiJournalClient: Codable, Identifiable {
    let mac: String
    let name: String?
    let iface: String?
    let ssid: String?
    let band: String?
    let signal: Int?
    let ip: String?
    let host: String?
    let since: Int?

    var id: String { mac }

    var shownName: String {
        for item in [name, host, mac] {
            if let item, !item.isEmpty { return item }
        }
        return mac
    }

    var bandLabel: String {
        guard let band, !band.isEmpty else { return "" }
        return band == "2.4" ? "2.4G" : band + "G"
    }

    var sinceDate: Date? {
        guard let since, since > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(since))
    }

    /// «подключён 2 ч 10 мин» — от `since` до сейчас.
    var connectedFor: String? {
        guard let sinceDate else { return nil }
        let seconds = Int(Date().timeIntervalSince(sinceDate))
        guard seconds > 0 else { return "только что" }
        if seconds < 60 { return "\(seconds) с" }
        if seconds < 3600 { return "\(seconds / 60) мин" }
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        if h >= 24 { return "\(h / 24) д \(h % 24) ч" }
        return m > 0 ? "\(h) ч \(m) мин" : "\(h) ч"
    }
}

// MARK: - v5.0.2: слепки конфигов и откат (`/cgi-bin/safety`)

struct SafetyListResponse: Codable {
    let ok: Bool?
    let ts: String?
    let memAvailableMb: Int?
    let count: Int?
    let items: [SafetySnapshot]?
    let failedCount: Int?
    let failed: [SafetySnapshot]?
    let restore: SafetyRestoreState?
    let path: String?
    let code: String?
    let error: String?
}

/// Один слепок: `ts` вида `20261209-030142`.
struct SafetySnapshot: Codable, Identifiable {
    let ts: String
    let sizeBytes: Int?
    let reason: String?
    /// ok | fail | unchecked
    let verify: String?
    let verifyAt: String?
    let hasConfig: Bool?
    let hasManifest: Bool?
    let keep: Bool?
    let checked: Int?
    let failed: Int?
    let created: String?

    var id: String { ts }

    var isFailedState: Bool { ts.hasPrefix("failed-") }

    var verifyStatus: SafetyVerifyStatus {
        switch (verify ?? "").lowercased() {
        case "ok": return .ok
        case "fail": return .fail
        default: return .unchecked
        }
    }

    private static let inFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        f.timeZone = TimeZone(identifier: "Europe/Moscow")
        return f
    }()

    /// «09.12 03:01» из имени папки; для `failed-…` — тоже.
    var dateLabel: String {
        let raw = ts.replacingOccurrences(of: "failed-", with: "")
        guard let d = SafetySnapshot.inFmt.date(from: raw) else { return ts }
        let out = DateFormatter()
        out.dateFormat = "dd.MM HH:mm:ss"
        return out.string(from: d)
    }

    var sizeLabel: String {
        guard let sizeBytes, sizeBytes > 0 else { return "—" }
        return ToolFormat.bytes(sizeBytes)
    }

    var reasonLabel: String {
        let text = (reason ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "без причины" : text
    }
}

enum SafetyVerifyStatus {
    case ok
    case fail
    case unchecked

    var title: String {
        switch self {
        case .ok: return "суммы сходятся"
        case .fail: return "есть расхождения"
        case .unchecked: return "не проверялся"
        }
    }

    var color: String {
        switch self {
        case .ok: return "green"
        case .fail: return "red"
        case .unchecked: return "secondary"
        }
    }
}

struct SafetyRestoreState: Codable {
    let busy: Bool?
    let age: Int?
    let what: String?
}

struct SafetyVerifyResponse: Codable {
    let ok: Bool?
    let ts: String?
    let checked: Int?
    let failed: Int?
    let ms: Int?
    let memAvailableMb: Int?
    let verify: String?
    let at: String?
    let detail: [String]?
    let code: String?
    let error: String?
}

struct SafetyRestoreResponse: Codable {
    let ok: Bool?
    let started: Bool?
    let dry: Bool?
    let ts: String?
    let note: String?
    let memAvailableMb: Int?
    let code: String?
    let error: String?
}

import CoreLocation
import Foundation

// MARK: - v6.3: «Локатор» — данные сервера на Flint 4
//
// Сервер Локатора живёт на роутере (`/tmp/mountd/disk1_part1/Pickle/locator`,
// слушает только `127.0.0.1:8099`), а приложение ходит к нему через CGI-мост
// `/cgi-bin/locator` на `:8089` — там же, где остальные CGI v4.2.4.
//
// Всё состояние приходит одним `GET /api/state` (участники, места, подписки,
// поездки, ссылки, события и переписка), история — `/api/members/<id>/history`.
// JSON сервера в snake_case; общий декодер `ToolsClient` переводит его в
// camelCase (`status_label` → `statusLabel`), поэтому здесь только camelCase.

// MARK: - Гибкий флаг

/// Сервер отдаёт флаги по-разному: в `/api/state` это `true/false`, а в
/// ответах вида `POST /api/places` — сырые `0/1` из SQLite. Такой флаг
/// принимает всё три варианта, чтобы один такой ответ не ложил весь экран.
struct LocatorFlag: Decodable, Hashable {
    let value: Bool

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let flag = try? container.decode(Bool.self) {
            value = flag
        } else if let number = try? container.decode(Int.self) {
            value = number != 0
        } else if let text = try? container.decode(String.self) {
            value = text == "1" || text.lowercased() == "true"
        } else {
            value = false
        }
    }
}

// MARK: - Обзор

struct LocatorState: Decodable {
    var ok: Bool?
    var serverTime: Double?
    var members: [LocatorMember]?
    var places: [LocatorPlace]?
    var subscriptions: [LocatorSubscription]?
    var trips: [LocatorTrip]?
    var shareLinks: [LocatorShareLink]?
    var alerts: [LocatorAlert]?
    var messages: [LocatorMessage]?
    var stats: LocatorStats?
    /// v6.4: настройки сервера (без токенов и Bark-ключей) — экран читает из них
    /// состояние тумблера «Защита от глушилок GPS».
    var settings: LocatorSettings?
}

/// Число из `settings` сервера: приходит и как `1`, и как `1.0`, и как строка.
struct LocatorNumber: Decodable, Hashable {
    let value: Double

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let number = try? container.decode(Double.self) {
            value = number
        } else if let number = try? container.decode(Int.self) {
            value = Double(number)
        } else if let text = try? container.decode(String.self), let parsed = Double(text) {
            value = parsed
        } else {
            value = 0
        }
    }

    var intValue: Int { Int(value.rounded()) }
    var isOn: Bool { value != 0 }
}

/// Настройки «Локатора», которые видит телефон.
struct LocatorSettings: Decodable {
    var gpsFilterEnabled: LocatorNumber?
    var gpsFilterMaxAccM: LocatorNumber?
    var gpsFilterMaxKmh: LocatorNumber?
    var lowBatteryPct: LocatorNumber?
    var lowBatteryAwayPct: LocatorNumber?
    var offlineRepeatHours: LocatorNumber?
    var newPlaceMin: LocatorNumber?
    var speedRepeatMin: LocatorNumber?

    var gpsFilterOn: Bool { gpsFilterEnabled?.isOn ?? true }
    var gpsFilterAccuracy: Int { gpsFilterMaxAccM?.intValue ?? 250 }
}

struct LocatorStats: Decodable {
    var members: Int?
    var places: Int?
    var locations: Int?
    var trips: Int?
    var subscriptions: Int?
    var shareLinks: Int?
    var alerts: Int?
    var messages: Int?
    var dbSize: Int?
}

// MARK: - Участник

/// Место, в котором сейчас стоит участник (короткая ссылка внутри участника).
struct LocatorPlaceRef: Decodable, Hashable {
    var id: Int?
    var name: String?
    var icon: String?
}

/// Открытая поездка участника (сервер считает её сам).
struct LocatorOpenTrip: Decodable {
    var id: Int?
    var startedAt: Double?
    var distanceM: Double?
    var maxKmh: Double?
    var startPlace: String?
}

struct LocatorMember: Decodable, Identifiable {
    var id: Int
    var name: String?
    var avatarEmoji: String?
    var color: String?
    /// Две буквы трекера OwnTracks и признак личного Bark-ключа — для правки профиля.
    var tid: String?
    var hasBarkKey: Bool?
    /// at_place · driving · walking · stationary · offline · battery_dead · unknown
    var status: String?
    var statusLabel: String?
    var place: LocatorPlaceRef?
    var lat: Double?
    var lon: Double?
    var approximate: Bool?
    var speedKmh: Double?
    var battery: Int?
    var conn: String?
    var acc: Double?
    var tst: Double?
    var ageS: Double?
    var bearing: Double?
    var heading: String?
    var connected: Bool?
    var trip: LocatorOpenTrip?
    /// Приходит только при `?history=1` или из `/api/members/<id>/history`.
    var history: [LocatorPoint]?

    var emoji: String { (avatarEmoji?.isEmpty == false) ? avatarEmoji! : "🙂" }
    var title: String { (name?.isEmpty == false) ? name! : "Участник \(id)" }
    var statusText: String { (statusLabel?.isEmpty == false) ? statusLabel! : "нет данных" }
    var hasPoint: Bool { lat != nil && lon != nil }

    /// Цвет ободка маркера и точки статуса.
    var statusKey: String { status ?? "unknown" }

    /// «12 мин назад», «2 ч назад» — насколько свежая точка.
    var ageText: String {
        guard let ageS, ageS >= 0 else { return "—" }
        let seconds = Int(ageS)
        if seconds < 60 { return "\(seconds) с назад" }
        if seconds < 3600 { return "\(seconds / 60) мин назад" }
        if seconds < 86400 {
            let hours = seconds / 3600
            let minutes = (seconds % 3600) / 60
            return minutes > 0 ? "\(hours) ч \(minutes) мин назад" : "\(hours) ч назад"
        }
        return "\(seconds / 86400) дн назад"
    }

    /// Живой возраст: считается от `tst` текущего момента, а не от `age_s` ответа.
    /// Вызывается из `TimelineView`, поэтому «8 мин назад» само доходит до «9 мин
    /// назад», пока экран открыт и сервер не опрашивается каждую секунду.
    func liveAgeText(at date: Date = Date()) -> String {
        guard let tst, tst > 0 else { return ageText }
        let seconds = max(0, Int(date.timeIntervalSince1970 - tst))
        if seconds < 60 { return "только что" }
        if seconds < 3600 { return "\(seconds / 60) мин назад" }
        if seconds < 86400 {
            let hours = seconds / 3600
            let minutes = (seconds % 3600) / 60
            return minutes > 0 ? "\(hours) ч \(minutes) мин назад" : "\(hours) ч назад"
        }
        return "\(seconds / 86400) дн назад"
    }

    /// Как далеко этот человек от «меня»: «рядом», «в 400 м от тебя», «в 4.2 км от тебя».
    /// `nil` — у одного из двух нет координат (или это один и тот же человек).
    func distanceText(to me: LocatorMember?) -> String? {
        guard let me, me.id != id,
              let mine = coordinate, let theirs = coordinate(for: me) else { return nil }
        let meters = CLLocation(latitude: mine.latitude, longitude: mine.longitude)
            .distance(from: CLLocation(latitude: theirs.latitude, longitude: theirs.longitude))
        if meters < 300 { return "рядом" }
        if meters < 1000 {
            let rounded = max(100, Int((meters / 100).rounded()) * 100)
            return "в \(rounded) м от тебя"
        }
        return String(format: "в %.1f км от тебя", meters / 1000)
    }

    private func coordinate(for member: LocatorMember) -> CLLocationCoordinate2D? {
        guard let lat = member.lat, let lon = member.lon else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    /// «55.75580, 37.61730» — координаты для карточки и Яндекс.Карт.
    var coordsText: String {
        guard let lat, let lon else { return "координат нет" }
        return String(format: "%.5f, %.5f", lat, lon)
    }

    /// Что показать строкой адреса: место из базы, иначе координаты.
    var addressLine: String {
        if let place, let name = place.name, !name.isEmpty {
            let icon = place.icon ?? "📍"
            return "\(icon) \(name)"
        }
        return coordsText
    }

    var batteryText: String? {
        guard let battery else { return nil }
        return "\(battery)%"
    }

    var speedText: String? {
        guard let speedKmh else { return nil }
        if status == "driving" || status == "walking" {
            return String(format: "%.0f км/ч", speedKmh)
        }
        return nil
    }

    /// «едет · 🔋72%» — одна строка для списка без открытия деталей.
    var compactLine: String {
        var parts: [String] = [statusText]
        if let speedText { parts.append(speedText) }
        if let batteryText { parts.append("🔋 \(batteryText)") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Места и геозоны

struct LocatorPlace: Decodable, Identifiable {
    var id: Int
    var name: String?
    var icon: String?
    var lat: Double?
    var lon: Double?
    var radiusM: Double?
    var isPrivacyZone: LocatorFlag?
    var tid: String?
    var membersInside: [String]?

    var title: String { (name?.isEmpty == false) ? name! : "Место \(id)" }
    var emoji: String { (icon?.isEmpty == false) ? icon! : "📍" }
    var hasPoint: Bool { lat != nil && lon != nil }
    var isPrivate: Bool { isPrivacyZone?.value == true }
    var radiusText: String { "\(Int(radiusM ?? 150)) м" }
    var insideText: String? {
        guard let membersInside, !membersInside.isEmpty else { return nil }
        return membersInside.joined(separator: ", ")
    }
}

// MARK: - Поездки

struct LocatorTrip: Decodable, Identifiable {
    var id: Int
    var memberId: Int?
    var member: String?
    var startedAt: Double?
    var endedAt: Double?
    var startPlace: String?
    var endPlace: String?
    var distanceM: Double?
    var avgKmh: Double?
    var maxKmh: Double?
    var open: Bool?

    var title: String {
        let from = startPlace ?? "—"
        let to = endPlace ?? (open == true ? "в пути" : "—")
        return "\(from) → \(to)"
    }

    var distanceText: String {
        let km = (distanceM ?? 0) / 1000
        return km < 1 ? "\(Int(distanceM ?? 0)) м" : String(format: "%.1f км", km)
    }
}

// MARK: - Подписки на уведомления

struct LocatorSubscription: Decodable, Identifiable {
    var id: Int
    var watcher: String?
    var targetMemberId: Int?
    var member: String?
    var place: String?
    var placeId: Int?
    var onEnter: Bool?
    var onExit: Bool?
    var quietStartMin: Int?
    var quietEndMin: Int?
    var hasBarkKey: Bool?
    var enabled: Bool?
    // v6.4: триггеры помимо геозон
    var onMoveStart: Bool?
    var onStop: Bool?
    var onSpeedOver: Bool?
    var speedLimitKmh: Int?
    var onNewPlace: Bool?
    var onLowBatteryAway: Bool?

    /// Что подписка присылает кроме входа и выхода.
    var extraTriggers: [String] {
        var parts: [String] = []
        if onMoveStart == true { parts.append("движение") }
        if onStop == true { parts.append("остановка") }
        if onSpeedOver == true { parts.append("скорость > \(speedLimitKmh ?? 90)") }
        if onNewPlace == true { parts.append("новое место") }
        if onLowBatteryAway == true { parts.append("заряд вне дома") }
        return parts
    }

    /// «Дом · вход и выход · тихие 22:00–07:00».
    var detailText: String {
        var parts: [String] = []
        let enter = onEnter ?? true
        let exit = onExit ?? true
        if enter && exit { parts.append("вход и выход") }
        else if enter { parts.append("только вход") }
        else if exit { parts.append("только выход") }
        else { parts.append("без геозон") }
        let extra = extraTriggers
        if !extra.isEmpty { parts.append(contentsOf: extra) }
        if let quiet = quietText { parts.append(quiet) }
        return parts.joined(separator: " · ")
    }

    var quietText: String? {
        guard let start = quietStartMin, let end = quietEndMin else { return nil }
        func hhmm(_ minutes: Int) -> String {
            let m = ((minutes % 1440) + 1440) % 1440
            return String(format: "%02d:%02d", m / 60, m % 60)
        }
        return "тихие \(hhmm(start))–\(hhmm(end))"
    }
}

// MARK: - Временные ссылки

struct LocatorShareLink: Decodable, Identifiable {
    var token: String
    var member: String?
    var memberId: Int?
    var expiresAt: Double?
    var createdAt: Double?
    var note: String?
    var expired: Bool?
    var url: String?

    var id: String { token }

    var expiresText: String {
        guard let expiresAt else { return "—" }
        let left = Int(expiresAt - Date().timeIntervalSince1970)
        if left <= 0 { return "истекла" }
        if left < 3600 { return "ещё \(max(1, left / 60)) мин" }
        if left < 86400 {
            let hours = left / 3600
            return "ещё \(hours) ч"
        }
        return "ещё \(left / 86400) дн"
    }
}

// MARK: - События и сообщения

struct LocatorAlert: Decodable, Identifiable {
    var id: Int
    var memberId: Int?
    var kind: String?
    var message: String?
    var createdAt: Double?
}

struct LocatorMessage: Decodable, Identifiable {
    var id: Int
    var senderId: Int?
    var sender: String?
    var senderEmoji: String?
    var recipientId: Int?
    var recipient: String?
    var text: String?
    var kind: String?
    var createdAt: Double?
    var group: Bool?

    var isCheckin: Bool { kind == "checkin" }
    var emoji: String { (senderEmoji?.isEmpty == false) ? senderEmoji! : "💬" }
    var senderName: String { (sender?.isEmpty == false) ? sender! : "—" }
    var body: String { text ?? "" }
    var audience: String {
        if let recipient, !recipient.isEmpty { return "→ \(recipient)" }
        return "всем"
    }
}

// MARK: - Точки истории

struct LocatorPoint: Decodable, Hashable {
    var lat: Double?
    var lon: Double?
    var tst: Double?
    var approximate: Bool?

    var hasPoint: Bool { lat != nil && lon != nil }
}

struct LocatorHistoryResponse: Decodable {
    var ok: Bool?
    var memberId: Int?
    var points: [LocatorPoint]?
}

// MARK: - Ответы на действия

/// Ответ `POST /api/members` и `/api/members/<id>/rotate`: токен и `.otrc`
/// приходят один раз, вместе с готовой ссылкой `owntracks:///config?inline=…`.
struct LocatorMemberCreated: Decodable {
    var ok: Bool?
    var member: LocatorMember?
    var token: String?
    var otrcText: String?
    var configUrl: String?
    var qrHint: String?
    var warning: String?
    var error: String?
}

struct LocatorPlaceCreated: Decodable {
    var ok: Bool?
    var place: LocatorPlace?
    var error: String?
}

struct LocatorMessagesResponse: Decodable {
    var ok: Bool?
    var messages: [LocatorMessage]?
    var count: Int?
    var error: String?
}

struct LocatorShareCreated: Decodable {
    var ok: Bool?
    var share: LocatorShareLink?
    var error: String?
}

/// Ответ `/api/sos` и `/api/checkin`: сколько пушей дошло до Bark.
struct LocatorPushResult: Decodable {
    var ok: Bool?
    var delivered: Int?
    var keys: Int?
    var tst: Double?
    var warning: String?
    var throttled: Bool?
    var error: String?

    var summary: String {
        if throttled == true { return "Уже отправлено только что" }
        let sent = delivered ?? 0
        if sent > 0 {
            let word = sent == 1 ? "пуш" : "пуша"
            return "Отправлено: \(sent) \(word)"
        }
        if warning == "no_bark_key" { return "Уйдёт в приложение: Bark-ключа нет" }
        return "Пушей нет: некому отправить"
    }
}

struct LocatorMessageCreated: Decodable {
    var ok: Bool?
    var message: LocatorMessage?
    var error: String?
}

struct LocatorAck: Decodable {
    var ok: Bool?
    var deleted: Int?
    var revoked: String?
    var error: String?
}

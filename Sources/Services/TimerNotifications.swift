import Foundation
import UserNotifications

/// Все локальные уведомления приложения и четыре отдельных тумблера к ним:
///  1. таймеры (конец паузы блокировки AdGuard Home и возврат сервера OpenClash);
///  2. остаток лимита NextDNS ниже 50 000 и ниже 10 000 запросов в текущем месяце;
///  3. переход OpenClash на резервный узел;
///  4. температура ПК или роутера ≥ 80 °C.
///
/// Правила: выключенный тумблер не планирует ничего и снимает уже запланированное;
/// каждое «событийное» уведомление дедуплицируется, чтобы не спамить при каждом обновлении.
final class AppNotifications {
    static let shared = AppNotifications()

    enum Toggle {
        static let timers = "notify_timers"
        static let nextdnsLimit = "notify_nextdns_limit"
        static let vpnReserve = "notify_vpn_reserve"
        static let temperature = "notify_temperature"
    }

    enum Identifier {
        static let aghPause = "agh.pause.end"
        static let openClashTimer = "openclash.timer.end"
        static let xrayTimer = "xray.timer.end"
        static let nextdns = "nextdns.limit"
        static let reserve = "openclash.reserve"
        static let temp = "device.temperature"
        static let tempRule = "agh.temp.rule"
    }

    private enum State {
        static let nextdnsMonth = "notify_nextdns_month"
        static let nextdnsThreshold = "notify_nextdns_threshold"
        static let reserveOn = "notify_reserve_on"
        static let tempHot = "notify_temp_hot_at"
    }

    private let center = UNUserNotificationCenter.current()
    private let defaults = UserDefaults.standard

    // MARK: - Тумблеры

    private func flag(_ key: String, default fallback: Bool = true) -> Bool {
        defaults.object(forKey: key) as? Bool ?? fallback
    }

    private func setFlag(_ key: String, _ value: Bool) {
        defaults.set(value, forKey: key)
        if value {
            Task { _ = await requestAuthorizationIfNeeded() }
        } else {
            cancelForToggle(key)
        }
    }

    var timersEnabled: Bool {
        get { flag(Toggle.timers) }
        set { setFlag(Toggle.timers, newValue) }
    }

    var nextdnsLimitEnabled: Bool {
        get { flag(Toggle.nextdnsLimit) }
        set { setFlag(Toggle.nextdnsLimit, newValue) }
    }

    var reserveEnabled: Bool {
        get { flag(Toggle.vpnReserve) }
        set { setFlag(Toggle.vpnReserve, newValue) }
    }

    var temperatureEnabled: Bool {
        get { flag(Toggle.temperature) }
        set { setFlag(Toggle.temperature, newValue) }
    }

    var anyEnabled: Bool {
        timersEnabled || nextdnsLimitEnabled || reserveEnabled || temperatureEnabled
    }

    private func cancelForToggle(_ key: String) {
        switch key {
        case Toggle.timers:
            cancel(Identifier.aghPause)
            cancel(Identifier.openClashTimer)
            cancel(Identifier.xrayTimer)
        case Toggle.nextdnsLimit:
            cancel(Identifier.nextdns)
            defaults.removeObject(forKey: State.nextdnsThreshold)
            defaults.removeObject(forKey: State.nextdnsMonth)
        case Toggle.vpnReserve:
            cancel(Identifier.reserve)
            defaults.removeObject(forKey: State.reserveOn)
        case Toggle.temperature:
            cancel(Identifier.temp)
            defaults.removeObject(forKey: State.tempHot)
        default:
            break
        }
    }

    func cancelAll() {
        for id in [Identifier.aghPause, Identifier.openClashTimer, Identifier.xrayTimer,
                   Identifier.nextdns, Identifier.reserve, Identifier.temp] {
            cancel(id)
        }
    }

    // MARK: - Разрешение

    /// Спрашиваем разрешение только когда это действительно нужно.
    @discardableResult
    func requestAuthorizationIfNeeded() async -> Bool {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .denied:
            return false
        default:
            do {
                return try await center.requestAuthorization(options: [.alert, .sound, .badge])
            } catch {
                return false
            }
        }
    }

    // MARK: - 1. Таймеры

    func schedulePauseEnd(at date: Date, source: String = "Flint 4") {
        guard timersEnabled, date.timeIntervalSinceNow > 1 else {
            cancel(Identifier.aghPause)
            return
        }
        let content = UNMutableNotificationContent()
        content.title = "Пауза блокировки закончилась"
        content.body = "\(source): защита AdGuard Home снова включена."
        content.sound = .default
        deliver(Identifier.aghPause, content, in: date.timeIntervalSinceNow)
    }

    func cancelPauseEnd() {
        cancel(Identifier.aghPause)
    }

    /// Временное разрешение домена закончилось — правило снято приложением.
    func scheduleTempRuleEnd(at date: Date, domain: String) {
        guard timersEnabled, date.timeIntervalSinceNow > 1 else { return }
        let content = UNMutableNotificationContent()
        content.title = "Временное разрешение закончилось"
        content.body = "\(domain) снова блокируется AdGuard Home."
        content.sound = .default
        deliver(Identifier.tempRule + "." + domain, content, in: date.timeIntervalSinceNow)
    }

    func scheduleOpenClashTimerEnd(at date: Date, node: String, revertTo: String) {
        guard timersEnabled, date.timeIntervalSinceNow > 1 else {
            cancel(Identifier.openClashTimer)
            return
        }
        let content = UNMutableNotificationContent()
        content.title = "Сервер OpenClash возвращён"
        content.body = "\(node) закончился по таймеру — снова \(revertTo)."
        content.sound = .default
        deliver(Identifier.openClashTimer, content, in: date.timeIntervalSinceNow)
    }

    func cancelOpenClashTimerEnd() {
        cancel(Identifier.openClashTimer)
    }

    /// Конец таймера узла Xray (отдельное уведомление, чтобы не путать с OpenClash).
    func scheduleXrayTimerEnd(at date: Date, node: String, revertTo: String) {
        guard timersEnabled, date.timeIntervalSinceNow > 1 else {
            cancel(Identifier.xrayTimer)
            return
        }
        let content = UNMutableNotificationContent()
        content.title = "Сервер Xray возвращён"
        content.body = "\(node) закончился по таймеру — снова \(revertTo)."
        content.sound = .default
        deliver(Identifier.xrayTimer, content, in: date.timeIntervalSinceNow)
    }

    func cancelOpenClashTimerEndForXray() {
        cancel(Identifier.xrayTimer)
    }

    // MARK: - 2. Лимит NextDNS

    /// Остаток месячного лимита; уведомляем при переходе ниже 50 000 и 10 000 запросов,
    /// один раз на порог в календарном месяце.
    func checkNextDNSLimit(remaining: Int, limit: Int = 300_000) {
        guard nextdnsLimitEnabled else { return }
        let month = Self.monthKey()
        if defaults.string(forKey: State.nextdnsMonth) != month {
            defaults.set(month, forKey: State.nextdnsMonth)
            defaults.set(limit, forKey: State.nextdnsThreshold)   // «порог ещё не пройден»
        }
        let last = defaults.integer(forKey: State.nextdnsThreshold)
        var crossed: Int?
        for threshold in [50_000, 10_000] where remaining < threshold {
            if threshold < last {
                crossed = threshold
            }
        }
        guard let hit = crossed else { return }
        defaults.set(hit, forKey: State.nextdnsThreshold)

        let content = UNMutableNotificationContent()
        content.title = "Лимит NextDNS почти исчерпан"
        content.body = String(format: "Осталось %d запросов из %d — до конца месяца.",
                              remaining, limit)
        content.sound = .default
        center.add(UNNotificationRequest(identifier: Identifier.nextdns, content: content, trigger: nil))
    }

    // MARK: - 3. Резерв OpenClash

    func checkOpenClashReserve(onReserve: Bool, reserveNode: String, primary: String) {
        guard reserveEnabled else { return }
        let wasOn = defaults.bool(forKey: State.reserveOn)
        defaults.set(onReserve, forKey: State.reserveOn)
        guard onReserve, !wasOn else { return }

        let content = UNMutableNotificationContent()
        content.title = "OpenClash перешёл на резерв"
        content.body = "\(primary) недоступен — трафик идёт через \(reserveNode)."
        content.sound = .default
        center.add(UNNotificationRequest(identifier: Identifier.reserve,
                                         content: content, trigger: nil))
    }

    // MARK: - 4. Температура

    /// Порог 80 °C, с гистерезисом: повторно не чаще, чем раз в 30 минут.
    func checkTemperatures(router: Double?, pc: Double?, pcOnline: Bool) {
        guard temperatureEnabled else { return }
        var hot: [(String, Double)] = []
        if let router, router >= 80 { hot.append(("Роутер Flint 4", router)) }
        if pcOnline, let pc, pc >= 80 { hot.append(("ПК DESKTOP-25QDF5U", pc)) }
        guard !hot.isEmpty else {
            // ниже порога — готовы уведомить снова
            if let router, router < 75, let pc, pc < 75 || !pcOnline {
                defaults.removeObject(forKey: State.tempHot)
            } else if let router, router < 75, pc == nil {
                defaults.removeObject(forKey: State.tempHot)
            }
            return
        }
        let now = Date()
        if let last = defaults.object(forKey: State.tempHot) as? Date,
           now.timeIntervalSince(last) < 30 * 60 {
            return
        }
        defaults.set(now, forKey: State.tempHot)

        let summary = hot.map { String(format: "%@ — %.0f °C", $0.0, $0.1) }
            .joined(separator: ", ")
        let content = UNMutableNotificationContent()
        content.title = "Высокая температура"
        content.body = summary
        content.sound = .default
        center.add(UNNotificationRequest(identifier: Identifier.temp, content: content, trigger: nil))
    }

    // MARK: - Служебное

    private func deliver(_ identifier: String, _ content: UNMutableNotificationContent,
                         in seconds: TimeInterval) {
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(2, seconds), repeats: false)
        center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
    }

    func cancel(_ identifier: String) {
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
    }

    private static func monthKey(_ date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM"
        return f.string(from: date)
    }
}

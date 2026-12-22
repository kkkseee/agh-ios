import Foundation
import Network
import UIKit

// MARK: - v4.2.0: маршрут «Дом ↔ Tailscale»

/// Как выбирать адрес роутера.
enum RouteMode: String, CaseIterable, Identifiable {
    case auto
    case home
    case tailscale

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return "Авто"
        case .home: return "Дом"
        case .tailscale: return "Tailscale"
        }
    }

    var subtitle: String {
        switch self {
        case .auto: return "Домашний Wi-Fi, иначе Tailscale"
        case .home: return "Всегда 192.168.8.1"
        case .tailscale: return "Всегда 100.85.221.84"
        }
    }

    var icon: String {
        switch self {
        case .auto: return "arrow.triangle.2.circlepath"
        case .home: return "house.fill"
        case .tailscale: return "network"
        }
    }
}

/// Адреса, к которым ходит приложение. Отдельный enum, чтобы константы
/// читались и из фонового (не-MainActor) кода без гонок изоляции.
enum RouteHosts {
    static let home = "192.168.8.1"
    static let tailscale = "100.85.221.84"
    /// ПК в домашней сети (VNC/UltraVNC).
    static let pc = "192.168.8.180"
}

/// По какому адресу сейчас идут запросы.
enum ActiveRoute: String {
    case home
    case tailscale
    case unknown

    var title: String {
        switch self {
        case .home: return "Дом"
        case .tailscale: return "Tailscale"
        case .unknown: return "Нет связи"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .tailscale: return "network"
        case .unknown: return "wifi.slash"
        }
    }

    var host: String {
        switch self {
        case .home: return RouteHosts.home
        case .tailscale: return RouteHosts.tailscale
        case .unknown: return RouteHosts.home
        }
    }
}

extension Notification.Name {
    /// Маршрут сменился (Дом ↔ Tailscale) — клиентам нужно перечитать адреса.
    static let routeChanged = Notification.Name("agh.routeChanged")
}

/// v6.17: одна сессия на все пробы маршрута (keep-alive вместо нового TCP на каждую).
private let routeProbeSession: URLSession = {
    let cfg = URLSessionConfiguration.ephemeral
    cfg.timeoutIntervalForRequest = 2.5
    cfg.timeoutIntervalForResource = 3.0
    cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
    cfg.waitsForConnectivity = false
    return URLSession(configuration: cfg)
}()

/// Один источник правды об адресе Flint 4: приложение само понимает,
/// что оно дома (192.168.8.1) или на улице (Tailscale 100.85.221.84),
/// и переключает ВСЕ запросы — AdGuard Home, CGI :8089, Navidrome, qBittorrent,
/// медиа-сервер :8095 и VNC ПК — без участия человека.
///
/// Проверка короткая: домашний адрес ждём 1,2 с, Tailscale — 2,5 с
/// (через интернет рукопожатие дольше). Провайдер Wi-Fi ловит смену сети
/// через `NWPathMonitor`, плюс пересчёт идёт при старте, при выходе из фона
/// и после сетевых ошибок.
@MainActor
final class RouteManager: ObservableObject {
    static let shared = RouteManager()

    static let homeHost = RouteHosts.home
    static let tailscaleHost = RouteHosts.tailscale
    /// CGI-порт роутера: по нему проверяем, что хост вообще живой.
    static let probePort = 8089
    /// Адрес ПК в домашней сети (VNC/UltraVNC).
    static let pcLanIP = RouteHosts.pc

    private static let modeKey = "route.mode"
    private static let hostKey = "route.active_host"
    private static let pcTailscaleKey = "route.pc_tailscale_ip"

    @Published private(set) var active: ActiveRoute = .unknown
    /// Хост ответил на последнюю проверку.
    @Published private(set) var reachable = false
    @Published private(set) var isResolving = false
    @Published private(set) var lastResolved = Date.distantPast
    @Published private(set) var mode: RouteMode

    /// Последний рабочий адрес: если сейчас ничего не отвечает, запросы всё равно
    /// идут по нему, а не в пустоту.
    private var lastHost: String = RouteManager.homeHost
    private let monitor = NWPathMonitor()
    private var monitorQueue: DispatchQueue?
    private var lastForceAt = Date.distantPast
    private var monitorStarted = false
    private var pathWasSatisfied = true

    private init() {
        let raw = UserDefaults.standard.string(forKey: Self.modeKey) ?? RouteMode.auto.rawValue
        mode = RouteMode(rawValue: raw) ?? .auto
        if let saved = UserDefaults.standard.string(forKey: Self.hostKey),
           saved == Self.homeHost || saved == Self.tailscaleHost {
            lastHost = saved
            active = saved == Self.homeHost ? .home : .tailscale
        }
    }

    // MARK: - Что используют клиенты

    /// Адрес роутера без порта, например `http://100.85.221.84`.
    var base: String { "http://" + host }

    /// Базовый адрес с учётом сохранённого в конфиге (свои установки не ломаем:
    /// подмена трогает только два известных хоста).
    func base(for configured: String?) -> String {
        let raw = (configured ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return base }
        let rewritten = rewrite(raw).trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        return rewritten.isEmpty ? base : rewritten
    }

    /// Хост для URL. Даже если связи нет — последний рабочий.
    var host: String {
        switch active {
        case .home: return Self.homeHost
        case .tailscale: return Self.tailscaleHost
        case .unknown: return lastHost
        }
    }

    /// Подпись для бейджа.
    var title: String {
        switch active {
        case .home: return "Дом"
        case .tailscale: return "Tailscale"
        case .unknown: return "Нет связи"
        }
    }

    var isAuto: Bool { mode == .auto }

    /// Подменяет хост в любой ссылке (`http://192.168.8.1:4533` → активный).
    /// Порт и путь не трогаются, поэтому один вызов закрывает AGH, Navidrome,
    /// qBittorrent, медиа-сервер и VNC.
    func rewrite(_ urlString: String) -> String {
        let target = host
        var text = urlString
        for candidate in [Self.homeHost, Self.tailscaleHost] where candidate != target {
            text = text.replacingOccurrences(of: "//\(candidate)", with: "//\(target)")
        }
        return text
    }

    // MARK: - Проверка

    /// Пересчитывает маршрут. `force` — по кнопке и при возврате в приложение.
    func resolve(force: Bool = false) async {
        if isResolving { return }
        if !force, Date().timeIntervalSince(lastResolved) < 20 { return }
        if force, Date().timeIntervalSince(lastForceAt) < 1.5 { return }
        if force { lastForceAt = Date() }
        isResolving = true
        defer { isResolving = false }

        let chosen: ActiveRoute
        let ok: Bool
        switch mode {
        case .home:
            chosen = .home
            ok = await Self.probe(Self.homeHost, timeout: 1.2)
        case .tailscale:
            chosen = .tailscale
            ok = await Self.probe(Self.tailscaleHost, timeout: 2.5)
        case .auto:
            // v6.17: обе пробы идут параллельно — дома (home ответил) сразу
            // отменяем лишнюю tailscale-пробу, приоритет home сохранён,
            // а на улице маршрут определяется не за 3.7 с, а за ~2.5 с.
            let homeTask = Task { await Self.probe(Self.homeHost, timeout: 1.2) }
            let tailscaleTask = Task { await Self.probe(Self.tailscaleHost, timeout: 2.5) }
            let homeOK = await homeTask.value
            if homeOK {
                tailscaleTask.cancel()
                chosen = .home
                ok = true
            } else if await tailscaleTask.value {
                chosen = .tailscale
                ok = true
            } else {
                // Ничего не ответило — остаёмся на последнем рабочем адресе,
                // но бейдж честно показывает «нет связи».
                chosen = .unknown
                ok = false
            }
        }
        lastResolved = Date()
        apply(chosen, reachable: ok)
    }

    /// Тихий сигнал «запрос не прошёл»: если хост перестал отвечать,
    /// пересчитываем маршрут (не чаще раза в 5 секунд).
    func noteFailure() {
        guard Date().timeIntervalSince(lastResolved) > 5 else { return }
        Task { await resolve() }
    }

    private func apply(_ route: ActiveRoute, reachable ok: Bool) {
        if route != .unknown {
            lastHost = route.host
            UserDefaults.standard.set(lastHost, forKey: Self.hostKey)
        }
        let changed = route != active
        let reachChanged = ok != reachable
        active = route
        reachable = ok
        if changed || reachChanged {
            NotificationCenter.default.post(name: .routeChanged, object: nil)
        }
    }

    // MARK: - Ручной режим

    func setMode(_ newMode: RouteMode) async {
        guard newMode != mode else { return }
        mode = newMode
        UserDefaults.standard.set(newMode.rawValue, forKey: Self.modeKey)
        Haptics.select()
        lastResolved = .distantPast
        await resolve(force: true)
    }

    // MARK: - Сеть

    /// Слушает смену сети: Wi-Fi → мобильная и обратно. Вызывается один раз.
    func start() {
        guard !monitorStarted else { return }
        monitorStarted = true
        let queue = DispatchQueue(label: "agh.route.monitor", qos: .utility)
        monitorQueue = queue
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let satisfied = path.status == .satisfied
                let changed = satisfied != self.pathWasSatisfied
                self.pathWasSatisfied = satisfied
                // На смену сети даём интерфейсу полсекунды, иначе проверка
                // упадёт на ещё не поднятом соединении.
                try? await Task.sleep(nanoseconds: changed ? 800_000_000 : 400_000_000)
                self.lastResolved = .distantPast
                await self.resolve(force: true)
            }
        }
        monitor.start(queue: queue)
        Task { await resolve(force: true) }
    }

    // MARK: - VNC ПК

    /// Приводит адрес ПК к активному режиму: на улице подменяет LAN-IP на его
    /// Tailscale-адрес, если он задан. Если нет — оставляет LAN-IP: он живёт
    /// через подсеть 192.168.8.0/24, которую отдаёт роутер в Tailscale.
    func pcAddress(_ address: String) -> String {
        let clean = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard active == .tailscale, clean == Self.pcLanIP else { return clean }
        let manual = pcTailscaleAddress().trimmingCharacters(in: .whitespacesAndNewlines)
        return manual.isEmpty ? clean : manual
    }

    /// Ручной Tailscale-адрес ПК (пусто — не задан).
    func pcTailscaleAddress() -> String {
        UserDefaults.standard.string(forKey: Self.pcTailscaleKey) ?? ""
    }

    func setPCTailscaleAddress(_ value: String) {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "http://", with: "")
            .replacingOccurrences(of: "https://", with: "")
            .components(separatedBy: "/").first ?? ""
        UserDefaults.standard.set(clean, forKey: Self.pcTailscaleKey)
    }

    // MARK: - Низкий уровень

    /// Короткая проверка «хост жив»: тот же CGI-порт, что и у приложения.
    nonisolated private static func probe(_ host: String, timeout: TimeInterval) async -> Bool {
        guard let url = URL(string: "http://\(host):8089/cgi-bin/router_status") else { return false }
        var req = URLRequest(url: url)
        req.timeoutInterval = timeout
        req.httpMethod = "GET"
        do {
            let (data, response) = try await routeProbeSession.data(for: req)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return false }
            return !data.isEmpty
        } catch {
            return false
        }
    }

    /// Адрес, к которому идут запросы, из фонового (не-MainActor) кода.
    nonisolated static func resolvedHostFromDefaults() -> String {
        let saved = UserDefaults.standard.string(forKey: "route.active_host") ?? ""
        return saved.isEmpty ? RouteHosts.home : saved
    }

    /// iPhone сейчас в домашней подсети 192.168.8.x?
    nonisolated static func isOnHomeSubnet() -> Bool {
        var addrs: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addrs) == 0, let first = addrs else { return false }
        defer { freeifaddrs(addrs) }
        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let current = pointer {
            let ifa = current.pointee
            if let sa = ifa.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) {
                var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(sa, socklen_t(sa.pointee.sa_len),
                               &name, socklen_t(name.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let ip = String(cString: name)
                    if ip.hasPrefix("192.168.8.") { return true }
                }
            }
            pointer = ifa.ifa_next
        }
        return false
    }
}

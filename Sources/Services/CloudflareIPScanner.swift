import Foundation
import Combine
import Network
import Security

// MARK: - v6.21: сканер живых адресов Cloudflare (TCP → TLS + HTTP → ≥ 32 КБ)
//
// ТСПУ на московском LTE пропускает TCP-рукопожатие к Cloudflare (поэтому
// старый TCP-пинг показывал красивые 65 мс), но замораживает поток после
// ~8 пакетов / ~16 КБ — внутри TLS/HTTP. Поэтому у каждого адреса два этапа:
//   1) быстрый TCP :443 с таймаутом 2 с;
//   2) настоящий TLS с SNI нашего туннеля (host/sni приходят с роутера в
//      ответе `/cgi-bin/cf_ips`) + HTTP-запрос к этому IP, а затем передача
//      ≥ 32 КБ с того же IP (`speed.cloudflare.com`).
// Всё строго на фоне (Task group, ≤ 6 параллельных проверок) с таймаутами 3–4 с.

/// Итог проверки одного адреса.
enum CloudflareIPStatus: Equatable, Sendable {
    case idle              // ещё не проверялся
    case checking          // проверяется прямо сейчас
    case alive             // «Жив (TLS+данные)»
    case tlsOnly           // «TLS ок (мало данных)»
    case frozen            // «Заморозка ТСПУ»
    case tcpTimeout        // «Таймаут TCP»
    case tlsError          // «Ошибка TLS»

    var label: String {
        switch self {
        case .idle: return "ожидает"
        case .checking: return "проверяется…"
        case .alive: return "Жив (TLS+данные)"
        case .tlsOnly: return "TLS ок (мало данных)"
        case .frozen: return "Заморозка ТСПУ"
        case .tcpTimeout: return "Таймаут TCP"
        case .tlsError: return "Ошибка TLS"
        }
    }

    var isAlive: Bool { self == .alive }
    var passedTLS: Bool { self == .alive || self == .tlsOnly }
}

/// Строка списка адресов: адрес, его подсеть и результат проверки.
struct CloudflareScanEntry: Identifiable, Equatable {
    let ip: String
    let subnet: String        // CIDR подсети или «роутер»
    let priority: Bool        // приоритетная подсеть с форумов
    let note: String?         // подпись подсети
    let isBase: Bool          // базовый адрес с роутера (`cf_ips`)
    var status: CloudflareIPStatus = .idle
    var tcpMs: Int? = nil
    var httpCode: Int? = nil
    var bytes: Int = 0
    var errorDetail: String? = nil

    var id: String { ip }
}

/// Параметры проверки (SNI/Host/путь берутся из ответа роутера `/cgi-bin/cf_ips`).
struct CloudflareProbeConfig: Sendable {
    var sni: String = ""
    var host: String = ""
    var path: String = "/"
    /// Отдельный запрос для проверки передачи данных: тот же IP Cloudflare,
    /// но большой ответ (`/__down?bytes=32768`).
    var dataHost: String = "speed.cloudflare.com"
    var dataPath: String = "/__down?bytes=32768"
    var dataBytes: Int = 32768
    var tcpTimeout: TimeInterval = 2
    var tlsTimeout: TimeInterval = 3.5
    var dataTimeout: TimeInterval = 4.5
}

/// Результат двухэтапной проверки одного IP.
struct CloudflareProbeOutcome: Sendable {
    let status: CloudflareIPStatus
    let tcpMs: Int?
    let httpCode: Int?
    let bytes: Int
    let detail: String?
}

// MARK: - Проверка одного адреса

enum CloudflareProbe {
    /// Максимум одновременных проверок — чтобы не словить лимит и лаг на LTE.
    static let maxConcurrent = 6

    static func probe(ip: String, config: CloudflareProbeConfig) async -> CloudflareProbeOutcome {
        let cancelled = CloudflareProbeOutcome(status: .idle, tcpMs: nil, httpCode: nil, bytes: 0, detail: nil)
        if Task.isCancelled { return cancelled }
        // SNI/Host/путь приходят с роутера (`/cgi-bin/cf_ips`) — без них этап 2
        // невозможен (домен туннеля в исходниках приложения не хранится).
        guard !config.sni.isEmpty, !config.host.isEmpty else {
            return CloudflareProbeOutcome(status: .tlsError, tcpMs: nil, httpCode: nil, bytes: 0,
                                          detail: "нет SNI/Host с роутера")
        }

        // Этап 1 — быстрый TCP :443, таймаут 2 с.
        let tcpMs = await TCPPing.measure(host: ip, port: 443, timeout: config.tcpTimeout)
        guard let tcpMs else {
            return CloudflareProbeOutcome(status: .tcpTimeout, tcpMs: nil, httpCode: nil, bytes: 0, detail: nil)
        }
        if Task.isCancelled { return cancelled }

        // Этап 2А — настоящий TLS с SNI туннеля + HTTP-запрос к этому IP.
        let statusResult = await CloudflareTLSSession.httpStatus(ip: ip, sni: config.sni,
                                                                 host: config.host, path: config.path,
                                                                 timeout: config.tlsTimeout)
        if Task.isCancelled { return cancelled }

        if let code = CloudflareTLSSession.parseHTTPStatus(statusResult.head) {
            // Этап 2Б — передача ≥ 32 КБ с этого же IP (speed.cloudflare.com).
            let dataResult = await CloudflareTLSSession.download(ip: ip, sni: config.dataHost,
                                                                 host: config.dataHost, path: config.dataPath,
                                                                 expected: config.dataBytes,
                                                                 timeout: config.dataTimeout)
            if Task.isCancelled { return cancelled }
            let body = CloudflareTLSSession.bodyBytes(head: dataResult.head, total: dataResult.bytes)
            if body >= config.dataBytes {
                return CloudflareProbeOutcome(status: .alive, tcpMs: tcpMs, httpCode: code,
                                              bytes: body, detail: nil)
            }
            let detail = dataResult.error
                ?? (dataResult.timedOut ? "данные замерли на \(body) Б" : "получено \(body) Б")
            return CloudflareProbeOutcome(status: .tlsOnly, tcpMs: tcpMs, httpCode: code,
                                          bytes: body, detail: detail)
        }

        if statusResult.tlsReady {
            // TLS прошёл, а HTTP-ответа нет — типичная ТСПУ-заморозка потока.
            let detail = statusResult.error
                ?? (statusResult.timedOut ? "нет ответа после TLS" : "соединение закрыто без ответа")
            return CloudflareProbeOutcome(status: .frozen, tcpMs: tcpMs, httpCode: nil,
                                          bytes: statusResult.bytes, detail: detail)
        }
        if statusResult.timedOut {
            return CloudflareProbeOutcome(status: .frozen, tcpMs: tcpMs, httpCode: nil, bytes: 0,
                                          detail: "TLS не ответил")
        }
        return CloudflareProbeOutcome(status: .tlsError, tcpMs: tcpMs, httpCode: nil, bytes: 0,
                                      detail: statusResult.error ?? "TLS не установился")
    }
}

// MARK: - Одно TLS-соединение к IP: NWConnection + SNI + разбор HTTP

/// Итог одного соединения (TLS + запрос).
struct CloudflareWireResult: Sendable {
    let tlsReady: Bool
    let bytes: Int        // всего принято байт (заголовки + тело)
    let head: Data        // первые ~2 КБ ответа (для разбора статуса/заголовков)
    let timedOut: Bool
    let error: String?
    let reachedGoal: Bool
}

/// Разделяемое состояние одного соединения: все колбэки NWConnection и таймер
/// идут на одной последовательной очереди, поэтому гонок нет (замок — только
/// на «резюмировать continuation ровно один раз»).
private final class CloudflareWireState: @unchecked Sendable {
    private let lock = NSLock()
    private var resumed = false
    var tlsReady = false
    var bytes = 0
    var head = Data()
    var timedOut = false
    var error: String?

    func claimResume() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if resumed { return false }
        resumed = true
        return true
    }
}

enum CloudflareTLSSession {
    static let headLimit = 2048

    /// TLS-рукопожатие к `ip:443` с SNI `sni`, затем GET `path` с `Host: host`.
    /// Завершается, как только пришла строка статуса HTTP, либо по таймауту.
    static func httpStatus(ip: String, sni: String, host: String, path: String,
                           timeout: TimeInterval) async -> CloudflareWireResult {
        let safePath = path.hasPrefix("/") ? path : "/" + path
        let request = [
            "GET \(safePath) HTTP/1.1",
            "Host: \(host)",
            "User-Agent: Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
            "Accept: */*",
            "Accept-Language: ru,en;q=0.8",
            "Accept-Encoding: identity",
            "Connection: close",
            "", "",
        ].joined(separator: "\r\n")
        return await run(ip: ip, sni: sni, request: request, timeout: timeout) { head, _ in
            CloudflareTLSSession.parseHTTPStatus(head) != nil
        }
    }

    /// Скачивание `expected` байт тела с того же IP (проверка ТСПУ-заморозки).
    static func download(ip: String, sni: String, host: String, path: String,
                         expected: Int, timeout: TimeInterval) async -> CloudflareWireResult {
        let request = [
            "GET \(path) HTTP/1.1",
            "Host: \(host)",
            "User-Agent: Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
            "Accept: */*",
            "Accept-Encoding: identity",
            "Connection: close",
            "", "",
        ].joined(separator: "\r\n")
        return await run(ip: ip, sni: sni, request: request, timeout: timeout) { head, total in
            CloudflareTLSSession.bodyBytes(head: head, total: total) >= expected
        }
    }

    /// Одно соединение: TCP → TLS (SNI) → отправка запроса → приём, пока
    /// `onData(head, total)` не вернёт `true` либо не сработает таймаут/ошибка.
    private static func run(ip: String, sni: String, request: String, timeout: TimeInterval,
                            onData: @escaping @Sendable (Data, Int) -> Bool) async -> CloudflareWireResult {
        let queue = DispatchQueue(label: "agh.cfscan.\(ip)", qos: .userInitiated)
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions, sni)
        // Проверяем проходимость пути, а не цепочку сертификатов: ТСПУ рвёт
        // соединение молча, сертификат не подменяет. SNI при этом настоящий.
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, _, complete in
            complete(true)
        }, queue)
        let params = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        guard let port = NWEndpoint.Port(rawValue: 443) else {
            return CloudflareWireResult(tlsReady: false, bytes: 0, head: Data(),
                                        timedOut: false, error: "port", reachedGoal: false)
        }
        let connection = NWConnection(host: NWEndpoint.Host(ip), port: port, using: params)
        let state = CloudflareWireState()
        let maxHead = headLimit

        return await withCheckedContinuation { (continuation: CheckedContinuation<CloudflareWireResult, Never>) in
            func finish(reachedGoal: Bool) {
                guard state.claimResume() else { return }
                connection.stateUpdateHandler = nil
                connection.cancel()
                continuation.resume(returning: CloudflareWireResult(tlsReady: state.tlsReady,
                                                                     bytes: state.bytes,
                                                                     head: state.head,
                                                                     timedOut: state.timedOut,
                                                                     error: state.error,
                                                                     reachedGoal: reachedGoal))
            }

            func receiveLoop() {
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
                    if let data, !data.isEmpty {
                        state.bytes += data.count
                        if state.head.count < maxHead {
                            state.head.append(contentsOf: data.prefix(maxHead - state.head.count))
                        }
                        if onData(state.head, state.bytes) {
                            finish(reachedGoal: true)
                            return
                        }
                    }
                    if let error {
                        state.error = CloudflareTLSSession.describe(error)
                        finish(reachedGoal: false)
                        return
                    }
                    if isComplete {
                        finish(reachedGoal: false)
                        return
                    }
                    receiveLoop()
                }
            }

            connection.stateUpdateHandler = { connectionState in
                switch connectionState {
                case .ready:
                    state.tlsReady = true
                    connection.send(content: Data(request.utf8), completion: .contentProcessed { sendError in
                        if let sendError {
                            state.error = CloudflareTLSSession.describe(sendError)
                            finish(reachedGoal: false)
                        } else {
                            receiveLoop()
                        }
                    })
                case .failed(let error):
                    state.error = CloudflareTLSSession.describe(error)
                    finish(reachedGoal: false)
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) {
                state.timedOut = true
                finish(reachedGoal: false)
            }
        }
    }

    /// Первая строка ответа «HTTP/1.1 404 …» → код (100…599).
    static func parseHTTPStatus(_ data: Data) -> Int? {
        guard let newline = data.firstIndex(of: 0x0A) else { return nil }
        guard let line = String(data: data[..<newline], encoding: .isoLatin1) else { return nil }
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2, parts[0].hasPrefix("HTTP/") else { return nil }
        guard let code = Int(parts[1]), (100...599).contains(code) else { return nil }
        return code
    }

    /// Длина блока заголовков (до пустой строки) в первых байтах ответа.
    static func headerLength(in head: Data) -> Int? {
        if let range = head.range(of: Data("\r\n\r\n".utf8)) {
            return head.distance(from: head.startIndex, to: range.upperBound)
        }
        if let range = head.range(of: Data("\n\n".utf8)) {
            return head.distance(from: head.startIndex, to: range.upperBound)
        }
        return nil
    }

    /// Сколько байт тела уже пришло (всего принято минус заголовки).
    static func bodyBytes(head: Data, total: Int) -> Int {
        guard let header = headerLength(in: head) else { return 0 }
        return max(0, total - header)
    }

    private static func describe(_ error: Error) -> String {
        if let nw = error as? NWError {
            switch nw {
            case .posix(let code): return "posix \(code.rawValue)"
            case .dns(let code): return "dns \(code)"
            case .tls(let status): return "tls \(status)"
            default: return "\(nw)"
            }
        }
        return "\(error)"
    }
}

// MARK: - Модель экрана: выборка, очередь, прогресс

/// Режим сканирования: быстрый (50 случайных IP) или глубокий (до 250,
/// автостоп на 5 реально живых). Вынесен из @MainActor-модели, чтобы
/// свободно использоваться в @State экрана.
enum CloudflareScanMode: String, CaseIterable, Identifiable {
    case fast
    case deep
    var id: String { rawValue }
    var shortTitle: String { self == .fast ? "Быстрый · 50" : "Глубокий · до 250" }
    var title: String { self == .fast ? "Быстрый скан" : "Глубокий скан" }
    var subtitle: String { self == .fast ? "50 случайных IP" : "до 250 IP · автостоп на 5 живых" }
    var target: Int { self == .fast ? 50 : 250 }
    var aliveTarget: Int? { self == .deep ? 5 : nil }
}

@MainActor
final class CloudflareScanModel: ObservableObject {

    @Published private(set) var entries: [CloudflareScanEntry] = []
    @Published private(set) var isScanning = false
    @Published private(set) var stopNote: String?
    @Published var selectedIP: String?

    private var config = CloudflareProbeConfig()
    private var indexByIP: [String: Int] = [:]
    private var scanTask: Task<Void, Never>?
    private var runID = UUID()
    private var selectionLocked = false
    private var lastMode: CloudflareScanMode = .fast

    // MARK: Сводка

    var checkedCount: Int {
        entries.reduce(0) { partial, entry in
            partial + ((entry.status == .idle || entry.status == .checking) ? 0 : 1)
        }
    }
    var aliveCount: Int {
        entries.reduce(0) { $0 + ($1.status == .alive ? 1 : 0) }
    }
    var totalCount: Int { entries.count }

    /// Самый быстрый живой адрес (по TCP-задержке).
    var bestAliveIP: String? {
        let alive = entries.enumerated().filter { $0.element.status == .alive }
        let sorted = alive.sorted { a, b in
            let am = a.element.tcpMs ?? Int.max
            let bm = b.element.tcpMs ?? Int.max
            if am != bm { return am < bm }
            return a.offset < b.offset
        }
        guard let first = sorted.first else { return nil }
        return first.element.ip
    }

    /// Живые (TLS+данные) — сверху по задержке, дальше «TLS ок», проверяемые,
    /// ожидающие и отсеянные (заморозка/таймаут/ошибка TLS).
    var sortedEntries: [CloudflareScanEntry] {
        entries.enumerated()
            .sorted { a, b in
                let ra = rank(a.element.status), rb = rank(b.element.status)
                if ra != rb { return ra < rb }
                let am = a.element.tcpMs ?? Int.max
                let bm = b.element.tcpMs ?? Int.max
                if am != bm { return am < bm }
                return a.offset < b.offset
            }
            .map { $0.element }
    }

    private func rank(_ status: CloudflareIPStatus) -> Int {
        switch status {
        case .alive: return 0
        case .tlsOnly: return 1
        case .checking: return 2
        case .idle: return 3
        case .frozen: return 4
        case .tcpTimeout: return 5
        case .tlsError: return 6
        }
    }

    // MARK: Настройка с роутера

    func configure(sni: String, host: String, path: String) {
        config.sni = sni
        config.host = host.isEmpty ? sni : host
        let p = path.isEmpty ? "/" : path
        config.path = p.hasPrefix("/") ? p : "/" + p
    }

    /// Стартовый список — 4 базовых адреса с роутера (`cf_ips`); уже
    /// сгенерированные адреса сохраняются следом.
    func setBase(_ edges: [CloudflareEdge]) {
        let baseIPs = edges.map(\.ip)
        let baseSet = Set(baseIPs)
        var next: [CloudflareScanEntry] = []
        for ip in baseIPs {
            if let old = entries.first(where: { $0.ip == ip && $0.isBase }) {
                next.append(old)
            } else {
                next.append(CloudflareScanEntry(ip: ip, subnet: "роутер", priority: false,
                                                note: "базовый", isBase: true))
            }
        }
        next.append(contentsOf: entries.filter { !$0.isBase && !baseSet.contains($0.ip) })
        entries = next
        rebuildIndex()
        if let sel = selectedIP, indexByIP[sel] == nil { selectedIP = nil }
    }

    // MARK: Действия

    /// «Быстрый скан» / «Глубокий скан» / «Новая выборка»: свежая случайная
    /// выборка выбранного режима (базовые 4 адреса — первыми) и запуск.
    func start(mode: CloudflareScanMode) {
        if isScanning { stop() }
        lastMode = mode
        let baseEntries = entries.filter(\.isBase).map { entry -> CloudflareScanEntry in
            var copy = entry
            copy.status = .idle
            copy.tcpMs = nil
            copy.httpCode = nil
            copy.bytes = 0
            copy.errorDetail = nil
            return copy
        }
        var used = Set(entries.map(\.ip))
        baseEntries.forEach { _ = used.insert($0.ip) }
        let sample = CloudflareIPPool.sample(count: mode.target, excluding: used)
        var next = baseEntries
        next.append(contentsOf: sample.map {
            CloudflareScanEntry(ip: $0.ip, subnet: $0.subnet, priority: $0.priority,
                                note: $0.note, isBase: false)
        })
        entries = next
        rebuildIndex()
        selectedIP = nil
        selectionLocked = false
        stopNote = nil
        launch(ids: entries.map(\.ip), aliveTarget: mode.aliveTarget)
    }

    /// «Ещё 50»: добавить 50 новых случайных адресов и проверить их.
    func addMore(count: Int = 50) {
        guard !isScanning else { return }
        let mode = lastMode
        var used = Set(entries.map(\.ip))
        let sample = CloudflareIPPool.sample(count: count, excluding: used)
        guard !sample.isEmpty else { return }
        sample.forEach { _ = used.insert($0.ip) }
        let firstNew = entries.count
        entries.append(contentsOf: sample.map {
            CloudflareScanEntry(ip: $0.ip, subnet: $0.subnet, priority: $0.priority,
                                note: $0.note, isBase: false)
        })
        rebuildIndex()
        stopNote = nil
        let ids = entries[firstNew...].map(\.ip)
        // В глубоком режиме — автостоп после 5 новых живых сверх уже найденных.
        let target: Int? = (mode == .deep) ? (aliveCount + 5) : nil
        launch(ids: ids, aliveTarget: target)
    }

    /// «Стоп»: прервать скан (результаты в полёте игнорируются).
    func stop() {
        guard isScanning else { return }
        runID = UUID()
        scanTask?.cancel()
        scanTask = nil
        isScanning = false
        stopNote = "остановлено вручную"
        for index in entries.indices where entries[index].status == .checking {
            entries[index].status = .idle
        }
    }

    func select(_ ip: String) {
        selectedIP = ip
        selectionLocked = true
    }

    // MARK: Очередь проверок

    private func rebuildIndex() {
        var map: [String: Int] = [:]
        for (index, entry) in entries.enumerated() { map[entry.ip] = index }
        indexByIP = map
    }

    private func launch(ids: [String], aliveTarget: Int?) {
        guard !ids.isEmpty else { return }
        let myRun = UUID()
        runID = myRun
        isScanning = true
        let cfg = config
        scanTask = Task { [weak self] in
            await self?.runProbes(ids: ids, config: cfg, aliveTarget: aliveTarget, run: myRun)
        }
    }

    private func runProbes(ids: [String], config: CloudflareProbeConfig,
                           aliveTarget: Int?, run: UUID) async {
        var cursor = 0
        var active = 0
        await withTaskGroup(of: (String, CloudflareProbeOutcome).self) { group in
            // Вложенная функция по умолчанию nonisolated — помечаем @MainActor,
            // чтобы она могла трогать entries/indexByIP модели.
            @MainActor func fill() {
                while active < CloudflareProbe.maxConcurrent && cursor < ids.count {
                    let ip = ids[cursor]
                    cursor += 1
                    if let idx = indexByIP[ip] {
                        entries[idx].status = .checking
                    }
                    active += 1
                    group.addTask {
                        let outcome = await CloudflareProbe.probe(ip: ip, config: config)
                        return (ip, outcome)
                    }
                }
            }
            fill()
            while active > 0 {
                guard let pair = await group.next() else { break }
                let ip = pair.0
                let outcome = pair.1
                active -= 1
                guard runID == run else {
                    group.cancelAll()
                    return
                }
                apply(outcome, to: ip, autoSelect: !selectionLocked)
                if let target = aliveTarget, aliveCount >= target {
                    stopNote = "автостоп: найдено \(target) живых"
                    isScanning = false
                    group.cancelAll()
                    return
                }
                fill()
            }
        }
        if runID == run {
            isScanning = false
            if stopNote == nil {
                stopNote = aliveCount > 0 ? "скан завершён" : "живых не найдено"
            }
        }
    }

    private func apply(_ outcome: CloudflareProbeOutcome, to ip: String, autoSelect: Bool) {
        guard let idx = indexByIP[ip] else { return }
        if outcome.status == .idle {
            // Проверка отменена до старта — возвращаем в очередь.
            entries[idx].status = .idle
            return
        }
        entries[idx].status = outcome.status
        entries[idx].tcpMs = outcome.tcpMs
        entries[idx].httpCode = outcome.httpCode
        entries[idx].bytes = outcome.bytes
        entries[idx].errorDetail = outcome.detail
        if outcome.status == .alive, autoSelect, let best = bestAliveIP {
            selectedIP = best
        }
    }
}

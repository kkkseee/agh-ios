import Foundation

enum NextDNSError: LocalizedError {
    case noAPIKey
    case noProfile
    case invalidURL
    case http(Int, String)
    case api([String])

    var errorDescription: String? {
        switch self {
        case .noAPIKey: return "Не задан API-ключ NextDNS"
        case .noProfile: return "Не выбран профиль NextDNS"
        case .invalidURL: return "Неверный адрес API NextDNS"
        case .http(let code, let msg): return "HTTP \(code): \(msg)"
        case .api(let msgs): return msgs.isEmpty ? "Ошибка NextDNS" : msgs.joined(separator: "; ")
        }
    }
}

/// v6.17: один общий декодер JSON на файл — вместо `JSONDecoder()` в каждом запросе.
private let nextDNSDecoder = JSONDecoder()

@MainActor
final class NextDNSClient: ObservableObject {
    static let defaultAPIKey = ""

    /// v6.17: декод ответов NextDNS — вне главного актора.
    nonisolated static func decode<T: Decodable>(_ type: T.Type, from data: Data) async throws -> T {
        try nextDNSDecoder.decode(T.self, from: data)
    }

    // MARK: - Состояние подключения
    @Published var apiKey: String {
        didSet {
            KeychainStore.shared.saveNextDNSKey(apiKey)
        }
    }
    @Published var profiles: [NextDNSProfile] = []
    @Published var selectedProfileID: String? {
        didSet {
            UserDefaults.standard.set(selectedProfileID, forKey: "nextdns_profile_id")
        }
    }
    @Published var isLoading = false
    @Published var lastError: String?
    @Published var lastUpdated: Date?

    // MARK: - Аналитика
    @Published var statusRows: [NextDNSStatusRow] = []
    @Published var range: NextDNSTimeRange = .day
    /// Конкретный день из DatePicker; пока задан — перекрывает относительный период.
    @Published var customDay: Date?
    @Published var seriesLabels: [Date] = []
    @Published var blockedSeries: [Int] = []
    @Published var allowedSeries: [Int] = []
    @Published var defaultSeries: [Int] = []
    @Published var topBlocked: [NextDNSDomainRow] = []
    @Published var topQueried: [NextDNSDomainRow] = []
    @Published var reasons: [NextDNSReasonRow] = []
    @Published var devices: [NextDNSDeviceRow] = []
    @Published var protocols: [NextDNSProtocolRow] = []

    // MARK: - Журнал
    @Published var logs: [NextDNSLogItem] = []
    @Published var logCursor: String?
    @Published var isLoadingLogs = false
    @Published var logFilter: NextDNSLogFilter = .all
    @Published var logSearch: String = ""
    @Published var logDevice: String?
    @Published var logRaw = false
    @Published var logDateFilter: NextDNSLogDateFilter = .all
    /// Фильтр дня подставился из текста поиска, а не выбран чипом.
    private var logDateFilterInferred = false
    /// Когда мирно подтянулись новые записи живого режима.
    @Published var logLiveUpdated: Date?
    /// Подряд неудачных опросов живого режима: после трёх молчим до ручного обновления,
    /// чтобы не долбить API, когда ключ или сеть лежат.
    private var logLiveFailures = 0
    /// Сколько записей держим в живом журнале, чтобы память не росла бесконечно.
    private let liveLogLimit = 800
    /// Сколько записей человек догрузил сам кнопкой «Загрузить ещё».
    /// Живой опрос обрезает журнал по `logKeepLimit` = догруженное + живой запас:
    /// иначе следующая же тихая вставка новых записей отрезала бы догруженные
    /// старые страницы, и они «исчезали» бы с экрана.
    private var manualLogLimit = 0
    private var logKeepLimit: Int { manualLogLimit + liveLogLimit }

    // MARK: - Списки
    @Published var denylist: [NextDNSListEntry] = []
    @Published var allowlist: [NextDNSListEntry] = []

    @Published var selectedTab: Int = 0

    private let session: URLSession
    private let base = "https://api.nextdns.io"

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        cfg.waitsForConnectivity = false
        self.session = URLSession(configuration: cfg)

        if let saved = KeychainStore.shared.loadNextDNSKey(), !saved.isEmpty {
            self.apiKey = saved
        } else {
            self.apiKey = NextDNSClient.defaultAPIKey
            // v6.17: пустая запись в Keychain на холодном старте убрана —
            // ключ и так пустой, а запись в Keychain занимала время до первого кадра.
        }
        self.selectedProfileID = UserDefaults.standard.string(forKey: "nextdns_profile_id")
    }

    var currentProfile: NextDNSProfile? {
        guard let id = selectedProfileID else { return nil }
        return profiles.first { $0.id == id }
    }

    var totalQueries: Int { statusRows.reduce(0) { $0 + $1.queries } }
    var blockedQueries: Int { statusRows.first { $0.status == "blocked" }?.queries ?? 0 }
    var allowedQueries: Int { statusRows.first { $0.status == "allowed" }?.queries ?? 0 }
    var defaultQueries: Int { statusRows.first { $0.status == "default" }?.queries ?? 0 }

    var blockedPercent: Double {
        let total = totalQueries
        guard total > 0 else { return 0 }
        return Double(blockedQueries) / Double(total) * 100
    }

    // MARK: - Период запросов

    /// `from` для API: либо ISO-начало выбранного дня, либо относительный период.
    var periodFrom: String {
        guard let day = customDay else { return range.fromParam }
        return NextDNSDate.isoUTCString(Calendar.current.startOfDay(for: day))
    }

    /// `to` есть только у конкретного дня: конец суток выбранной даты.
    var periodTo: String? {
        guard let day = customDay else { return nil }
        let start = Calendar.current.startOfDay(for: day)
        guard let end = Calendar.current.date(byAdding: .day, value: 1, to: start) else { return nil }
        return NextDNSDate.isoUTCString(end)
    }

    var periodInterval: String {
        customDay == nil ? range.intervalParam : "1h"
    }

    /// Подпись периода для заголовков: «сутки» или «29.11».
    var periodTitle: String {
        if let day = customDay { return NextDNSDate.dayMonth(day) }
        return range.title.lowercased()
    }

    private var periodQuery: [String: String] {
        var q = ["from": periodFrom]
        if let to = periodTo { q["to"] = to }
        return q
    }

    /// Выбор дня в календаре: перекрывает чипы периода, nil возвращает их.
    func setCustomDay(_ day: Date?) async {
        customDay = day.map { Calendar.current.startOfDay(for: $0) }
        // v6.17: статус/график и разбивки — параллельно.
        async let statusTask: Void = loadStatusAndSeries()
        async let breakdownTask: Void = loadBreakdowns()
        _ = await (statusTask, breakdownTask)
        lastUpdated = Date()
    }

    func setRange(_ newRange: NextDNSTimeRange) async {
        range = newRange
        customDay = nil
        async let statusTask: Void = loadStatusAndSeries()
        async let breakdownTask: Void = loadBreakdowns()
        _ = await (statusTask, breakdownTask)
        lastUpdated = Date()
    }

    /// Живое обновление с экрана: статус и график каждые 15 секунд,
    /// разбивки (топы, устройства) — раз в минуту, чтобы не жечь квоту API.
    private var liveTick = 0

    func refreshLive() async {
        guard selectedProfileID != nil else { return }
        // v6.17: статус/график и месячный лимит — параллельно; разбивки —
        // каждый четвёртый тик и тоже в том же круге.
        liveTick += 1
        let withBreakdowns = liveTick % 4 == 0
        if withBreakdowns {
            async let statusTask: Void = loadStatusAndSeries()
            async let monthlyTask: Void = loadMonthlyUsage()
            async let breakdownTask: Void = loadBreakdowns()
            _ = await (statusTask, monthlyTask, breakdownTask)
        } else {
            async let statusTask: Void = loadStatusAndSeries()
            async let monthlyTask: Void = loadMonthlyUsage()
            _ = await (statusTask, monthlyTask)
        }
        lastUpdated = Date()
    }

    // MARK: - Месячный лимит бесплатного плана

    /// У бесплатного плана NextDNS 300 000 запросов на календарный месяц.
    static let freeMonthlyLimit = 300_000

    /// Сколько запросов ушло с 1-го числа месяца по всем профилям аккаунта.
    @Published var monthlyUsed: Int?
    /// Расход по профилям — для подробностей в алерте.
    @Published var monthlyByProfile: [NextDNSProfileUsage] = []
    @Published var monthlyUpdated: Date?
    private var monthlyFetchedAt: Date?
    private var monthlyInFlight = false
    /// Не чаще раза в минуту: живые обновления экрана не должны жечь квоту API.
    private let monthlyMinInterval: TimeInterval = 60

    var monthlyRemaining: Int {
        max(0, Self.freeMonthlyLimit - (monthlyUsed ?? 0))
    }

    /// Начало текущего месяца (UTC) — с этой метки NextDNS считает квоту.
    var monthStart: Date {
        let cal = NextDNSDate.utcCalendar
        return cal.date(from: cal.dateComponents([.year, .month], from: Date())) ?? Date()
    }

    /// Сброс квоты — 1-е число следующего месяца.
    var monthlyResetDate: Date {
        NextDNSDate.utcCalendar.date(byAdding: .month, value: 1, to: monthStart) ?? Date()
    }

    /// Расход за месяц. `/accounts` у NextDNS отдаёт 403, поэтому складываем
    /// `blocked + default + allowed` из `analytics/status` каждого профиля
    /// с начала месяца.
    func loadMonthlyUsage(force: Bool = false) async {
        guard !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if monthlyInFlight { return }
        if !force, let at = monthlyFetchedAt, Date().timeIntervalSince(at) < monthlyMinInterval {
            return
        }

        var ids = profiles.map { $0.id }
        if ids.isEmpty, let id = selectedProfileID { ids = [id] }
        guard !ids.isEmpty else { return }

        monthlyInFlight = true
        defer { monthlyInFlight = false }

        let from = NextDNSDate.isoUTCString(monthStart)
        var total = 0
        var parts: [NextDNSProfileUsage] = []
        var failed = false

        for id in ids {
            do {
                let env = try await fetch("/profiles/\(id)/analytics/status",
                                          query: ["from": from],
                                          as: [NextDNSStatusRow].self)
                let used = (env.data ?? []).reduce(0) { $0 + $1.queries }
                total += used
                parts.append(NextDNSProfileUsage(id: id, used: used))
            } catch {
                failed = true
            }
        }

        // Ответил не каждый профиль — сумма занижена, поэтому оставляем прошлую удачную.
        guard !failed else { return }

        monthlyUsed = total
        monthlyByProfile = parts.sorted { $0.used > $1.used }
        monthlyUpdated = Date()
        monthlyFetchedAt = Date()
        // уведомление при падении остатка ниже 50 000 и 10 000 (один раз на порог в месяц)
        AppNotifications.shared.checkNextDNSLimit(
            remaining: max(0, Self.freeMonthlyLimit - total),
            limit: Self.freeMonthlyLimit)
    }

    // MARK: - Сеть

    private var profilePath: String {
        guard let id = selectedProfileID else { return "" }
        return "/profiles/\(id)"
    }

    private func rawRequest(_ path: String,
                            query: [String: String] = [:],
                            method: String = "GET",
                            body: [String: Any]? = nil) async throws -> Data {
        guard !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NextDNSError.noAPIKey
        }
        guard var comps = URLComponents(string: base + path) else { throw NextDNSError.invalidURL }
        if !query.isEmpty {
            comps.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = comps.url else { throw NextDNSError.invalidURL }

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue(apiKey.trimmingCharacters(in: .whitespacesAndNewlines), forHTTPHeaderField: "X-Api-Key")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body = body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let (data, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw NextDNSError.http(http.statusCode, text)
        }
        return data
    }

    /// Запрос, ответ которого обёрнут в { data, meta, errors }.
    private func fetch<T: Decodable>(_ path: String,
                                     query: [String: String] = [:],
                                     as type: T.Type) async throws -> NextDNSEnvelope<T> {
        let data = try await rawRequest(path, query: query)
        let env = try await Self.decode(NextDNSEnvelope<T>.self, from: data)
        if let errs = env.errors, !errs.isEmpty {
            throw NextDNSError.api(errs.map { $0.detail ?? $0.code ?? "error" })
        }
        return env
    }

    /// Изменяющий запрос: NextDNS отвечает 200 даже на ошибку, поэтому проверяем errors.
    private func mutate(_ path: String, method: String, body: [String: Any]? = nil) async throws {
        let data = try await rawRequest(path, query: [:], method: method, body: body)
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let errs = obj["errors"] as? [[String: Any]], !errs.isEmpty {
            throw NextDNSError.api(errs.map { ($0["detail"] as? String) ?? ($0["code"] as? String) ?? "error" })
        }
    }

    // MARK: - Профили

    func loadProfiles() async {
        isLoading = true
        lastError = nil
        defer { isLoading = false }
        do {
            let env = try await fetch("/profiles", as: [NextDNSProfile].self)
            profiles = env.data ?? []
            if profiles.isEmpty {
                lastError = "У ключа нет ни одного профиля NextDNS"
                return
            }
            if selectedProfileID == nil || !profiles.contains(where: { $0.id == selectedProfileID }) {
                selectedProfileID = profiles.first?.id
            }
            await reloadAll()
        } catch {
            lastError = NetworkErrorFilter.message(for: error)
        }
    }

    func reloadAll() async {
        guard selectedProfileID != nil else { return }
        isLoading = true
        defer { isLoading = false }
        // v6.17: четыре независимые загрузки — параллельно.
        async let statusTask: Void = loadStatusAndSeries()
        async let breakdownTask: Void = loadBreakdowns()
        async let listsTask: Void = loadLists()
        async let monthlyTask: Void = loadMonthlyUsage()
        _ = await (statusTask, breakdownTask, listsTask, monthlyTask)
        lastUpdated = Date()
    }

    func loadStatusAndSeries() async {
        guard !profilePath.isEmpty else { return }
        let path = profilePath
        let query = periodQuery
        let seriesQuery = merge(query, ["interval": periodInterval])
        // v6.17: статус и серия — параллельно, каждое со своей обработкой ошибки.
        async let statusTask: [NextDNSStatusRow]? = loadStatusPart(path: path, query: query)
        async let seriesTask: ([NextDNSSeriesRow], [Date])? = loadSeriesPart(path: path, query: seriesQuery)
        let statusResult = await statusTask
        let seriesResult = await seriesTask
        if let rows = statusResult { statusRows = rows }
        if let (rows, labels) = seriesResult {
            blockedSeries = rows.first { $0.status == "blocked" }?.queries ?? []
            allowedSeries = rows.first { $0.status == "allowed" }?.queries ?? []
            defaultSeries = rows.first { $0.status == "default" }?.queries ?? []
            seriesLabels = labels
        }
    }

    private func loadStatusPart(path: String, query: [String: String]) async -> [NextDNSStatusRow]? {
        do {
            let env = try await fetch("\(path)/analytics/status",
                                      query: query,
                                      as: [NextDNSStatusRow].self)
            return env.data ?? []
        } catch {
            lastError = NetworkErrorFilter.message(for: error)
            return nil
        }
    }

    private func loadSeriesPart(path: String, query: [String: String]) async -> ([NextDNSSeriesRow], [Date])? {
        do {
            let env = try await fetch("\(path)/analytics/status;series",
                                      query: query,
                                      as: [NextDNSSeriesRow].self)
            return (env.data ?? [], (env.meta?.series?.times ?? []).compactMap { NextDNSDate.parse($0) })
        } catch {
            // серия не критична — оставляем прежние значения
            if let text = NetworkErrorFilter.message(for: error), lastError == nil {
                lastError = text
            }
            return nil
        }
    }

    /// Одна разбивка аналитики; ошибки не критичны — прежние значения остаются.
    private func loadPart<T: Decodable>(_ path: String, query: [String: String],
                                        as type: T.Type) async -> T? {
        if let env = try? await fetch(path, query: query, as: type) { return env.data }
        return nil
    }

    func loadBreakdowns() async {
        guard !profilePath.isEmpty else { return }
        let path = profilePath
        let from = periodQuery
        let limit = ["limit": "14"]
        let blockedQuery = merge(from, ["status": "blocked"], limit)
        let plainQuery = merge(from, limit)
        // v6.17: пять разбивок — параллельно, а не строго друг за другом.
        async let blockedTask: [NextDNSDomainRow]? = loadPart("\(path)/analytics/domains", query: blockedQuery, as: [NextDNSDomainRow].self)
        async let queriedTask: [NextDNSDomainRow]? = loadPart("\(path)/analytics/domains", query: plainQuery, as: [NextDNSDomainRow].self)
        async let reasonsTask: [NextDNSReasonRow]? = loadPart("\(path)/analytics/reasons", query: plainQuery, as: [NextDNSReasonRow].self)
        async let devicesTask: [NextDNSDeviceRow]? = loadPart("\(path)/analytics/devices", query: plainQuery, as: [NextDNSDeviceRow].self)
        async let protocolsTask: [NextDNSProtocolRow]? = loadPart("\(path)/analytics/protocols", query: plainQuery, as: [NextDNSProtocolRow].self)
        if let value = await blockedTask { topBlocked = value }
        if let value = await queriedTask { topQueried = value }
        if let value = await reasonsTask { reasons = value }
        if let value = await devicesTask { devices = value }
        if let value = await protocolsTask { protocols = value }
    }

    private func merge(_ dicts: [String: String]...) -> [String: String] {
        var out: [String: String] = [:]
        for d in dicts {
            for (k, v) in d { out[k] = v }
        }
        return out
    }

    // MARK: - Журнал запросов

    /// Поиск, разложенный на текст и даты: «28.11 google» → дата и «google».
    private var logSearchParts: (text: String, dates: [NextDNSDateToken]) {
        var words: [String] = []
        var dates: [NextDNSDateToken] = []
        for raw in logSearch.split(separator: " ", omittingEmptySubsequences: true) {
            let token = String(raw)
            if let parsed = NextDNSDateToken.parse(token) {
                dates.append(parsed)
            } else {
                words.append(token)
            }
        }
        return (words.joined(separator: " "), dates)
    }

    /// Строки для экрана: то, что пришло с сервера, плюс мгновенный отбор по дате из текста поиска.
    var displayedLogs: [NextDNSLogItem] {
        let dates = logSearchParts.dates
        guard !dates.isEmpty else { return logs }
        return logs.filter { item in dates.contains { item.matches(dayToken: $0) } }
    }

    /// Смена фильтра даты чипом — уже не подсказка из текста поиска.
    func setLogDateFilter(_ filter: NextDNSLogDateFilter) async {
        logDateFilter = filter
        logDateFilterInferred = false
        await resetAndLoadLogs()
    }

    /// Нажатие «Найти»: дата, набранная текстом, сразу становится фильтром дня
    /// (тогда from/to уходят в API и дата находится по всей истории, а не только в загруженной странице).
    func applyLogSearch() async {
        let parts = logSearchParts
        if logSearch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if logDateFilterInferred {
                logDateFilter = .all
                logDateFilterInferred = false
            }
        } else if parts.dates.count == 1, let date = parts.dates[0].date() {
            if logDateFilter != .day(date) {
                logDateFilter = .day(date)
            }
            logDateFilterInferred = true
        } else if parts.dates.count > 1 {
            logDateFilter = .all
            logDateFilterInferred = false
        }
        await resetAndLoadLogs()
    }

    func resetAndLoadLogs() async {
        logs = []
        logCursor = nil
        logLiveFailures = 0
        manualLogLimit = 0
        await loadLogs(nextPage: false)
    }

    /// Живой режим журнала: тихо подтягивает первую страницу и вставляет только новые
    /// записи, не сбрасывая список и не показывая спиннер — без мерцания и прыжка скролла.
    func refreshLogsLive() async {
        guard !profilePath.isEmpty else { return }
        if logs.isEmpty {
            // Первая загрузка или прошлый опрос не удался — молчим после трёх провалов.
            guard logLiveFailures < 3 else { return }
            await resetAndLoadLogs()
            return
        }
        guard !isLoadingLogs else { return }
        do {
            let env = try await fetch("\(profilePath)/logs",
                                      query: logQuery(limit: 50),
                                      as: [NextDNSLogItem].self)
            logLiveFailures = 0
            // v6.33: `logLiveUpdated` — только когда реально пришли новые
            // записи: раньше он переписывался каждые 2 с и любая @Published
            // мутация пересобирала `LogV5View.body` без видимых изменений.
            if mergeLiveLogs(env.data ?? []) { logLiveUpdated = Date() }
        } catch {
            if let text = NetworkErrorFilter.message(for: error) {
                logLiveFailures += 1
                lastError = text
            }
        }
    }

    /// Вставка новых записей по времени, чтобы порядок не ломался ни в начале дня,
    /// ни при выбранном прошлом дне. Старые объекты сохраняют свой `id` — строки не пересоздаются.
    /// v6.33: возвращает `true`, если журнал реально изменился.
    @discardableResult
    private func mergeLiveLogs(_ fresh: [NextDNSLogItem]) -> Bool {
        guard !fresh.isEmpty else { return false }
        var known = Set(logs.map { $0.liveKey })
        var newItems: [NextDNSLogItem] = []
        for item in fresh where !known.contains(item.liveKey) {
            known.insert(item.liveKey)
            newItems.append(item)
        }
        guard !newItems.isEmpty else { return false }

        var merged = logs
        for item in newItems.reversed() {
            let itemDate = item.date ?? .distantPast
            let idx = merged.firstIndex { ($0.date ?? .distantPast) < itemDate } ?? merged.count
            merged.insert(item, at: idx)
        }
        if merged.count > logKeepLimit {
            merged = Array(merged.prefix(logKeepLimit))
        }
        logs = merged
        return true
    }

    func loadMoreLogs() async {
        guard logCursor != nil, !isLoadingLogs else { return }
        await loadLogs(nextPage: true)
    }

    /// Параметры запроса журнала: фильтры экрана плюс limit/sort и, для следующей
    /// страницы, курсор. Живой режим берёт короткую страницу, ручной — сотню записей.
    private func logQuery(limit: Int, cursor: String? = nil) -> [String: String] {
        var q: [String: String] = ["limit": "\(limit)", "sort": "desc"]
        if let cursor = cursor {
            q["cursor"] = cursor
        }
        if let st = logFilter.apiStatus {
            q["status"] = st
        }
        if let r = logDateFilter.utcRange() {
            q["from"] = r.from
            q["to"] = r.to
        }
        let search = logSearchParts.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !search.isEmpty {
            q["search"] = search
        }
        if let d = logDevice, !d.isEmpty {
            q["device"] = d
        }
        if logRaw {
            q["raw"] = "1"
        }
        return q
    }

    func loadLogs(nextPage: Bool) async {
        guard !profilePath.isEmpty else { return }
        if isLoadingLogs { return }
        isLoadingLogs = true
        defer { isLoadingLogs = false }

        do {
            let env = try await fetch("\(profilePath)/logs",
                                      query: logQuery(limit: 100, cursor: nextPage ? logCursor : nil),
                                      as: [NextDNSLogItem].self)
            let items = env.data ?? []
            if nextPage {
                // Живой режим мог уже вставить свежие записи — не дублируем их страницей.
                let known = Set(logs.map { $0.liveKey })
                logs.append(contentsOf: items.filter { !known.contains($0.liveKey) })
                // Догруженное живёт до следующего полного сброса журнала.
                manualLogLimit = max(manualLogLimit, logs.count)
                // Конец истории: страница пустая или курсор не сдвинулся.
                // Курсор сбрасываем, иначе кнопка «Загрузить ещё» и автодогрузка
                // вечно просили бы одну и ту же последнюю страницу.
                let fresh = env.meta?.pagination?.cursor
                if items.isEmpty || fresh == nil || fresh == logCursor {
                    logCursor = nil
                } else {
                    logCursor = fresh
                }
            } else {
                logs = items
                logCursor = env.meta?.pagination?.cursor
            }
            logLiveFailures = 0
            logLiveUpdated = Date()
        } catch {
            if let text = NetworkErrorFilter.message(for: error) {
                logLiveFailures += 1
                lastError = text
            }
        }
    }

    // MARK: - Списки

    func loadLists() async {
        guard !profilePath.isEmpty else { return }
        if let env = try? await fetch("\(profilePath)/denylist", as: [NextDNSListEntry].self) {
            denylist = env.data ?? []
        }
        if let env = try? await fetch("\(profilePath)/allowlist", as: [NextDNSListEntry].self) {
            allowlist = env.data ?? []
        }
    }

    func isDenied(_ domain: String) -> Bool {
        let d = normalizeDomain(domain)
        return denylist.contains { normalizeDomain($0.id) == d }
    }

    func isAllowed(_ domain: String) -> Bool {
        let d = normalizeDomain(domain)
        return allowlist.contains { normalizeDomain($0.id) == d }
    }

    nonisolated func normalizeDomain(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while s.hasPrefix(".") { s.removeFirst() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }

    /// Возвращает человекочитаемый текст для тоста/ошибки.
    @discardableResult
    func add(_ domain: String, to kind: NextDNSListKind) async -> String? {
        guard !profilePath.isEmpty else { return NextDNSError.noProfile.localizedDescription }
        let d = normalizeDomain(domain)
        guard !d.isEmpty else { return "Пустой домен" }
        do {
            try await mutate("\(profilePath)/\(kind.rawValue)", method: "POST", body: ["id": d, "active": true])
            await loadLists()
            await resetAndLoadLogs()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    @discardableResult
    func remove(_ domain: String, from kind: NextDNSListKind) async -> String? {
        guard !profilePath.isEmpty else { return NextDNSError.noProfile.localizedDescription }
        let d = normalizeDomain(domain)
        guard let enc = d.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return "Неверный домен"
        }
        do {
            try await mutate("\(profilePath)/\(kind.rawValue)/\(enc)", method: "DELETE")
            await loadLists()
            await resetAndLoadLogs()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: - Встроенные блоклисты и Native Tracking Protection (v3.2.2)

    @Published var privacy: NextDNSPrivacy?
    /// id включённых встроенных списков.
    @Published var enabledBlocklists: Set<String> = []
    /// id включённой защиты от телеметрии устройств.
    @Published var enabledNatives: Set<String> = []
    @Published var isLoadingPrivacy = false
    /// Полный каталог встроенных блоклистов NextDNS (`/privacy/blocklists` без профиля).
    @Published var blocklistCatalog: [NextDNSBuiltin] = []

    func loadPrivacy() async {
        guard !profilePath.isEmpty else { return }
        isLoadingPrivacy = true
        defer { isLoadingPrivacy = false }
        do {
            let env = try await fetch("\(profilePath)/privacy", as: NextDNSPrivacy.self)
            let value = env.data
            privacy = value
            enabledBlocklists = Set((value?.blocklists ?? []).map { $0.id })
            enabledNatives = Set((value?.natives ?? []).map { $0.id })
            if blocklistCatalog.isEmpty,
               let data = try? await rawRequest("/privacy/blocklists"),
               let env = try? await Self.decode(NextDNSEnvelope<[NextDNSBuiltin]>.self, from: data),
               let rows = env.data, !rows.isEmpty {
                blocklistCatalog = rows
            }
        } catch {
            lastError = NetworkErrorFilter.message(for: error)
        }
    }

    @discardableResult
    func addBlocklist(_ id: String) async -> String? {
        guard !profilePath.isEmpty else { return NextDNSError.noProfile.localizedDescription }
        do {
            try await mutate("\(profilePath)/privacy/blocklists", method: "POST", body: ["id": id])
            enabledBlocklists.insert(id)
            await loadPrivacy()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    @discardableResult
    func removeBlocklist(_ id: String) async -> String? {
        guard !profilePath.isEmpty else { return NextDNSError.noProfile.localizedDescription }
        guard let enc = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return "Неверный id"
        }
        do {
            try await mutate("\(profilePath)/privacy/blocklists/\(enc)", method: "DELETE")
            enabledBlocklists.remove(id)
            await loadPrivacy()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    @discardableResult
    func addNative(_ id: String) async -> String? {
        guard !profilePath.isEmpty else { return NextDNSError.noProfile.localizedDescription }
        do {
            try await mutate("\(profilePath)/privacy/natives", method: "POST", body: ["id": id])
            enabledNatives.insert(id)
            await loadPrivacy()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    @discardableResult
    func removeNative(_ id: String) async -> String? {
        guard !profilePath.isEmpty else { return NextDNSError.noProfile.localizedDescription }
        guard let enc = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return "Неверный id"
        }
        do {
            try await mutate("\(profilePath)/privacy/natives/\(enc)", method: "DELETE")
            enabledNatives.remove(id)
            await loadPrivacy()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Импорт готового списка по URL (наш `extra_nextdns_native.txt` или любой другой).
    func importList(from urlString: String, to kind: NextDNSListKind,
                    progress: @escaping (Int, Int) -> Void) async -> String {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.scheme != nil else { return "Неверная ссылка" }
        guard let (data, _) = try? await URLSession.shared.data(from: url) else {
            return "Список не скачался"
        }
        let text = String(data: data, encoding: .utf8) ?? ""
        let domains = parseDomainList(text)
        guard !domains.isEmpty else { return "В списке нет доменов" }
        let r = await importDomains(domains, to: kind, progress: progress)
        return "Добавлено \(r.added), уже было \(r.skipped), ошибок \(r.failed)"
    }

    /// Проверка домена по профилю NextDNS: журнал (каким правилом закрыт) и свои списки.
    func checkDomain(_ rawDomain: String) async -> (blocked: Int, allowed: Int, total: Int,
                                                   reasons: [String], inDenylist: Bool, inAllowlist: Bool)? {
        let d = normalizeDomain(rawDomain)
        guard !d.isEmpty, d.contains(".") else { return nil }
        var blocked = 0, allowed = 0, total = 0
        var reasons: [String] = []
        if let env = try? await fetch("\(profilePath)/logs",
                                      query: ["limit": "100", "search": d],
                                      as: [NextDNSLogItem].self) {
            for item in env.data ?? [] {
                let name = item.domain ?? ""
                if !name.hasSuffix(d) { continue }
                total += 1
                if item.status == "blocked" {
                    blocked += 1
                    for reason in item.reasons ?? [] {
                        let text = reason.name ?? reason.id
                        if !text.isEmpty && !reasons.contains(text) { reasons.append(text) }
                    }
                } else if item.status == "allowed" {
                    allowed += 1
                }
            }
        }
        return (blocked, allowed, total, reasons, isDenied(d), isAllowed(d))
    }

    // MARK: - Массовый импорт (v3.2)

    /// Разбор текста списка: domain.com, ||domain.com^, 0.0.0.0 domain.com,
    /// 127.0.0.1 domain.com, комментарии # и !.
    nonisolated func parseDomainList(_ text: String) -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        for rawLine in text.components(separatedBy: .newlines) {
            var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            if line.hasPrefix("#") || line.hasPrefix("!") || line.hasPrefix(";") { continue }
            if line.hasPrefix("//") || line.hasPrefix("[") { continue }
            if line.contains("/") && !line.hasPrefix("||") { continue } // regex/URL
            line = line.replacingOccurrences(of: "\r", with: "")
            if line.hasPrefix("||") {
                line = String(line.dropFirst(2))
                if let caret = line.firstIndex(of: "^") { line = String(line[..<caret]) }
            } else if line.hasPrefix("0.0.0.0 ") || line.hasPrefix("127.0.0.1 ")
                        || line.hasPrefix(":: ") || line.hasPrefix("::1 ") {
                let parts = line.split(separator: " ")
                line = parts.count > 1 ? String(parts[1]) : ""
            } else if line.contains(" ") {
                line = String(line.split(separator: " ").first ?? "")
            }
            if line.hasPrefix("$") || line.hasPrefix("@@") { continue }
            if let hash = line.firstIndex(of: "#") { line = String(line[..<hash]) }
            if let star = line.firstIndex(of: "*") { line = String(line[..<star]) }
            let d = normalizeDomain(line)
            guard !d.isEmpty, d.contains("."), d.count <= 200 else { continue }
            guard d.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_" }) else { continue }
            guard d.split(separator: ".").allSatisfy({ !$0.isEmpty }) else { continue }
            if seen.insert(d).inserted { out.append(d) }
        }
        return out
    }

    /// Пачками добавляет домены в список профиля. Возвращает (добавлено, уже было, ошибок).
    func importDomains(_ domains: [String], to kind: NextDNSListKind,
                       progress: @escaping (Int, Int) -> Void) async -> (added: Int, skipped: Int, failed: Int) {
        guard !profilePath.isEmpty else { return (0, 0, domains.count) }
        let existing = Set((kind == .denylist ? denylist : allowlist).map { normalizeDomain($0.id) })
        var added = 0, skipped = 0, failed = 0
        var done = 0
        for d in domains {
            done += 1
            if existing.contains(d) {
                skipped += 1
                progress(done, domains.count)
                continue
            }
            do {
                try await mutate("\(profilePath)/\(kind.rawValue)", method: "POST",
                                 body: ["id": d, "active": true])
                added += 1
            } catch {
                failed += 1
            }
            progress(done, domains.count)
        }
        await loadLists()
        return (added, skipped, failed)
    }

    /// Быстрое действие из карточки домена в журнале.
    @discardableResult
    func blockNow(_ domain: String) async -> String? {
        let msg = await add(domain, to: .denylist)
        if msg == nil { lastError = nil }
        return msg
    }

    @discardableResult
    func allowNow(_ domain: String) async -> String? {
        let msg = await add(domain, to: .allowlist)
        if msg == nil { lastError = nil }
        return msg
    }
}

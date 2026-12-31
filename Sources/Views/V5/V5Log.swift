import SwiftUI
import Combine

// MARK: - v5.0: вкладка «Журнал»
//
// v5.2.2 (build 45): одна лента и один выбор устройства.
//
// Раньше вверху журнала была полоса чипов источников («Все · Устройства ·
// Flint 4 · NextDNS · Wi-Fi · С улицы») и отдельное окно «С улицы». Fibeo
// попросил убрать всё это: вверху остаётся одна кнопка-пикер «Все устройства»,
// а лента — общая для запросов Flint 4, журнала NextDNS и соединений клиентов
// с улицы. Пикер перечисляет абсолютно все устройства: домашние, NextDNS и
// входы с улицы; выбор фильтрует ленту по одному устройству.
//
// Запросы AdGuard Home с `127.0.0.1` — это вход с улицы (`xray_sr` спрашивает
// DNS на `127.0.0.1:3053`), поэтому они привязаны к клиенту с улицы и в ленте
// не показываются как «localhost».

/// Один ответ DNS в карточке запроса: тип, значение и TTL.
struct V5LogAnswer: Identifiable, Equatable {
    let type: String
    let value: String
    let ttl: Int?
    var id: String { "\(type)|\(value)|\(ttl ?? 0)" }
}

/// v6.27: одна исходная запись из склеенной пачки `A + HTTPS (+ AAAA)` —
/// чтобы в карточке по тапу была видна каждая запись отдельно: тип, пинг,
/// ответы, статус, правило и время.
struct V5LogMergedDnsRecord: Identifiable, Equatable {
    let id: String
    let type: String
    let elapsed: String?
    let elapsedValue: Double?
    let answers: [V5LogAnswer]
    let blocked: Bool
    let rule: String?
    let time: String
    let stamp: String

    var elapsedLabel: String? {
        if let value = elapsedValue { return V5MergedRow.formatElapsed(value) }
        guard let raw = elapsed?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else {
            return nil
        }
        return raw
    }
}

/// Одна строка единой ленты: источник, домен, устройство, время.
struct V5MergedRow: Identifiable, Equatable {
    let id: String
    let date: Date?
    let domain: String
    /// Имя устройства для показа: у запросов с localhost — клиент с улицы.
    var device: String
    var ip: String?
    let blocked: Bool
    var source: String
    let time: String
    /// Что именно заблокировало: «Список · правило» для Flint 4,
    /// имена причин для NextDNS. nil — строку ничто не блокировало.
    var rule: String? = nil
    var qtype: String? = nil
    var proto: String? = nil
    var elapsed: String? = nil
    var upstream: String? = nil
    var cached: Bool? = nil
    var answers: [V5LogAnswer] = []
    var stamp: String? = nil
    /// Ключ устройства: «home|IP», «nextdns|имя», «street|id». Строки с одним
    /// ключом — это журнал одного устройства в пикере и в карточке.
    var deviceID: String = ""
    /// Соединение клиента с улицы: «TCP :443».
    var connection: String? = nil
    /// v6.17: предвычисленные поля строки — форматирование даты, разбор
    /// задержки и ключ домена для route_map делаются один раз при сборке
    /// (строки кэшируются), а не в `V5LogRowContent.body`.
    var timeWithDate: String = ""
    var elapsedValue: Double? = nil
    /// v6.28: готовая подпись пинга («0.8 мс», «14 мс»…) — считается один раз
    /// при сборке строки, а не `String(format:)` в каждой ячейке при реюзе.
    var elapsedText: String? = nil
    var routeKey: String = ""
    /// v6.20: корень домена для иконки (eTLD+1) — считается один раз при сборке
    /// строки в фоне, чтобы UIKit-ячейка не разбирала URL на каждом показе.
    var iconRoot: String = ""
    /// v6.26: порт `:443` соединения, склеенного с этой DNS-строкой тумблером
    /// `mergeDnsAndTcp` («A · 0.8 мс · :443»), и само соединение — для
    /// карточки подробностей при тапе.
    var mergedPort: String? = nil
    var mergedConnection: String? = nil
    /// v6.27: склейка пары `A` + `HTTPS` (+ `AAAA`) — подпись типов
    /// «A · HTTPS» вместо одного типа и все исходные записи пачки
    /// для карточки подробностей.
    var mergedTypesLabel: String? = nil
    var mergedDnsDetails: [V5LogMergedDnsRecord] = []
}

extension V5MergedRow {
    /// Время отклика числом. AdGuard Home отдаёт `elapsedMs` строкой
    /// (`"0.734819"` — секунды, умноженные на 1000), а соединения xray_sr
    /// и NextDNS замера не дают вовсе.
    static func parseElapsedValue(_ raw: String?) -> Double? {
        guard let raw = raw?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else {
            return nil
        }
        return Double(raw.replacingOccurrences(of: ",", with: "."))
    }

    /// v6.17: заполняет предвычисленные поля строки (`timeWithDate`,
    /// `elapsedValue`, `routeKey`) — вызывается один раз при создании строки.
    mutating func prepareDerived() {
        timeWithDate = Self.makeTimeWithDate(date, fallback: time)
        elapsedValue = Self.parseElapsedValue(elapsed)
        elapsedText = elapsedValue.map { Self.formatElapsed($0) }
        routeKey = routeDomainKey(domain)
        iconRoot = DomainRoot.of(domain)
    }

    /// v6.17: «21.12 · 20:48:43» (с годом, если он не текущий) — считается
    /// один раз при сборке строки, а не в теле ячейки.
    static func makeTimeWithDate(_ date: Date?, fallback: String) -> String {
        guard let date else { return fallback }
        let cal = Calendar.current
        let sameYear = cal.component(.year, from: date) == cal.component(.year, from: Date())
        return sameYear ? ddmmDotTime.string(from: date) : ddmmYYDotTime.string(from: date)
    }

    /// «0.8 мс», «14 мс», «1.2 с» — коротко, без выдуманных нулей:
    /// нет замера — нет и подписи.
    var elapsedLabel: String? {
        guard let value = elapsedValue else { return nil }
        return Self.formatElapsed(value)
    }

    static func formatElapsed(_ value: Double) -> String {
        if value <= 0 { return "0 мс" }
        if value < 0.1 { return "<0.1 мс" }
        if value < 1 { return String(format: "%.1f мс", value) }
        if value < 1000 { return "\(Int(value.rounded())) мс" }
        return String(format: "%.1f с", value / 1000)
    }

    /// Цвет задержки: до миллисекунды — нейтральный, чтобы строка не пестрела;
    /// дальше зелёный → оранжевый → красный.
    var elapsedTint: Color {
        guard let value = elapsedValue else { return .secondary }
        if value < 1 { return .secondary }
        if value < 50 { return .green }
        if value < 150 { return .orange }
        return .red
    }

    /// Тип записи или соединение с улицы — правая подпись строки.
    /// v6.27: у склеенной пачки — типы всех записей («A · HTTPS»).
    var detailText: String? {
        if let mergedTypesLabel, !mergedTypesLabel.isEmpty { return mergedTypesLabel }
        if let connection, !connection.isEmpty { return connection }
        if let qtype, !qtype.isEmpty { return qtype }
        return nil
    }

    // 6.13: полная дата рядом со временем («21.12 · 20:48:43», с годом, если
    // он не текущий) — v6.17 хранится в готовом `timeWithDate` (см. выше).
    private static let ddmmDotTime: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "dd.MM · HH:mm:ss"
        return f
    }()

    private static let ddmmYYDotTime: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "dd.MM.yy · HH:mm:ss"
        return f
    }()
}

extension V5MergedRow {
    /// Строка общей ленты из запроса Flint 4. Одна на ленту, карточку запроса
    /// и личный журнал устройства — чтобы правило, протокол и «ответ за»
    /// выглядели одинаково везде.
    /// v6.20: имя устройства и правило приходят готовыми из снимка — строка
    /// собирается в фоне, без обращения к `@MainActor`-клиенту.
    static func flint(_ item: QueryLogItem, displayName: String,
                      rule: String?) -> V5MergedRow {
        // v6.14: дата разбирается один раз на строку, а не трижды
        // (сама дата, время и штамп) — на тысячах строк это главная доля
        // времени сборки ленты.
        let date = item.queryDate
        var row = V5MergedRow(id: "agh|\(item.id)",
                    date: date,
                    domain: item.question.name,
                    device: displayName,
                    ip: item.client,
                    blocked: item.isBlocked,
                    source: "Flint 4",
                    time: item.formattedTime(for: date),
                    rule: rule,
                    qtype: item.question.type,
                    proto: item.protocolLabel,
                    elapsed: item.elapsedMs,
                    upstream: item.upstream,
                    cached: item.cached,
                    answers: (item.answer ?? []).compactMap { a in
                        guard let value = a.value, !value.isEmpty else { return nil }
                        return V5LogAnswer(type: a.type ?? "A", value: value, ttl: a.ttl)
                    },
                    stamp: item.formattedStamp(for: date))
        row.prepareDerived()
        return row
    }

    /// Строка общей ленты из журнала NextDNS.
    static func nextdns(_ item: NextDNSLogItem) -> V5MergedRow {
        var rule: String? = nil
        if item.isBlocked {
            let names = item.reasonNames
            rule = names.isEmpty ? nil : names.joined(separator: " · ")
        }
        var row = V5MergedRow(id: "nd|\(item.liveKey)",
                           date: item.date,
                           domain: item.domain,
                           device: item.displayDevice ?? item.clientIp ?? "—",
                           ip: item.clientIp,
                           blocked: item.isBlocked,
                           source: "NextDNS",
                           time: item.formattedTime,
                           rule: rule,
                           proto: item.protocolName,
                           stamp: item.formattedDateTime)
        row.prepareDerived()
        return row
    }
}

extension AGHClient {
    /// «Имя списка · правило», которое закрыло домен: та же подпись, что
    /// в журнале Flint 4 и в общей ленте.
    func v5RuleLabel(for item: QueryLogItem) -> String? {
        guard item.isBlocked else { return nil }
        guard let rule = item.rules?.first else {
            return item.reason == "FilteredBlackList" ? "Чёрный список" : nil
        }
        var parts: [String] = []
        if let name = filterName(for: rule.filter_list_id) { parts.append(name) }
        if let text = rule.text, !text.isEmpty { parts.append(text) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// Один лист на весь журнал: iOS 27 путает несколько `.sheet(item:)`
/// на одном экране (это уже ловили в build 41), поэтому все шторки — через
/// одно значение.
private enum V5LogSheet: Identifiable {
    /// v6.24: редактор вида Журнала (полупрозрачный лист над лентой).
    case style
    case details(V5MergedRow)
    case why(String)
    case route(String)
    case devices
    /// Карточка устройства из строки запроса и из пикера.
    case device(V5JournalDevice)

    var id: String {
        switch self {
        case .style: return "style"
        case .details(let row): return "details|\(row.id)"
        case .why(let domain): return "why|\(domain)"
        case .route(let domain): return "route|\(domain)"
        case .devices: return "devices"
        case .device(let device): return "device|\(device.id)"
        }
    }
}

/// v5.2.3: фильтр даты в «Журнале» — «Все / Сегодня / Вчера» и любая дата
/// из календаря. Для прошлых дней журнал догружается из AdGuard Home.
enum V5LogDayFilter: Equatable, Hashable, Sendable {
    case all
    case today
    case yesterday
    case day(Date)

    var title: String {
        switch self {
        case .all: return "Все"
        case .today: return "Сегодня"
        case .yesterday: return "Вчера"
        case .day(let date): return V5LogDayFilter.shortTitle(date)
        }
    }

    static func shortTitle(_ date: Date) -> String {
        shortFormatter.string(from: date)
    }

    static func longTitle(_ date: Date) -> String {
        longFormatter.string(from: date)
    }

    /// v6.14: форматтеры создаются один раз, а не на каждый вызов
    /// (DateFormatter() на каждую строку/тик — дорого).
    private static let shortFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "dd.MM"
        return formatter
    }()

    private static let longFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "d MMMM"
        return formatter
    }()

    /// Ключ фильтра даты для кэша производных данных Журнала.
    var cacheKey: String {
        switch self {
        case .all: return "all"
        case .today: return "today"
        case .yesterday: return "yesterday"
        case .day(let date): return "day\(Int(date.timeIntervalSince1970))"
        }
    }

    /// Какой день нужно взять из догруженного журнала AdGuard Home.
    /// У «Все» — живая лента (прошлое листается кнопкой), у «Сегодня», «Вчера»
    /// и выбранной даты — журнал за этот день, иначе AdGuard Home отдаёт только
    /// последние 500 записей (около часа).
    var historyDay: Date? {
        let cal = Calendar.current
        switch self {
        case .all:
            return nil
        case .today:
            return cal.startOfDay(for: Date())
        case .yesterday:
            return cal.date(byAdding: .day, value: -1, to: Date()).map { cal.startOfDay(for: $0) }
        case .day(let date):
            return cal.startOfDay(for: date)
        }
    }

    func matches(_ date: Date?) -> Bool {
        let cal = Calendar.current
        switch self {
        case .all:
            return true
        case .today:
            return date.map { cal.isDateInToday($0) } ?? false
        case .yesterday:
            return date.map { cal.isDateInYesterday($0) } ?? false
        case .day(let day):
            return date.map { cal.isDate($0, inSameDayAs: day) } ?? false
        }
    }
}

/// 6.13: заголовок разделителя дней в ленте Журнала.
/// «Сегодня · 22 декабря 2026», «Вчера · 21 декабря 2026»,
/// для остальных дней — «20 декабря 2026».
enum V5LogDayTitle {
    private static let fullFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "d MMMM yyyy"
        return f
    }()

    static func title(for date: Date) -> String {
        let full = fullFormatter.string(from: date)
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "Сегодня · \(full)" }
        if cal.isDateInYesterday(date) { return "Вчера · \(full)" }
        return full
    }
}

/// v6.16: один день ленты Журнала — дата и её строки. В `List` это
/// `Section { ForEach(section.rows) } header: { daySeparator(day) }`:
/// в `ForEach` один тип строки (без `switch` по `.day`/`.row`), как советует
/// WWDC25/26 по `List` — SwiftUI не пересобирает дни и держит prefetch строк.
struct V5LogDaySection: Identifiable, Equatable {
    let id: String
    let day: Date?
    let rows: [V5MergedRow]
}

/// v6.16: что показать внизу ленты (кнопка/маячок/подпись «Вся история
/// загружена») — готовые строки, собранные в LogV5View. Отдельный `Equatable`-
/// снимок, чтобы отделить перерисовку `V5LogFeedList` от тика модели.
struct V5LogLoadMoreModel: Equatable {
    var isEmpty = true
    var deviceDone = false
    var title = ""
    var icon = "arrow.down.circle"
    var caption: String?
    var disabled = true
    var pageTick = 0
    /// v6.17: страница в работе — внизу компактный индикатор «Подгружаю историю…».
    var isLoading = false
    /// v6.17: страница не пришла/ничего не добавила — кнопка «Повторить».
    var failed = false
    /// v6.26: страница пришла (`ok: true`, `done: false`), но в ней не было
    /// новых строк устройства — честная кнопка «Загрузить ещё» вместо
    /// ложного «Повторить».
    var manual = false
}

/// v6.16: время последнего опроса «Журнала» вынесено в маленькую модель —
/// её читает только строка счётчика, и живой тик 2 с не пересобирает весь
/// `V5LogFeedList` (раньше `lastTick` был `@State` в `LogV5View` и менял
/// сигнатуру всего списка каждые 2 секунды).
@MainActor
final class V5LogTickModel: ObservableObject {
    @Published var at: Date?
}

/// v6.29: «ворота» Live-цикла Журнала. Пока лента в прокрутке (палец или
/// инерция), цикл опроса 2 с полностью спит: ничего не запрашивает и не
/// публикует (`client.queryLog`, `nextdns.logs` и др.), поэтому тело экрана и
/// лента не пересобираются под пальцем. После остановки — один тихий опрос.
@MainActor
final class V5LogLiveGate {
    static let shared = V5LogLiveGate()
    /// Идёт прокрутка ленты (палец или инерция).
    var isScrolling = false
    /// За время прокрутки был пропущен живой тик — после остановки нужен
    /// один тихий опрос (и разовое обновление 10-секундных данных).
    var tickPending = false

    private init() {}
}

/// v6.33: состояние прокрутки Журнала одним `@State`: идёт ли прокрутка,
/// пользователь наверху и снимки Live-заморозки. Раньше это были пять
/// отдельных `@State` — старт свайпа и тап «↑ N новых» давали 2–4
/// пересборки `LogV5View.body` подряд вместо одной.
private struct V5LogScrollState {
    var scrolling = false
    var atTop = true
    var frozenFlint: [QueryLogItem]?
    var frozenNextDNS: [NextDNSLogItem]?
    var frozenDayLog: [QueryLogItem]?
}

/// v6.33: «насос» перерисовок Журнала.
///
/// `LogV5View` больше НЕ `@EnvironmentObject` для `client`/`nextdns`/`tools`:
/// любая фоновая `@Published`-мутация пересобирала его 3 775-строчный `body`
/// (~3 раза в секунду, 167 раз за минуту в отчёте 6.32). Теперь пульсы
/// `objectWillChange` приходят в `pump`, копятся ~80 мс (одна пересборка
/// на серию) и во время прокрутки вообще не пересобирают экран — одна
/// отложенная пересборка выполняется после остановки.
///
/// Здесь же живёт состояние дебаунса `requestDerived` — раньше это были
/// `@State` (`derivedPending`/`derivedDebounce`), и сам факт взведения
/// дебаунса пересобирал `body` лишний раз.
@MainActor
final class V5LogRenderPump: ObservableObject {
    /// Единственный `@Published`: любое изменение — сигнал пересобрать `body`.
    @Published private(set) var epoch = 0
    /// v6.33: отложенный фоновый пересчёт ленты (`derivedPending`/дебаунс).
    var derivedPending = false
    var derivedDebounce: Task<Void, Never>?
    private var pending = false
    private var scheduled = false
    /// v6.35: метка последнего внешнего пульса — если накопленные метки уже
    /// съел промежуточный `body`, отложенная пересборка всё равно подписана.
    private var lastTag = ""

    /// Окно склейки пульсов: Live-тик делает 2–3 присваивания подряд
    /// (queryLog, logs, снимок derived) — получаем одну пересборку.
    private let coalesceNs: UInt64 = 80_000_000

    /// Внешний пульс (`@Published` в client/nextdns/tools/theme).
    func pulse(_ tag: String = "pulse") {
        if !tag.isEmpty { lastTag = tag }
        pending = true
        if V5LogLiveGate.shared.isScrolling { return }
        scheduleCoalesced()
    }

    private func scheduleCoalesced() {
        guard !scheduled else { return }
        scheduled = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: self?.coalesceNs ?? 80_000_000)
            guard let self else { return }
            self.scheduled = false
            self.flushIfNeeded()
        }
    }

    /// Пересобрать `body` один раз, если накопился пульс и идёт не прокрутка.
    func flushIfNeeded() {
        guard pending, !V5LogLiveGate.shared.isScrolling else { return }
        pending = false
        if !lastTag.isEmpty { V5LogHitchMonitor.noteBodyReason(lastTag) }
        lastTag = ""
        epoch &+= 1
    }

    /// Прокрутка остановилась — сразу выдать отложенную пересборку.
    func scrollingEnded() {
        guard pending, !V5LogLiveGate.shared.isScrolling else { return }
        pending = false
        if !lastTag.isEmpty { V5LogHitchMonitor.noteBodyReason(lastTag) }
        lastTag = ""
        epoch &+= 1
    }

    func cancelDerivedDebounce() {
        derivedDebounce?.cancel()
        derivedDebounce = nil
    }
}

/// v6.35: состояние подгрузки ленты (`loadMore`) вынесено из `@State` в
/// обычный контроллер: раньше каждое изменение `isLoadingPage`/`pageTick`/
/// `visibleLimit`/счётчиков автодогрузки пересобирало весь 4-тысячный
/// `LogV5View.body` — в отчёте 6.34 это давало пики `body+1(local)` 102–124 мс
/// на `idle`. Теперь изменения идут прямо в координатор UIKit-ленты
/// (`onStateChange`) без участия SwiftUI; запасной SwiftUI-List получает
/// одну помеченную `loadMore` пересборку.
@MainActor
final class V5LogLoadMoreController {
    /// Сколько строк показывать (лимит показа; раньше `@State visibleLimit`).
    var visibleLimit = 400
    /// Автодогрузка: сколько страниц подряд пришло без единой новой строки
    /// для текущего вида. Три такие страницы — пауза до ручного тапа.
    var emptyAutoPages = 0
    /// Сколько страниц автодогрузка сделала подряд в этом заходе.
    var autoPagesRun = 0
    /// Страница истории в работе — ручная или автоматическая.
    var isLoadingPage = false
    /// Меняется после каждой страницы и при сбросе автодогрузки.
    var pageTick = 0
    /// v6.17: последняя попытка догрузки ничего не дала — покажем «Повторить».
    var loadMoreFailed = false
    /// v6.26: автодогрузка встала после 3 пустых страниц, источник не исчерпан.
    var loadMorePaused = false
    /// Готовая модель низа ленты (её отдаёт `LogV5View.feedLoadMore`).
    var model = V5LogLoadMoreModel()
    /// v6.35: «низ ленты изменился» — координатор UIKit-ленты сам обновляет
    /// футер и запускает следующую автодогрузку, без пересборки `body`.
    var onStateChange: (@MainActor () -> Void)?
}

/// v5.2.8: что показывать в ленте — всё, только блокировки или только разрешённые.
/// Один выбор вместо двух флагов: одновременно «блокировки» и «разрешённые»
/// не имеют смысла, а третий чип в ряду быстрых фильтров должен быть
/// взаимоисключающим с «Только блокировки».
/// v6.37: `String`-rawValue — выбранный фильтр Журнала сохраняется в
/// `@AppStorage` и восстанавливается при каждом запуске приложения.
enum V5LogTrafficFilter: String, Hashable, Sendable {
    case all
    case blocked
    case allowed

    /// Подходит ли строка под фильтр. `V5MergedRow.blocked` — уже готовый
    /// признак блокировки от источника (Flint 4, NextDNS или правило AGH).
    func matches(_ row: V5MergedRow) -> Bool {
        matches(blocked: row.blocked)
    }

    /// v6.19: та же проверка по голому признаку блокировки — для новых
    /// записей в счётчике «↑ N новых», ещё не собранных в строку.
    func matches(blocked: Bool) -> Bool {
        switch self {
        case .all: return true
        case .blocked: return blocked
        case .allowed: return !blocked
        }
    }
}

/// v6.33: тонкая обёртка — единственное место, которое подписано на
/// `@EnvironmentObject` и пересобирается на каждый их `objectWillChange`.
/// Сама `LogV5View` получает ссылки обычными `let` и `.equatable()`:
/// обёртка сравнивает четыре ссылки и НЕ пересобирает её тяжёлый `body`.
/// Перерисовку заказывает только `V5LogRenderPump` (одна на ~80 мс,
/// ноль во время прокрутки).
struct LogV5HostView: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var nextdns: NextDNSClient
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    // v6.33: окружение читает обёртка и передаёт обычными значениями —
    // так смена темы iPhone / уход в фон точно попадают в `==`.
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        LogV5View(client: client, nextdns: nextdns, tools: tools, theme: theme,
                  colorScheme: colorScheme, scenePhase: scenePhase)
            .equatable()
    }
}

/// Единый журнал: шапка с кнопкой-пикером «Все устройства» и одна лента.
struct LogV5View: View, Equatable {
    /// 6.1: якорь первой строки ленты для прокрутки наверх повторным тапом по вкладке.
    static let topAnchorID = "v5-log-top"

    /// v6.33: НЕ `@EnvironmentObject` — прямые ссылки без подписки на
    /// `objectWillChange` (иначе любая фоновая @Published-мутация
    /// пересобирала весь `body`). Пульсы приходят в `pump` через `.onReceive`.
    let client: AGHClient
    let nextdns: NextDNSClient
    let tools: ToolsClient
    let theme: ThemeSettings
    /// v6.33: окружение (читает `LogV5HostView`) — обычные значения, не
    /// `@Environment`, чтобы `==` их сравнивал и EquatableView не глотал
    /// смену темы iPhone и уход приложения в фон.
    let colorScheme: ColorScheme
    let scenePhase: ScenePhase

    /// v6.33: явный init — у структуры есть `private` @State-свойства, и
    /// недоступный memberwise-init не смог бы вызвать `LogV5HostView`.
    init(client: AGHClient, nextdns: NextDNSClient, tools: ToolsClient,
         theme: ThemeSettings, colorScheme: ColorScheme, scenePhase: ScenePhase) {
        self.client = client
        self.nextdns = nextdns
        self.tools = tools
        self.theme = theme
        self.colorScheme = colorScheme
        self.scenePhase = scenePhase
    }

    /// v6.33: `EquatableView` пропускает пересборку от обёртки `LogV5HostView`.
    /// Свои `@State`/`@StateObject`/`@ObservedObject`/`@AppStorage` по-прежнему
    /// обновляют экран напрямую.
    static func == (lhs: LogV5View, rhs: LogV5View) -> Bool {
        let sameRefs = lhs.client === rhs.client && lhs.nextdns === rhs.nextdns
            && lhs.tools === rhs.tools && lhs.theme === rhs.theme
        if sameRefs && (lhs.colorScheme != rhs.colorScheme || lhs.scenePhase != rhs.scenePhase) {
            // v6.35: пересборка только из-за окружения (тема iPhone / уход в фон) —
            // монитор фризов подписывает её `env`, а не `local`.
            V5LogHitchMonitor.noteBodyReason("env")
        }
        return sameRefs
            && lhs.colorScheme == rhs.colorScheme && lhs.scenePhase == rhs.scenePhase
    }

    /// v6.24: настройки вида Журнала (светлая / тёмная тема отдельно).
    @ObservedObject private var styleStore = V5LogAppearanceStore.shared

    /// Ключ выбранного устройства (`home|IP`, `nextdns|имя`, `street|id`).
    @AppStorage("v5_log_device_id") private var deviceRaw = ""
    @AppStorage("v5_log_live") private var isLive = true
    @AppStorage("v5_log_query") private var search = ""
    /// v6.20: лента Журнала на UIKit `UICollectionView` (NetNewsWire-подход).
    /// `false` — мгновенный откат на прежний SwiftUI `List` (`V5LogFeedList`).
    @AppStorage("v5_log_uikit_feed") private var uikitFeed = true

    /// v6.24: защита «Пауза интернета», сворачивание шапки.
    @State private var pendingPauseDevice: V5JournalDevice?
    /// v6.37: состояние верхней шапки («Свернуть» / зелёная стрелка) и
    /// плавающего меню «•••» помнятся между запусками приложения.
    @AppStorage("v5_log_header_collapsed") private var headerCollapsed = false
    @State private var highlightToken = 0
    /// v6.25: правый плавающий стек (`↑ N новых`, «Свернуть/Показать», «Дата»)
    /// свёрнут в маленький кружок «•••» с бейджем новых запросов (идея 7.1).
    @AppStorage("v5_log_floating_collapsed") private var floatingStackCollapsed = false

    /// v6.37: выбранный фильтр событий («Все события» / «Только блокировки» /
    /// «Только разрешённые») тоже переживает закрытие приложения.
    @AppStorage("v5_log_traffic_filter") private var logFilter: V5LogTrafficFilter = .all
    @State private var dateFilter: V5LogDayFilter = .all
    /// Календарь: выбранная в шторке дата (до нажатия «Показать»).
    @State private var showDayPicker = false
    @State private var pickedDay = Date()
    @State private var activeSheet: V5LogSheet?
    /// v6.28: `@State`, а не `@StateObject`: живые 2 с тикают только в Combine
    /// (UIKit-лента `observeTick` и счётчик fallback-ленты `V5LogCounterRow`),
    /// а `LogV5View.body` больше НЕ подписан на `objectWillChange` каждые 2 с.
    @State private var tickModel = V5LogTickModel()
    /// v6.20: производные данные собираются в фоне (`Task.detached`) — в `body`
    /// больше нет синхронного `rebuildDerived` на 16 000+ записей.
    @StateObject private var feedStore = V5LogDerivedStore()
    /// v6.33: «насос» перерисовок и дебаунс фонового пересчёта (раньше это
    /// были `@State derivedPending`/`derivedDebounce` — и сам дебаунс
    /// пересобирал `body` лишний раз).
    @StateObject private var pump = V5LogRenderPump()
    /// v6.33: прокрутка/верх/заморозка одним `@State`.
    @State private var scrollState = V5LogScrollState()
    /// v6.30: номер явного действия пользователя (фильтр/устройство/поиск/
    /// «Повторить»/pull-to-refresh) — координатор применяет его мгновенно,
    /// без паузы оседания после прокрутки (v6.32: 500 мс).
    @State private var actionToken = 0
    /// v6.28: монитор фризов — лист с последними фризами.
    @State private var showHitchSheet = false
    /// v6.8: устройство, для которого сейчас переключается «Пауза / Включить».
    @State private var pausingDeviceID: String?
    /// v6.35: состояние подгрузки ленты (`loadMore`: лимит показа, флаги
    /// страницы, счётчики автодогрузки) — в обычном контроллере, НЕ в
    /// `@State`: его изменения не пересобирают `LogV5View.body` (в 6.34 это
    /// были пики `body+1(local)` 102–124 мс на `idle`).
    @State private var pager = V5LogLoadMoreController()
    // v6.35: поля контроллера доступны по старым именам, но живут в `pager`.
    private var visibleLimit: Int {
        get { pager.visibleLimit }
        nonmutating set { pager.visibleLimit = newValue }
    }
    private var emptyAutoPages: Int {
        get { pager.emptyAutoPages }
        nonmutating set { pager.emptyAutoPages = newValue }
    }
    private var autoPagesRun: Int {
        get { pager.autoPagesRun }
        nonmutating set { pager.autoPagesRun = newValue }
    }
    private var isLoadingPage: Bool {
        get { pager.isLoadingPage }
        nonmutating set { pager.isLoadingPage = newValue }
    }
    private var pageTick: Int {
        get { pager.pageTick }
        nonmutating set { pager.pageTick = newValue }
    }
    private var loadMoreFailed: Bool {
        get { pager.loadMoreFailed }
        nonmutating set { pager.loadMoreFailed = newValue }
    }
    private var loadMorePaused: Bool {
        get { pager.loadMorePaused }
        nonmutating set { pager.loadMorePaused = newValue }
    }
    // v6.33: поля `scrollState` доступны как раньше, но живут в одном @State
    // (одна пересборка `body` на старт свайпа / тап по пилюле).
    /// v6.17: пользователь у самого верха ленты (виден верхний якорь).
    private var isAtTop: Bool {
        get { scrollState.atTop }
        nonmutating set { scrollState.atTop = newValue }
    }
    /// v6.19: идёт ли сейчас прокрутка ленты (`.onScrollPhaseChange`, iOS 18+):
    /// палец на списке или инерция. Пока true — не размораживаем Live и не
    /// вставляем новые строки: всё откладывается до `.idle`.
    private var isScrollingActive: Bool {
        get { scrollState.scrolling }
        nonmutating set { scrollState.scrolling = newValue }
    }
    /// v6.17: «заморозка» Live-вставки: пока пользователь пролистан вниз,
    /// новые события копятся в счётчике «↑ N новых» и не дёргают список.
    private var frozenFlint: [QueryLogItem]? {
        get { scrollState.frozenFlint }
        nonmutating set { scrollState.frozenFlint = newValue }
    }
    private var frozenNextDNS: [NextDNSLogItem]? {
        get { scrollState.frozenNextDNS }
        nonmutating set { scrollState.frozenNextDNS = newValue }
    }
    private var frozenDayLog: [QueryLogItem]? {
        get { scrollState.frozenDayLog }
        nonmutating set { scrollState.frozenDayLog = newValue }
    }
    /// Толчок прокрутки к верху после разморозки по тапу на пилюлю.
    @State private var scrollToTopToken = 0
    /// v6.20: прокрутка к верху с анимацией (повторный тап по вкладке) или
    /// мгновенная (разморозка по пилюле).
    @State private var scrollToTopAnimated = false

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    /// v6.26: тёмная ли тема Журнала СЕЙЧАС.
    ///  * открыт лист «Вид Журнала» → показываем ровно ту тему, что выбрана в
    ///    пикере `editDark` (живой предпросмотр «Светлая / Тёмная»);
    ///  * иначе — режим темы Журнала из настроек: «Как в iPhone» / всегда
    ///    светлая / всегда тёмная (можно включить тёмный Журнал при светлой
    ///    системе).
    private var effectiveIsDark: Bool {
        if case .style? = activeSheet { return styleStore.editDark }
        return styleStore.resolvedIsDark(systemIsDark: colorScheme == .dark)
    }

    /// v6.24: вид Журнала для текущей темы (светлая/тёмная настраиваются отдельно).
    private var appearance: V5LogAppearance {
        styleStore.appearance(forDark: effectiveIsDark)
    }

    /// v6.26: схема оформления окна для `.preferredColorScheme`: `nil` —
    /// следовать iPhone («Как в iPhone» и лист закрыт), иначе выбранная тема
    /// Журнала (или живой предпросмотр темы в открытом листе «Вид Журнала»),
    /// чтобы вместе с Журналом переключались строка состояния и таббар.
    private var journalPreferredScheme: ColorScheme? {
        if case .style? = activeSheet { return styleStore.editDark ? .dark : .light }
        return styleStore.themeMode.preferredColorScheme
    }

    /// Лёгкий токен смены вида для UIKit-ленты.
    private var appearanceToken: String {
        "\(styleStore.revision)|\(effectiveIsDark ? "d" : "l")|\(styleStore.themeMode.rawValue)"
    }

    private var journalIsDark: Bool { effectiveIsDark }

    /// v6.20: непрозрачная подложка ряда фильтров в тоне Aurora — вместо
    /// живого `.ultraThinMaterial` (блюр прокручиваемого контента на каждом кадре).
    private static func filtersBarFill(accent: Color) -> Color {
        let top = UIColor(accent)
        return Color(uiColor: UIColor { traits in
            let base = UIColor.secondarySystemGroupedBackground.resolvedColor(with: traits)
            let tint = top.resolvedColor(with: traits)
            var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
            var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
            guard tint.getRed(&r1, green: &g1, blue: &b1, alpha: &a1),
                  base.getRed(&r2, green: &g2, blue: &b2, alpha: &a2) else { return base }
            let f: CGFloat = 0.06
            return UIColor(red: r1 * f + r2 * (1 - f),
                           green: g1 * f + g2 * (1 - f),
                           blue: b1 * f + b2 * (1 - f),
                           alpha: 1)
        })
    }

    // MARK: - Данные

    /// v6.14: производные данные Журнала живут в кэше и пересчитываются только
    /// при смене данных или фильтров (сигнатура `derivedKey`).
    /// v6.20: сам пересчёт — в фоне (`V5LogDerivedStore`): в `body` нет
    /// синхронной сборки 16 000+ строк, экран читает готовый снимок.
    private var derived: V5LogDerivedSnapshot { feedStore.snapshot }

    private var derivedKey: String {
        // v6.19: без суффикса frozen/live — содержимое ленты уже описано
        // `cacheKey` (замороженная подпись совпадает с живой, пока видимый
        // набор тот же). Иначе заморозка на старте свайпа меняла ключ и
        // пересобирала `List` прямо под пальцем.
        "\(cacheKey)|\(deviceRaw)|\(logFilterKey)|\(search)|\(visibleLimit)|\(dateFilter.cacheKey)|\(appearance.mergeDnsAndTcp ? 1 : 0)|\(appearance.mergeDnsTypes ? 1 : 0)"
    }

    private var logFilterKey: String {
        switch logFilter {
        case .all: return "all"
        case .blocked: return "blocked"
        case .allowed: return "allowed"
        }
    }

    /// Вся лента и все устройства.
    private var feed: V5JournalFeed.Result { derived.feed }

    /// День, который надо взять из догруженного журнала AdGuard Home.
    private var historyDay: Date? { dateFilter.historyDay }

    /// Записи Flint 4 для ленты: для выбранного прошлого дня — журнал этого дня,
    /// иначе живая лента с роутера.
    private var flintItems: [QueryLogItem] {
        guard let day = historyDay,
              let loaded = client.dayLogDay,
              Calendar.current.isDate(loaded, inSameDayAs: day) else {
            // v6.17: при «заморозке» Live-вставки живая лента берётся из
            // снимка на момент прокрутки вниз — новые события не встают в
            // начало списка, пока пользователь не вернётся наверх.
            // v6.18: снимок + догруженный НИЖЕ него хвост — старые страницы
            // истории (`loadMoreQueryLog`) видны сразу, без разморозки.
            let live = frozenFlintWithTail
            // v6.15: для выбранного домашнего устройства к живой ленте
            // добавляется его история, загруженная серверным фильтром
            // `client=<ip>` (вплоть до 11 декабря). Храним её отдельно
            // от `client.queryLog`, чтобы не трогать ленту «Все устройства».
            if let ip = deviceHistoryClient, client.deviceHistoryClient == ip,
               !client.deviceHistory.isEmpty {
                let liveIDs = Set(live.map { $0.id })
                var merged = live
                merged.append(contentsOf: client.deviceHistory.filter { !liveIDs.contains($0.id) })
                return merged
            }
            return live
        }
        // v6.18: журнал дня тоже «снимок + догруженный хвост»: следующая
        // страница `loadQueryLogDay` сразу видна, даже пока лента заморожена.
        return frozenDayLogWithTail
    }

    /// v6.15: ключ серверного фильтра `client=` выбранного устройства для
    /// истории с роутера (`/cgi-bin/qlog?action=older&client=…`).
    /// Считаем из `deviceRaw`, а не из `selectedDevice`: `selectedDevice`
    /// зависит от `feed`, а лента (`flintItems`) — от этого ключа; так нет цикла.
    ///
    /// v6.26: для устройств «С улицы» (`street|<id клиента>`)
    /// возвращаем `127.0.0.1`: `xray_sr` спрашивает DNS на loopback, поэтому в
    /// журнале AGH все их запросы лежат под `127.0.0.1` (по `CID`-профилю CGI
    /// отдаёт 0). Дальше лента сама раздаёт эти записи клиентам по сокету
    /// (`V5JournalFeed.build`), а маппинг на профиль остаётся в `deviceRaw`.
    private var deviceHistoryClient: String? {
        let raw = deviceRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.hasPrefix("home|") {
            let ip = String(raw.dropFirst("home|".count)).trimmingCharacters(in: .whitespaces)
            let parts = ip.split(separator: ".")
            guard parts.count == 4,
                  parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isNumber } }),
                  !V5JournalFeed.isLoopback(ip) else { return nil }
            return ip
        }
        if raw.hasPrefix("street|") { return "127.0.0.1" }
        return nil
    }

    /// v6.19: подпись источника для `cacheKey` — живая или замороженная.
    ///
    /// Живая: число записей и первая запись массива.
    /// Замороженная: снимок + хвост старых страниц, догруженных НИЖЕ снимка
    /// (ровно то, что собирает `frozenWithTail`). Пока снимок равен живому
    /// массиву (момент заморозки) или живые записи просто добавляются сверху,
    /// подпись совпадает с живой — `rebuildDerived` не запускается ни на
    /// старте свайпа, ни на каждом тике, и `List` не пересобирается.
    /// Сигнатура меняется только когда реально появился видимый хвост
    /// (догруженная старая страница).
    private static func sourceSignature<T>(_ frozen: [T]?, live: [T],
                                           key: (T) -> String) -> String {
        guard let frozen else {
            return "\(live.count)|\(live.first.map(key) ?? "")"
        }
        let head = "\(frozen.count)|\(frozen.first.map(key) ?? "")"
        guard let lastKey = frozen.last.map(key),
              let anchor = live.lastIndex(where: { key($0) == lastKey }),
              live.index(after: anchor) < live.endIndex,
              let tail = live.last.map(key) else { return head }
        return "\(head)|t\(tail)"
    }

    private var cacheKey: String {
        // v6.17: при «заморозке» ключ считается по снимку — новые Live-события
        // не пересобирают ленту (только копятся в счётчике «↑ N новых»).
        // v6.18: в замороженный ключ входит маркер хвоста — догруженные снизу
        // старые страницы (`loadMoreQueryLog` / `loadMoreLogs` /
        // `loadQueryLogDay`) сразу перестраивают ленту.
        // v6.19: подпись замороженного источника совпадает с живой, пока
        // видимый набор не изменился (см. `sourceSignature`) — заморозка на
        // старте свайпа больше не пересобирает `List`.
        let flintSig = Self.sourceSignature(frozenFlint, live: client.queryLog,
                                            key: { $0.id })
        let ndSig = Self.sourceSignature(frozenNextDNS, live: nextdns.logs,
                                         key: { $0.liveKey })
        let street = client.streetDomains.first.map { "\($0.ts ?? 0)|\($0.domain)" } ?? ""
        // v6.30: стабильная подпись «улицы» без `last_seen_ts` — он меняется
        // на каждом фоновом обновлении и гнал лишние derive. Для состава и
        // порядка строк важны: владелец loopback-записей (id/имя/IP), порядок
        // онлайн-клиентов и пауза.
        let streetOwner = V5JournalFeed.activeStreetClient(client.streetClients)
        let ownerSig = streetOwner.map { "\($0.id):\($0.name):\($0.source_ip ?? "")" } ?? "-"
        let clients = client.streetClients
            .map { "\($0.id):\($0.isOnline ? 1 : 0):\($0.paused == true || client.streetPausedIDs.contains($0.id) ? 1 : 0)" }
            .joined(separator: ",")
        // v6.30: пауза только выбранного устройства (кнопка «Пауза интернета»
        // в шапке) — вместо карты всех устройств, которая меняется от фоновых
        // обновлений и не влияет на строки ленты.
        let selectedPause: String = {
            let raw = deviceRaw.trimmingCharacters(in: .whitespacesAndNewlines)
            if raw.hasPrefix("home|") {
                let ip = String(raw.dropFirst("home|".count))
                let paused = tools.devices.first { $0.ip == ip }?.paused ?? false
                return paused ? "1" : "0"
            }
            if raw.hasPrefix("street|") {
                let id = String(raw.dropFirst("street|".count))
                let paused = client.streetPausedIDs.contains(id)
                    || client.streetClients.first { $0.id == id }?.paused == true
                return paused ? "1" : "0"
            }
            return "-"
        }()
        let filters = client.filtering?.filters?.count ?? 0
        let day = historyDay.map { "d\(Int($0.timeIntervalSince1970))" } ?? "live"
        let dayLog = Self.sourceSignature(frozenDayLog, live: client.dayLogItems,
                                          key: { $0.id })
        // v6.15: история выбранного устройства (серверный фильтр client=<ip>)
        let devHist = client.deviceHistoryClient.isEmpty ? ""
            : "\(client.deviceHistoryClient)|\(client.deviceHistory.count)|\(client.deviceHistory.first?.id ?? "")|\(client.deviceHistoryDone ? 1 : 0)"
        // v5.3.1: имена с роутера. Без них ждали новой записи в `queryLog`,
        // чтобы лента и пикер перестали показывать IP вместо имён.
        // v5.3.4: отпечаток — по всем именам (роутер + сохранённые клиенты AGH),
        // иначе имена с диска не перестраивали уже собранную ленту.
        // v6.30: убраны `onlineDevices.count`, `tools.devices.count` и общая
        // карта пауз — фоновые обновления метаданных не меняют состав/порядок
        // видимых строк; стабильный отпечаток имён оставлен.
        let namesPrint = client.deviceNamesFingerprint
        return "\(flintSig)|\(ndSig)|\(client.streetDomains.count)|\(street)|\(ownerSig)|\(clients)|\(filters)|\(day)|\(dayLog)|h\(devHist)|n\(namesPrint)|s\(selectedPause)"
    }

    /// v6.20: запустить фоновый пересчёт производных данных — только при смене
    /// ключа (данные, фильтры, устройство, поиск, день, лимит). Сборка ленты
    /// идёт в `Task.detached` (`V5LogDerivedStore`), поэтому `body` больше не
    /// блокируется на 16 000+ записях; экран читает готовый снимок.
    /// v6.34: `bypassScrollGate` — для явной подгрузки ленты (`loadMore`):
    /// не откладываем пересчёт на остановку прокрутки и не ждём 220 мс
    /// дебаунса — снимок применяется сразу.
    private func requestDerived(immediate: Bool = false, bypassScrollGate: Bool = false) {
        // v6.30: запоминаем ключ, который запрошен (даже до дебаунса) —
        // `performLoadMore` по нему понимает, ждать ли снимок дальше.
        feedStore.pendingKeyHint = derivedKey
        // v6.30: пока лента в прокрутке (палец/инерция) — пересчёт не
        // запускаем: копим один запрос и выполним его после остановки.
        // v6.33: флаги живут в `pump` (не @State), чтобы сам перенос
        // запроса не пересобирал `body`.
        if !bypassScrollGate && (isScrollingActive || V5LogLiveGate.shared.isScrolling) {
            pump.derivedPending = true
            pump.cancelDerivedDebounce()
            return
        }
        pump.cancelDerivedDebounce()
        if immediate {
            // Первичная сборка при открытии Журнала и подгрузка
            // страницы — без ожидания дебаунса.
            performDerived(bypassScrollGate: bypassScrollGate)
            return
        }
        // v6.30: лёгкий коалессирующий дебаунс ~220 мс — серия событий
        // (фильтр/страница/тик/маршруты) даёт один пересчёт, а не 21 подряд.
        pump.derivedDebounce = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 220_000_000)
            guard !Task.isCancelled else { return }
            performDerived()
        }
    }

    /// v6.30: сам фоновый пересчёт (после дебаунса/остановки прокрутки).
    private func performDerived(bypassScrollGate: Bool = false) {
        let key = derivedKey
        feedStore.pendingKeyHint = key
        guard feedStore.requestedKey != key else {
            // v6.33: снимок для этого ключа мог быть отложен на время
            // прокрутки — применяем, как только она закончилась.
            feedStore.applyDeferredIfNeeded()
            return
        }
        // Строки AGH пересобираются только если сменились имена устройств
        // или фильтры, а не на каждом живом тике.
        let filtersCtx = (client.filtering?.filters ?? [])
            .map { "\($0.id):\($0.name)" }
            .joined(separator: ",")
        let flintCtx = "\(client.deviceNamesFingerprint)|\(filtersCtx)|\(client.clients?.clients?.count ?? 0)|\(client.clients?.auto_clients?.count ?? 0)"
        if feedStore.flintContext != flintCtx {
            feedStore.resetFlintRowCache(context: flintCtx)
        }
        let input = V5LogDerivedInput(
            key: key,
            snapshot: V5JournalFeed.makeSnapshot(client: client, tools: tools, nextdns: nextdns,
                                                 flint: flintItems, nextdnsLogs: frozenNextDNSWithTail),
            deviceID: deviceRaw.trimmingCharacters(in: .whitespacesAndNewlines),
            logFilter: logFilter,
            search: search,
            visibleLimit: visibleLimit,
            dateFilter: dateFilter,
            mergeDnsAndTcp: appearance.mergeDnsAndTcp,
            mergeDnsTypes: appearance.mergeDnsTypes,
            bypassScrollGate: bypassScrollGate)
        feedStore.reload(input: input)
    }

    // MARK: - v6.17: «заморозка» Live-вставки при прокрутке вниз

    /// Идёт ли сейчас «заморозка»: новые Live-события не вставляются в ленту.
    private var isFrozen: Bool {
        frozenFlint != nil || frozenNextDNS != nil || frozenDayLog != nil
    }

    // MARK: - v6.18: «снимок + догруженный хвост»

    /// Замороженная лента Flint 4: снимок на момент ухода с верха + всё, что
    /// догружено в `client.queryLog` НИЖЕ снимка (старые страницы истории).
    /// Новые Live-события сверху (выше первой записи снимка) не видны, пока
    /// пользователь не вернётся наверх.
    private var frozenFlintWithTail: [QueryLogItem] {
        guard let frozen = frozenFlint else { return client.queryLog }
        return Self.frozenWithTail(frozen, live: client.queryLog, key: { $0.id })
    }

    private var frozenNextDNSWithTail: [NextDNSLogItem] {
        guard let frozen = frozenNextDNS else { return nextdns.logs }
        return Self.frozenWithTail(frozen, live: nextdns.logs, key: { $0.liveKey })
    }

    private var frozenDayLogWithTail: [QueryLogItem] {
        guard let frozen = frozenDayLog else { return client.dayLogItems }
        return Self.frozenWithTail(frozen, live: client.dayLogItems, key: { $0.id })
    }

    /// v6.18: снимок + записи живого массива, лежащие НИЖЕ последней записи
    /// снимка (догруженные старые страницы). Живые записи выше первой записи
    /// снимка (новые Live-события) остаются скрытыми до разморозки.
    /// Если снимок пуст или его последняя запись уже выпала из живого массива
    /// (журнал перезаписан) — показываем только снимок, как в 6.17.
    private static func frozenWithTail<T>(_ frozen: [T], live: [T],
                                          key: (T) -> String) -> [T] {
        guard let lastKey = frozen.last.map(key),
              let anchor = live.lastIndex(where: { key($0) == lastKey }) else {
            return frozen
        }
        let start = live.index(after: anchor)
        guard start < live.endIndex else { return frozen }
        var known = Set(frozen.map(key))
        var result = frozen
        for item in live[start...] where known.insert(key(item)).inserted {
            result.append(item)
        }
        return result
    }

    /// Сколько новых Live-событий накопилось за время «заморозки» — для
    /// пилюли «↑ N новых» над списком.
    ///
    /// v6.19: считаем только те новые записи, которые реально встали бы в
    /// ленту по ТЕКУЩЕМУ виду — выбранное устройство, фильтр трафика
    /// («Все / Только блокировки / Только разрешённые»), поиск и выбранный
    /// день. Раньше счётчик суммировал весь срез живого массива до снимка
    /// (все устройства и оба фильтра разом) и при «iPhone Ler» + «Только
    /// разрешённые» показывал 6 чужих/заблокированных записей (IMG_1695).
    /// NextDNS учитывается только для «Все устройства» и выбранного профиля
    /// NextDNS; Flint 4 — только если не выбран профиль NextDNS.
    ///
    /// v6.20: результат кэшируется по дешёвому ключу состояния (`pendingNewKey`):
    /// без новых данных и смены фильтров счётчик не пересчитывается на каждом
    /// обновлении тела экрана (16 000+ записей больше не трогаем).
    private var pendingNewCount: Int {
        let key = pendingNewKey
        if feedStore.pendingKey == key { return feedStore.pendingValue }
        let value = computePendingNewCount()
        feedStore.pendingKey = key
        feedStore.pendingValue = value
        return value
    }

    /// v6.20: ключ кэша счётчика «↑ N новых»: опорные записи снимков, живые
    /// массивы, устройство, фильтр, поиск и день.
    private var pendingNewKey: String {
        let flintFrozen = frozenFlint.map { "\($0.count):\($0.first?.id ?? "")" } ?? "-"
        let ndFrozen = frozenNextDNS.map { "\($0.count):\($0.first?.liveKey ?? "")" } ?? "-"
        let dayFrozen = frozenDayLog.map { "\($0.count):\($0.first?.id ?? "")" } ?? "-"
        let day = historyDay.map { "\(Int($0.timeIntervalSince1970))" } ?? "-"
        let loadedDay = client.dayLogDay.map { "\(Int($0.timeIntervalSince1970))" } ?? "-"
        return "\(flintFrozen)|\(client.queryLog.count):\(client.queryLog.first?.id ?? "")"
            + "|\(ndFrozen)|\(nextdns.logs.count):\(nextdns.logs.first?.liveKey ?? "")"
            + "|\(dayFrozen)|\(client.dayLogItems.count):\(client.dayLogItems.first?.id ?? "")"
            + "|\(day):\(loadedDay)|\(deviceRaw)|\(feed.devices.count)|\(selectedDevice?.id ?? "-")"
            + "|\(logFilterKey)|\(dateFilter.cacheKey)|\(search)"
    }

    private func computePendingNewCount() -> Int {
        let picked = selectedDevice
        // Профиль NextDNS: строки Flint 4 и «С улицы» в ленту не попадают.
        let hidesFlint = picked?.kind == .nextdns
        // Домашнее или уличное устройство: строки NextDNS в ленту не попадают.
        let hidesNextDNS = picked != nil && picked?.kind != .nextdns

        var count = 0

        // --- Flint 4: живая лента или журнал выбранного дня ---
        // Как и `flintItems`: журнал дня — только когда он уже загружен
        // именно за выбранный день, иначе лента живая (снимок).
        if !hidesFlint {
            let dayLoaded: Bool = {
                guard let day = historyDay, let loaded = client.dayLogDay else { return false }
                return Calendar.current.isDate(loaded, inSameDayAs: day)
            }()
            // v6.25: единый путь с надёжным fallback для обоих журналов Flint 4.
            if dayLoaded {
                if let frozen = frozenDayLog {
                    count += pendingFlintCount(from: frozen, live: client.dayLogItems)
                }
            } else if let frozen = frozenFlint {
                count += pendingFlintCount(from: frozen, live: client.queryLog)
            }
        }

        // --- NextDNS: только для «Все устройства» и выбранного профиля ---
        if !hidesNextDNS, let frozen = frozenNextDNS {
            if frozen.isEmpty {
                count += pendingNextDNSCount(in: nextdns.logs)
            } else if let first = frozen.first,
                      let idx = nextdns.logs.firstIndex(where: { $0.liveKey == first.liveKey }) {
                count += pendingNextDNSCount(in: nextdns.logs[..<idx])
            } else if let anchor = frozen.first, let anchorDate = anchor.date {
                // Опора выпала из окна NextDNS — считаем всё, что новее её времени.
                count += pendingNextDNSCount(in: nextdns.logs.lazy.filter { item in
                    guard let d = item.date else { return false }
                    return d > anchorDate
                })
            } else {
                let known = Set(frozen.map(\.liveKey))
                count += pendingNextDNSCount(in: nextdns.logs.lazy.filter { !known.contains($0.liveKey) })
            }
        }

        return count
    }

    /// v6.25: новые записи Flint 4 относительно снимка. Раньше опора искалась
    /// только по `id` первой записи снимка: когда окно опроса роутера (последние
    /// записи журнала) её вытесняло, `firstIndex` возвращал `nil`, счётчик
    /// навсегда падал в 0 и пилюля «↑ N новых» пропадала до ручного возврата.
    /// Теперь, если опора уже выпала из живого массива, считаем всё, что новее
    /// её времени; если время не разобралось — всё, чего не было в снимке.
    private func pendingFlintCount(from frozen: [QueryLogItem], live: [QueryLogItem]) -> Int {
        if frozen.isEmpty {
            return pendingFlintCount(in: live)
        }
        if let first = frozen.first {
            if let idx = live.firstIndex(where: { $0.id == first.id }) {
                return pendingFlintCount(in: live[..<idx])
            }
            if let anchorDate = first.queryDate {
                return pendingFlintCount(in: live.lazy.filter { item in
                    guard let d = item.queryDate else { return false }
                    return d > anchorDate
                })
            }
        }
        let known = Set(frozen.map(\.id))
        return pendingFlintCount(in: live.lazy.filter { !known.contains($0.id) })
    }

    /// v6.25: новые записи NextDNS из среза — только подходящие под текущий вид.
    private func pendingNextDNSCount<S: Sequence>(in items: S) -> Int where S.Element == NextDNSLogItem {
        var count = 0
        for item in items {
            let name = V5JournalFeed.nextdnsDeviceName(item)
            if pendingMatches(deviceID: "nextdns|\(name)",
                              device: item.displayDevice ?? item.clientIp ?? "—",
                              ip: item.clientIp,
                              domain: item.domain,
                              blocked: item.isBlocked,
                              date: item.date) {
                count += 1
            }
        }
        return count
    }

    /// v6.19: подходит ли новая запись под текущий вид Журнала — те же
    /// условия, что в `rebuildDerived` (устройство, фильтр трафика, поиск,
    /// выбранный день), но по полям сырой записи, ещё не собранной в строку.
    private func pendingMatches(deviceID: String, device: String, ip: String?,
                                domain: String, blocked: Bool, date: Date?) -> Bool {
        // Устройство — как `picked` в `rebuildDerived`: из ленты (`feed.devices`),
        // а не из сырого deviceRaw, чтобы «пропавшее» устройство вело себя так же.
        if let picked = selectedDevice, deviceID != picked.id { return false }
        if !logFilter.matches(blocked: blocked) { return false }
        if dateFilter != .all, !dateFilter.matches(date) { return false }
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !q.isEmpty {
            guard domain.lowercased().contains(q)
                || device.lowercased().contains(q)
                || (ip ?? "").contains(q) else { return false }
        }
        return true
    }

    /// v6.19: новые записи Flint 4 из среза живого массива — привязка
    /// устройства та же, что в `V5JournalFeed.build` (обычный клиент →
    /// `home|<ip>`, localhost → клиент с улицы или «локальные»), и проверка
    /// текущим видом.
    private func pendingFlintCount<S: Sequence>(in items: S) -> Int where S.Element == QueryLogItem {
        // Карта соединений с улицы нужна только для записей localhost —
        // обычно их в новом срезе нет, и тогда она не строится.
        var conns: [String: [(ts: Double, id: String)]]? = nil
        var count = 0
        for item in items {
            let deviceID: String
            let device: String
            let ip: String?
            if V5JournalFeed.isLoopback(item.client) {
                if conns == nil {
                    conns = V5JournalFeed.streetConnsByDomain(client.streetDomains)
                }
                let resolved = V5JournalFeed.streetDevice(for: item, client: client,
                                                         connsByDomain: conns ?? [:])
                deviceID = resolved.id
                device = resolved.name
                ip = resolved.ip
            } else {
                deviceID = "home|\(item.client)"
                device = client.displayName(for: item)
                ip = item.client
            }
            if pendingMatches(deviceID: deviceID, device: device, ip: ip,
                              domain: item.question.name, blocked: item.isBlocked,
                              date: item.queryDate) {
                count += 1
            }
        }
        return count
    }

    /// Пользователь ушёл с верха списка (верхний якорь скрылся) — снимаем
    /// снимок живых данных. Дальше `derived` строится по снимку, поэтому
    /// приход новых строк сверху не дёргает список во время прокрутки.
    private func freezeLiveIfNeeded() {
        guard !isFrozen else { return }
        V5LogHitchMonitor.noteBodyReason("scroll")
        frozenFlint = client.queryLog
        frozenNextDNS = nextdns.logs
        // v6.18: журнал дня замораживаем только когда он реально на экране —
        // иначе оставшийся с прошлой даты `dayLogItems` перебивал бы счётчик
        // «↑ N новых» и лишний раз считался «замороженным».
        if historyDay != nil, !client.dayLogItems.isEmpty { frozenDayLog = client.dayLogItems }
    }

    /// Разморозка: накопленные строки встают в начало ленты разом, без
    /// анимации сдвига; по тапу на пилюлю — ещё и прокрутка к верху.
    private func unfreezeLive(scrollToTop: Bool) {
        guard isFrozen else { return }
        V5LogHitchMonitor.noteBodyReason("scroll")
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            frozenFlint = nil
            frozenNextDNS = nil
            frozenDayLog = nil
        }
        if scrollToTop {
            // Разморозка по пилюле — сразу к верху без анимации.
            scrollToTopAnimated = false
            scrollToTopToken += 1
        }
    }

    /// v6.19: фаза прокрутки ленты (`.onScrollPhaseChange`, iOS 18+).
    /// Пока пользователь листает (палец/инерция) — не размораживаем Live и
    /// не вставляем новые строки: если он вернулся наверх, пока летел по
    /// инерции, разморозка случится при переходе в `.idle`. Тап по пилюле
    /// работает сразу — он размораживает и уводит к верху.
    private func handleScrollPhase(_ active: Bool) {
        // v6.29: Live-цикл (`.task(id: liveKey)`) читает эти ворота — пока
        // идёт прокрутка, он не опрашивает и не публикует.
        V5LogLiveGate.shared.isScrolling = active
        // v6.31: прокрутка остановилась — одна публикация накопленных меток
        // маршрута в `@Published routeMatches` (во время свайпа они копились
        // в `AGHClient.deferredRouteUpdates`).
        if !active {
            client.flushDeferredRouteMatches()
            // v6.33: снимок derived, готовый во время прокрутки, — на экран,
            // и одна отложенная внешняя пересборка `body`.
            feedStore.applyDeferredIfNeeded()
            pump.scrollingEnded()
        }
        if isScrollingActive == active { return }
        V5LogHitchMonitor.noteBodyReason("scroll")
        isScrollingActive = active
        guard !active else {
            // v6.30: старт прокрутки — отменяем ещё не сработавший дебаунс,
            // пересчёт выполнится один раз после остановки.
            if pump.derivedDebounce != nil { pump.derivedPending = true }
            pump.cancelDerivedDebounce()
            return
        }
        // v6.31: `flushDeferredRouteMatches()` уже вызван выше до guard.
        // v6.30: пока листали, пересчёт откладывался — запускаем один раз.
        if pump.derivedPending {
            pump.derivedPending = false
            requestDerived()
        }
        if isAtTop && isFrozen {
            unfreezeLive(scrollToTop: false)
        }
    }

    /// v6.33: пульс `objectWillChange` от объекта-данных — помечаем причину
    /// для монитора фризов и просим `pump` одну склейку пересборок.
    private func externalPulse(_ tag: String) {
        V5LogHitchMonitor.noteBodyReason(tag)
        pump.pulse(tag)
    }

    /// v6.35: явная метка причины следующей пересборки `LogV5View.body`
    /// (в отчёте монитора — `ui` / `scroll` / `loadMore` / `style` / `env`
    /// вместо слепого `local`). Ставить ДО изменения `@State`.
    @inline(__always)
    private func tagBody(_ reason: String) {
        V5LogHitchMonitor.noteBodyReason(reason)
    }

    /// v6.35: состояние `loadMore` в `pager` изменилось — отдать свежую
    /// модель низа ленты прямо в UIKit-координатор (без пересборки `body`);
    /// запасному SwiftUI-List — одна помеченная `loadMore` пересборка.
    private func loadMoreStateChanged() {
        let model = feedLoadMore
        pager.model = model
        if uikitFeed {
            pager.onStateChange?()
        } else {
            tagBody("loadMore")
            pump.pulse("loadMore")
        }
    }

    /// Компактная пилюля «↑ N новых» над лентой — только пока пользователь
    /// не наверху и в снимке накопились новые события.
    /// v6.25: общий стиль плавающих пилюль (`floatingPill`) — 32 pt, 13 pt
    /// semibold, одна форма/отступы/тень у всех трёх кнопок (IMG_1720).
    private var newItemsPill: some View {
        floatingPill(icon: "arrow.up",
                     title: "\(pendingNewCount) новых",
                     destructive: true,
                     accessibility: "Показать новые события: \(pendingNewCount)") {
            if appearance.hapticsEnabled { Haptics.tap() }
            tagBody("scroll")
            highlightToken += 1
            // v6.25: сразу считаем ленту «наверху» — пилюля гаснет без мигания,
            // заморозка сбрасывается, список едет к самому верху.
            isAtTop = true
            unfreezeLive(scrollToTop: true)
        }
    }

    /// v6.25: ручное сворачивание верхней шапки (панель устройства и поиска).
    /// Автоскрытие при скролле убрано — шапка прячется и возвращается только
    /// этой кнопкой: «Свернуть» / «Показать».
    private var collapseHeaderPill: some View {
        floatingPill(icon: headerCollapsed ? "chevron.down" : "chevron.up",
                     title: headerCollapsed ? "Показать" : "Свернуть",
                     active: headerCollapsed,
                     accessibility: headerCollapsed ? "Показать верхнюю панель"
                                                    : "Свернуть верхнюю панель") {
            if appearance.hapticsEnabled { Haptics.tap() }
            tagBody("ui")
            withAnimation(appearance.uiAnimation) { headerCollapsed.toggle() }
        }
    }

    /// v6.24: отдельная компактная кнопка «Дата» — плавающий стек
    /// `.topTrailing`: «↑ N новых», «Свернуть / Показать», «Дата» (иконка
    /// календаря + выбранный день). Кнопки «Все / Сегодня / Вчера / Дата»
    /// из ряда фильтров убраны.
    /// v6.25: тот же общий стиль `floatingPill`, что у «↑ N новых» и «Свернуть».
    private var dateButton: some View {
        let active = dateFilter != .all
        return floatingPill(icon: "calendar",
                            title: dayChipTitle,
                            active: active,
                            accessibility: "Выбрать дату в журнале: \(dayChipTitle)") {
            if appearance.hapticsEnabled { Haptics.tap() }
            tagBody("ui")
            if case .day(let date) = dateFilter { pickedDay = date } else { pickedDay = Date() }
            showDayPicker = true
        }
    }

    /// v6.25: единая плавающая пилюля Журнала — одинаковая высота 32 pt,
    /// `Capsule()`, шрифт 13 pt semibold, одинаковые поля 13 pt, иконка слева
    /// и чёткий контур 0.8 pt без мягкой тени (v6.32: drop-shadow заставлял
    /// перекомпоновывать весь прокручиваемый список под кнопками на каждом
    /// кадре 120 Гц). Цвета семантические: `destructive` — акцентная зелёная
    /// для «↑ N новых», остальные — стекло системной подложки (акцентная
    /// обводка, когда фильтр/шапка активны).
    private func floatingPill(icon: String, title: String, active: Bool = false,
                              destructive: Bool = false,
                              accessibility: String,
                              action: @escaping () -> Void) -> some View {
        let fill: Color = destructive
            ? accent
            : Color(uiColor: .secondarySystemGroupedBackground).opacity(0.97)
        let foreground: Color = destructive ? .white : (active ? accent : Color.primary)
        let border: Color = destructive
            ? Color.white.opacity(0.38)
            : (active ? accent : Color.primary).opacity(active ? 0.50 : 0.16)
        return Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .bold))
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .monospacedDigit()
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, 13)
            .frame(height: 32)
            .background(fill, in: Capsule())
            .overlay(Capsule().strokeBorder(border, lineWidth: 0.8))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibility)
    }

    /// v6.25: правый плавающий стек Журнала. Три кнопки в одном стиле:
    /// «↑ N новых» (если внизу и есть новые), «Свернуть / Показать» и «Дата».
    /// Идея 7.1: при тумблере `showFloatingStackToggle` сверху есть компактный
    /// кружок «•••» — по тапу весь стек плавно сворачивается в этот кружок
    /// с маленьким числовым бейджем новых запросов; повторный тап разворачивает.
    /// v6.26: прятать ли правый плавающий стек сейчас — идёт прокрутка ленты
    /// и включён тумблер «Скрывать кнопки при прокрутке».
    private var floatingStackHiddenByScroll: Bool {
        appearance.hideFloatingStackOnScroll && isScrollingActive
    }

    private var floatingStack: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if appearance.showFloatingStackToggle && floatingStackCollapsed {
                collapsedFloatingButton
                    .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .trailing)))
            } else {
                if appearance.showFloatingStackToggle {
                    Button {
                        if appearance.hapticsEnabled { Haptics.tap() }
                        tagBody("ui")
                        withAnimation(appearance.uiAnimation) { floatingStackCollapsed = true }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color.primary)
                            .frame(width: 32, height: 32)
                            .background(Color(uiColor: .secondarySystemGroupedBackground).opacity(0.97),
                                        in: Circle())
                            .overlay(Circle().strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.8))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Скрыть кнопки Журнала")
                }
                if !isAtTop && pendingNewCount > 0 {
                    newItemsPill
                        .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .trailing)))
                }
                collapseHeaderPill
                dateButton
            }
        }
        .padding(.top, 10)
        .padding(.trailing, 16)
        .animation(appearance.uiAnimation, value: floatingStackCollapsed)
    }

    /// v6.25: свёрнутый стек — маленький кружок «•••» с бейджем новых запросов.
    private var collapsedFloatingButton: some View {
        let count = isAtTop ? 0 : pendingNewCount
        return Button {
            if appearance.hapticsEnabled { Haptics.select() }
            tagBody("ui")
            withAnimation(appearance.uiAnimation) { floatingStackCollapsed = false }
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.primary)
                    .frame(width: 36, height: 36)
                    .background(Color(uiColor: .secondarySystemGroupedBackground).opacity(0.97), in: Circle())
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.8))
                if count > 0 {
                    Text(count > 99 ? "99+" : "\(count)")
                        .font(.system(size: 9, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 3.5)
                        .frame(minWidth: 16, minHeight: 16)
                        .background(accent, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.5), lineWidth: 0.6))
                        .offset(x: 5, y: -5)
                }
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(count > 0
                            ? "Показать кнопки Журнала, новых событий: \(count)"
                            : "Показать кнопки Журнала")
    }

    /// v6.28: компактный чип монитора фризов — «120Hz · 2 фриза · 18 мс».
    /// Тап открывает лист с последними фризами и причиной.
    private var hitchMonitorChip: some View {
        V5LogHitchChip(accent: accent) {
            if appearance.hapticsEnabled { Haptics.tap() }
            tagBody("ui")
            showHitchSheet = true
        }
    }

    /// v6.25: маршруты для редактора вида — базовые + встретившиеся в ленте.
    private var styleRouteLabels: [String] {
        var seen = Set<String>()
        var out: [String] = []
        let defaults = ["DIRECT", "С улицы", "LOCAL", "TS", "SE #1", "Monaco-Chain", "Finland-AWG",
                        "Andorra-Chain", "Albania-Chain", "Latvia-AWG"]
        for label in defaults where seen.insert(label).inserted { out.append(label) }
        for domain in derived.routeDomains {
            if let label = client.routeMatches[domain]?.shortLabel, !label.isEmpty,
               seen.insert(label).inserted {
                out.append(label)
            }
        }
        return out
    }

    // MARK: - v6.8: пакетная метка маршрута (DIRECT / узел)

    /// Домены строк журнала (без NextDNS) для `route_map?action=batch`.
    /// v6.11: ключ запроса — нормализованный хост (`routeDomainKey`), поэтому
    /// URL вида `https://app-measurement.com/sdk-exp` ищется как
    /// `app-measurement.com` и находит ответ роутера.
    private var routeBatchDomains: [String] { derived.routeDomains }

    /// Стабильный ключ: переводит задачу, когда меняется набор доменов
    /// в строках (новые события, догрузка, поиск, фильтр).
    private var routeBatchKey: String { derived.routeKey }

    private var selectedDevice: V5JournalDevice? {
        let id = deviceRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return nil }
        return feed.devices.first { $0.id == id }
    }

    /// Лента с учётом выбранной даты — база для списка и счётчиков.
    private var allRows: [V5MergedRow] { derived.allRows }

    private var rows: [V5MergedRow] { derived.rows }

    /// v6.16: дни ленты — по разделу на день (`Section` с заголовком-датой).
    private var daySections: [V5LogDaySection] { derived.daySections }

    /// v6.16: сигнатура меток маршрута для показанных доменов — меняется,
    /// только когда у домена ленты появилась/сменилась метка (DIRECT / узел).
    /// По ней `V5LogFeedList` понимает, что строки пора пересобрать.
    /// v6.19: во время прокрутки отдаём последнюю применённую подпись —
    /// пришедшие метки маршрута не дёргают `List` под пальцем; они применятся
    /// при переходе в `.idle`.
    private var routeBadgeSignature: String {
        var hasher = Hasher()
        var matched = 0
        for domain in derived.routeDomains {
            if let match = client.routeMatches[domain] {
                matched += 1
                hasher.combine(domain)
                hasher.combine(match.shortLabel ?? "")
            }
        }
        let fresh = "\(matched)|\(hasher.finalize())"
        if isScrollingActive {
            return feedStore.routeBadgeSig.isEmpty ? fresh : feedStore.routeBadgeSig
        }
        if feedStore.routeBadgeSig != fresh { feedStore.routeBadgeSig = fresh }
        return fresh
    }

    /// v6.16: готовый снимок низа ленты для `V5LogFeedList`.
    private var feedLoadMore: V5LogLoadMoreModel {
        let state = loadMoreState
        var model = V5LogLoadMoreModel()
        model.isEmpty = state.isEmpty
        model.deviceDone = state.deviceDone
        model.title = loadMoreTitle
        model.icon = loadMoreIcon
        model.caption = loadMoreCaption
        model.disabled = isLoadingMore
        model.pageTick = pageTick
        model.isLoading = isLoadingMore
        model.failed = loadMoreFailed
        model.manual = loadMorePaused
        return model
    }

    /// Из каких источников собрана лента — «Flint 4 · NextDNS · С улицы».
    private var sourceSummary: String { derived.sourceSummary }

    /// Есть ли что догружать в живой ленте: показан весь лимит и журнал
    /// AdGuard Home ещё знает более старые записи.
    private var canLoadMore: Bool {
        // v6.15: у выбранного домашнего устройства история тянется с роутера
        // серверным фильтром `client=<ip>` (отдельный курсор). Пока история
        // не загружена или сервер не сказал `done` — есть что догружать.
        if let ip = deviceHistoryClient {
            if client.isLoadingDeviceHistory { return true }
            if client.deviceHistoryClient != ip { return true }
            return !client.deviceHistoryDone
        }
        // Курсор есть — в журнале AdGuard Home ещё остались более старые записи.
        guard !(client.queryLogOldest ?? "").isEmpty else { return false }
        // v5.3.0: у выбранного домашнего или уличного устройства в списке только
        // его собственные строки. До лимита показа (400→500) они не дорастают,
        // и проверка `rows.count >= visibleLimit` навсегда закрывала догрузку:
        // iPhone My застревал на 329 событиях, хотя история в журнале на SSD
        // была. Для устройства догружаем, пока AGH отдаёт курсор.
        if let selectedDevice, selectedDevice.kind != .nextdns { return true }
        // v6.18: у «Все устройства» с фильтром/поиском строк тоже меньше
        // visibleLimit (354 < 400) — при наличии курсора догрузка доступна,
        // а от бесконечного цикла страхуют счётчики автодогрузки.
        return true
    }

    /// Для выбранного дня — есть ли ещё история в журнале AdGuard Home.
    private var canLoadDeeper: Bool {
        guard historyDay != nil, !client.isLoadingDayLog else { return false }
        return !client.dayLogDone && client.dayLogLoaded > 0
    }

    /// Что можно догрузить внизу ленты. Источники считаются отдельно: журнал
    /// AdGuard Home листается страницами по 500, а NextDNS — своим курсором
    /// профиля, и в одной его странице может не быть ни одной строки выбранного
    /// устройства, поэтому `rows.count` к NextDNS не применим.
    private struct LoadMoreState {
        /// Живой журнал Flint 4: показан весь лимит, а AGH знает более старые.
        var flint = false
        /// Журнал выбранного дня из AdGuard Home.
        var flintDay = false
        /// Следующая страница профиля NextDNS по курсору.
        var nextdns = false
        /// v6.15: история выбранного устройства исчерпана — внизу подпись,
        /// без кнопки и без маячка автодогрузки.
        var deviceDone = false

        var isEmpty: Bool { !flint && !flintDay && !nextdns && !deviceDone }
    }

    private var loadMoreState: LoadMoreState {
        var state = LoadMoreState()
        let kind = selectedDevice?.kind
        // Когда выбран профиль NextDNS, строки Flint 4 отфильтрованы — его
        // журнал листается только курсором NextDNS.
        if kind != .nextdns {
            if historyDay != nil {
                state.flintDay = canLoadDeeper || client.isLoadingDayLog
            } else if let ip = deviceHistoryClient,
                      client.deviceHistoryClient == ip,
                      client.deviceHistoryDone,
                      !client.isLoadingDeviceHistory {
                // v6.15: вся история устройства загружена — честная подпись.
                state.deviceDone = true
            } else {
                state.flint = canLoadMore
            }
        }
        if kind == .nextdns || selectedDevice == nil {
            // Пока API отдал курсор, следующая страница есть — даже если в этой
            // не было записей выбранного устройства. Пока страница грузится,
            // кнопка остаётся на месте и показывает «Загружаю…».
            state.nextdns = nextdns.logCursor != nil || nextdns.isLoadingLogs
        }
        return state
    }

    private var isLoadingMore: Bool {
        if isLoadingPage { return true }
        let state = loadMoreState
        return (state.flint && (client.isLoadingMoreLog || client.isLoadingDeviceHistory))
            || (state.flintDay && client.isLoadingDayLog)
            || (state.nextdns && nextdns.isLoadingLogs)
    }

    private var loadMoreTitle: String {
        if isLoadingMore {
            // v6.15: для устройства — честный статус первичной загрузки.
            return deviceHistoryClient != nil ? "Загружаю историю…" : "Загружаю…"
        }
        let state = loadMoreState
        if state.nextdns && (state.flint || state.flintDay) { return "Загрузить ещё" }
        if state.nextdns { return "Загрузить ещё из NextDNS" }
        if state.flintDay { return "Загрузить глубже" }
        return "Показать ещё 500"
    }

    private var loadMoreIcon: String {
        loadMoreState.flintDay ? "clock.arrow.circlepath" : "arrow.down.circle"
    }

    private var loadMoreCaption: String? {
        let state = loadMoreState
        if state.deviceDone {
            return rows.count == 1 ? "1 событие" : "\(rows.count) событий"
        }
        if state.flint {
            // v6.14: честное число по текущему виду (устройство/фильтр/поиск),
            // а не «9 из 16726» — раньше здесь был общий счёт по всем
            // устройствам. v6.15: для устройства это «N из M» по его истории.
            let total = derived.matchingCount
            if total > rows.count { return "\(rows.count) из \(total)" }
            return "\(total) загружено"
        }
        if state.flintDay { return "\(client.dayLogLoaded) за день" }
        if state.nextdns { return "NextDNS" }
        return nil
    }

    /// v6.14: автодогрузка не запускается на пустом экране до первичной
    /// загрузки. v6.18: проверка `rows.count >= visibleLimit` убрана — при
    /// выбранном устройстве или фильтре («Только разрешённые» — 354 строки,
    /// поиск) строк всегда меньше лимита, и автодогрузка намертво вставала
    /// (а кнопки «Показать ещё 500» с 6.17 нет). Теперь достаточно, чтобы
    /// источник не был исчерпан, первичная загрузка не шла и в источнике уже
    /// были загруженные данные; от бесконечного цикла страхуют
    /// `emptyAutoPages < 3` и `autoPagesRun < 40` в `performLoadMore`.
    private var autoLoadEligible: Bool {
        let state = loadMoreState
        if state.flint {
            if state.deviceDone || client.isLoadingDeviceHistory || client.isLoadingMoreLog { return false }
            if let ip = deviceHistoryClient {
                // История устройства грузится своим курсором `client=<ip>`:
                // не стартуем, пока первичная загрузка ещё идёт.
                guard client.deviceHistoryClient == ip else { return false }
                return !client.deviceHistory.isEmpty || !client.queryLog.isEmpty
                    || !rows.isEmpty || !daySections.isEmpty
            }
            return !client.queryLog.isEmpty || !rows.isEmpty || !daySections.isEmpty
        }
        if state.flintDay {
            guard historyDay != nil, !client.isLoadingDayLog else { return false }
            return !client.dayLogItems.isEmpty || !rows.isEmpty || !daySections.isEmpty
        }
        if state.nextdns { return true }
        return false
    }

    /// Одна кнопка на все источники: при «Все устройства» догружает и живой
    /// журнал Flint 4, и следующую страницу NextDNS, не оставляя старые
    /// страницы NextDNS за лимитом показа.
    ///
    /// `auto` — вызов автодогрузкой при прокрутке до низа списка: без
    /// виброотклика и с паузой, когда страницы перестали приносить строки.
    /// v6.14: строго одна страница на один ручной тап и одна — на один
    /// реальный доход до конца заполненного списка.
    private func performLoadMore(auto: Bool = false) {
        let state = loadMoreState
        guard !state.isEmpty, !state.deviceDone, !isLoadingMore, !isLoadingPage else { return }
        if auto {
            guard autoLoadEligible else { return }
            // v6.17: кнопки «Показать ещё 500» больше нет — автодогрузка
            // продолжает историю, пока пользователь доходит до низа списка;
            // лимит 40 страниц только страхует от бесконечного цикла.
            guard emptyAutoPages < 3, autoPagesRun < 40 else { return }
            autoPagesRun += 1
        } else {
            // Ручной тап начинает автодогрузку заново.
            resetAutoLoad()
            Haptics.tap()
        }
        loadMoreFailed = false
        loadMorePaused = false
        isLoadingPage = true
        if state.flint { visibleLimit += 500 }
        if state.nextdns && selectedDevice == nil { visibleLimit += 150 }
        // v6.35: футер сразу показывает «Загружаю…» — напрямую в координатор,
        // без пересборки `LogV5View.body`.
        loadMoreStateChanged()
        Task {
            // v6.20: сначала дождаться фоновой сборки после поднятия лимита
            // показа — «до» считается по уже применённому лимиту (как раньше),
            // а не по старому снимку.
            // v6.34: без 220 мс дебаунса и без ожидания остановки прокрутки —
            // страница нужна заранее, ещё до того как палец дойдёт до дна.
            let beforeKey = derivedKey
            requestDerived(immediate: true, bypassScrollGate: true)
            await feedStore.awaitApplied(key: beforeKey)
            let shownBefore = rows.count
            // v6.26: пришла ли страница (`ok: true`) — в отличие от сбоя сети
            // или `ok: false`. Нужно, чтобы не ставить ложное «↻ Повторить»,
            // когда страница ok, но в ней не оказалось строк выбранного
            // устройства (уличные записи под 127.0.0.1 раздаются по сокету).
            var pageOK = true
            if state.flint {
                if let ip = deviceHistoryClient {
                    // v6.15: страница истории устройства серверным фильтром
                    // (`client=<ip>`, для улицы — `127.0.0.1`).
                    pageOK = await client.loadMoreDeviceHistory(ip: ip)
                } else {
                    pageOK = await client.loadMoreQueryLog()
                }
            }
            if state.flintDay, let day = historyDay {
                await client.loadQueryLogDay(day, maxItems: client.dayLogLoaded + 1500)
            }
            if state.nextdns { await nextdns.loadMoreLogs() }
            // v6.20: дождаться фоновой сборки новой страницы перед замером
            // (иначе `rows` ещё старый снимок и прирост строк теряется).
            // v6.30: ждём именно снимок с новым ключом — пересчёт может быть
            // отложен (прокрутка / дебаунс).
            // v6.34: применяем результат страницы сразу — без 220 мс дебаунса
            // и без паузы оседания (в координаторе — pageTick).
            let afterKey = derivedKey
            requestDerived(immediate: true, bypassScrollGate: true)
            await feedStore.awaitApplied(key: afterKey)
            // Страница могла не принести ни одной строки для текущего вида
            // (у выбранного NextDNS-устройства в ней нет его записей, или
            // фильтр не пропустил ни одной) — считаем такие страницы, чтобы
            // автодогрузка встала, а не просила пустое бесконечно.
            // v6.17: пачка из 500 строк применяется без анимации сдвига ленты.
            let grew = rows.count > shownBefore
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                if grew {
                    emptyAutoPages = 0
                    loadMoreFailed = false
                    loadMorePaused = false
                } else {
                    emptyAutoPages += 1
                    let after = loadMoreState
                    if !pageOK {
                        // Настоящий сбой (сеть / `ok: false`) — «Повторить».
                        loadMoreFailed = !after.isEmpty && !after.deviceDone
                        loadMorePaused = false
                    } else if auto && emptyAutoPages < 3 && autoPagesRun < 40
                                && !after.isEmpty && !after.deviceDone {
                        // v6.26: страница ok, просто в ней нет строк этого
                        // устройства — ложное «Повторить» не ставим: маячок
                        // сделает следующий авто-шаг сам (до лимита попыток).
                        loadMoreFailed = false
                        loadMorePaused = false
                    } else {
                        // Страница ok, но автодогрузка встала — честная
                        // кнопка «Загрузить ещё» (это не ошибка).
                        loadMoreFailed = false
                        loadMorePaused = !after.isEmpty && !after.deviceDone
                    }
                }
                isLoadingPage = false
                pageTick += 1
            }
            // v6.35: страница применена — обновить футер/маячок напрямую,
            // без `@State` и пересборки `LogV5View.body`.
            loadMoreStateChanged()
        }
    }

    /// v6.15: выбрано устройство — сразу одним запросом тянем его историю
    /// с роутера (`client=<ip>`; для улицы — `127.0.0.1`).
    private func ensureDeviceHistory() {
        guard let ip = deviceHistoryClient else { return }
        guard client.deviceHistoryClient != ip else { return }
        Task { _ = await client.loadDeviceHistory(ip: ip, before: client.queryLogOldest) }
    }

    /// Сброс автодогрузки: смена устройства, фильтра, дня, поиска и ручное
    /// обновление начинают её заново.
    private func resetAutoLoad() {
        clearAutoLoadCounters()
        loadMoreFailed = false
        loadMorePaused = false
        pageTick += 1
        // v6.35: новый маячок/сброс статуса низа — без пересборки `body`.
        loadMoreStateChanged()
    }

    /// Только счётчики, без нового маячка: смена поискового запроса
    /// сбрасывает паузу, но не просит страницу на каждую букву.
    private func clearAutoLoadCounters() {
        emptyAutoPages = 0
        autoPagesRun = 0
    }

    private var emptyText: String {
        if let selectedDevice {
            switch logFilter {
            case .blocked:
                return "У устройства \(selectedDevice.name) нет блокировок в загруженных записях. Снимите фильтр или выберите другое устройство."
            case .allowed:
                return "У устройства \(selectedDevice.name) нет разрешённых запросов в загруженных записях. Снимите фильтр или догрузите журнал кнопкой «Повторить» ниже."
            case .all:
                if selectedDevice.kind == .nextdns, nextdns.logCursor != nil {
                    return "В этой странице журнала NextDNS записей устройства \(selectedDevice.name) нет — они могут быть глубже. Догрузите журнал кнопкой «Повторить» ниже."
                }
                return "У устройства \(selectedDevice.name) нет событий в загруженных записях. Обновите журнал или выберите другое устройство."
            }
        }
        if let day = historyDay {
            if client.isLoadingDayLog {
                return "Догружаю журнал за \(V5LogDayFilter.longTitle(day))… просмотрено \(client.dayLogScanned) записей."
            }
            return "За \(V5LogDayFilter.longTitle(day)) записей нет: в журнале AdGuard Home на SSD их не нашлось. Проверь дату — и «Обновить»."
        }
        switch logFilter {
        case .all:
            return "Пока пусто: журналы загружаются при открытии вкладки."
        case .blocked:
            return "В загруженных записях нет блокировок. Снимите фильтр «Только блокировки»."
        case .allowed:
            return "В загруженных записях нет разрешённых запросов. Снимите фильтр «Только разрешённые»."
        }
    }

    /// Смена любого из значений перезапускает цикл опроса; уход с экрана
    /// (`.task` отменяется) или в фон — останавливает его.
    private var liveKey: String {
        "\(isLive)-\(scenePhase == .active)"
    }

    // MARK: - v6.20: лента (UIKit UICollectionView или прежний SwiftUI List)

    /// v6.20: содержимое ленты под флагом `v5_log_uikit_feed`.
    /// `true` — чистый UIKit `UICollectionView` (`V5LogCollectionView`,
    /// NetNewsWire-подход: diffable data source, ячейки без SwiftUI);
    /// `false` — прежний SwiftUI `List` (`V5LogFeedList`) для мгновенного отката.
    @ViewBuilder
    private var feedContent: some View {
        if uikitFeed {
            V5LogCollectionView(
                token: feedToken,
                sections: daySections,
                totalRows: allRows.count,
                counterText: counterText,
                sourceSummary: sourceSummary,
                isLive: isLive,
                emptyText: emptyText,
                canResetDevice: selectedDevice != nil,
                loadMore: feedLoadMore,
                pager: pager,
                accent: accent,
                tick: tickModel,
                badgeSignature: routeBadgeSignature,
                badgeFor: { row in routeBadgeInfo(for: row) },
                scrollToTopToken: scrollToTopToken,
                scrollToTopAnimated: scrollToTopAnimated,
                appearance: appearance,
                appearanceToken: appearanceToken,
                highlightToken: highlightToken,
                actionToken: actionToken,
                onShowAll: {
                    Haptics.tap()
                    tagBody("ui")
                    deviceRaw = ""
                },
                onRowTap: { row in
                    Haptics.tap()
                    tagBody("ui")
                    activeSheet = .details(row)
                },
                onBlock: { row in
                    Haptics.warning()
                    Task { await client.toggleBlockDomain(row.domain, block: true) }
                },
                onAllow: { row in
                    Haptics.select()
                    Task { await client.toggleBlockDomain(row.domain, block: false) }
                },
                onAllowTemp: { row in
                    Haptics.select()
                    Task { _ = await client.allowTemporarily(row.domain, minutes: 15) }
                },
                onWhy: { row in
                    Haptics.tap()
                    tagBody("ui")
                    activeSheet = .why(row.domain)
                },
                onRoute: { row in
                    Haptics.tap()
                    tagBody("ui")
                    activeSheet = .route(row.domain)
                },
                onDevice: { row in
                    tagBody("ui")
                    activeSheet = .device(device(for: row))
                },
                onLoadMore: {
                    tagBody("loadMore")
                    actionToken += 1
                    performLoadMore()
                },
                onAutoLoad: { performLoadMore(auto: true) },
                // v6.17: только булево состояние верха — без scrollOffset на кадр.
                // v6.19: пока идёт прокрутка (инерция), не размораживаем —
                // новые строки не встают под палец; разморозка в `.idle`.
                onTopVisible: {
                    tagBody("scroll")
                    if !isAtTop { isAtTop = true }
                    if !isScrollingActive { unfreezeLive(scrollToTop: false) }
                },
                onTopHidden: {
                    tagBody("scroll")
                    if isAtTop { isAtTop = false }
                    freezeLiveIfNeeded()
                },
                onScrollPhaseChange: handleScrollPhase,
                onRefresh: {
                    await refreshAll()
                    tagBody("ui")
                    actionToken += 1
                },
                onPrefetchRoutes: { domains in
                    client.enqueueRouteBatch(domains: domains)
                },
                onPrioritizeRoutes: { domains in
                    // v6.34: остановка прокрутки — видимые на экране строки
                    // встают в начало очереди route_map.
                    client.enqueueRouteBatch(domains: domains, priority: true)
                }
            )
        } else {
            V5LogFeedList(
                        sections: daySections,
                        counterText: counterText,
                        sourceSummary: sourceSummary,
                        isLive: isLive,
                        emptyText: emptyText,
                        canResetDevice: selectedDevice != nil,
                        loadMore: feedLoadMore,
                        accent: accent,
                        appearance: appearance,
                        tick: tickModel,
                        badgeSignature: routeBadgeSignature,
                        badgeFor: { row in routeBadgeInfo(for: row) },
                        onShowAll: {
                            Haptics.tap()
                            tagBody("ui")
                            deviceRaw = ""
                        },
                        onRowTap: { row in
                            Haptics.tap()
                            tagBody("ui")
                            activeSheet = .details(row)
                        },
                        onBlock: { row in
                            Haptics.warning()
                            Task { await client.toggleBlockDomain(row.domain, block: true) }
                        },
                        onAllow: { row in
                            Haptics.select()
                            Task { await client.toggleBlockDomain(row.domain, block: false) }
                        },
                        onAllowTemp: { row in
                            Haptics.select()
                            Task { _ = await client.allowTemporarily(row.domain, minutes: 15) }
                        },
                        onWhy: { row in
                            Haptics.tap()
                            tagBody("ui")
                            activeSheet = .why(row.domain)
                        },
                        onRoute: { row in
                            Haptics.tap()
                            tagBody("ui")
                            activeSheet = .route(row.domain)
                        },
                        onDevice: { row in
                            tagBody("ui")
                            activeSheet = .device(device(for: row))
                        },
                        onLoadMore: { tagBody("loadMore"); performLoadMore() },
                        onAutoLoad: { performLoadMore(auto: true) },
                        // v6.17: только булево состояние верха — без scrollOffset на кадр.
                        // v6.19: пока идёт прокрутка (инерция), не размораживаем —
                        // новые строки не встают под палец; разморозка в `.idle`.
                        onTopVisible: {
                            tagBody("scroll")
                            if !isAtTop { isAtTop = true }
                            if !isScrollingActive { unfreezeLive(scrollToTop: false) }
                        },
                        onTopHidden: {
                            tagBody("scroll")
                            if isAtTop { isAtTop = false }
                            freezeLiveIfNeeded()
                        },
                        onScrollPhaseChange: handleScrollPhase

            )
            .equatable()
        }
    }

    /// v6.20: дешёвая подпись содержимого ленты для UIKit-коллекции — меняется
    /// только когда реально пришёл новый снимок производных данных.
    private var feedToken: String {
        let d = derived
        let first = d.rows.first?.id ?? ""
        let last = d.rows.last?.id ?? ""
        let sections = d.daySections.map { "\($0.id):\($0.rows.count)" }.joined(separator: ",")
        return "\(d.signature)|\(d.rows.count)|\(first)|\(last)|\(sections)"
    }

    // MARK: - Экран

    var body: some View {
        // v6.32: лёгкий счётчик пересборок LogV5View.body для отчёта монитора
        // фризов (при выключенном мониторе — одна проверка флага).
        let _ = V5LogHitchMonitor.noteBodyTick()
        VStack(spacing: 0) {
            // v6.25: ручное сворачивание шапки — только кнопкой «Свернуть»
            // в плавающем стеке; автоскрытие при скролле убрано.
            if !headerCollapsed {
                header
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            NavigationStack {
                ScrollViewReader { proxy in
                feedContent
                // v6.17: пилюля «↑ N новых» поверх верха ленты (не меняет
                // геометрию списка, пока пользователь пролистан вниз).
                // v6.22: справа в зоне заголовка дня (iOS 27: заголовок слева,
                // пилюля справа) — дата «Сегодня · 23 декабря 2026» свободно читается.
                .overlay(alignment: .topTrailing) {
                    // v6.25: единый правый плавающий стек: «•••» (если включён),
                    // «↑ N новых», «Свернуть / Показать», «Дата».
                    // v6.26: во время прокрутки стек плавно прячется (тумблер
                    // `hideFloatingStackOnScroll`, по умолчанию включён).
                    floatingStack
                        // v6.32: без drop-shadow (чёткий контур 0.8 pt) — стек
                        // больше не перекомпоновывает список под кнопками на
                        // каждом кадре; при скрытии на старте драга прячем
                        // мгновенно, показываем плавно.
                        .compositingGroup()
                        .opacity(floatingStackHiddenByScroll ? 0 : 1)
                        .allowsHitTesting(!floatingStackHiddenByScroll)
                        .animation(floatingStackHiddenByScroll ? nil : appearance.uiAnimation,
                                   value: floatingStackHiddenByScroll)
                }
                // v6.28: чип монитора фризов (CADisplayLink 120 Гц) — левый
                // нижний угол над таббаром, не перекрывает время и правые кнопки.
                .overlay(alignment: .bottomLeading) {
                    if appearance.showHitchLogger {
                        hitchMonitorChip
                            .padding(.leading, 14)
                            .padding(.bottom, 10)
                    }
                }
                .miniPlayerInset()
                .glassListBackground()
                .softTopScrollEdgeEffect()
                .auroraNavigationClear(accent: accent)
                .navigationTitle(selectedDevice?.name ?? "Все устройства")
                .navigationBarTitleDisplayMode(.inline)
                // v6.9: одна общая кнопка «Пауза интернета / Включить интернет»
                // всего трафика выбранного устройства — справа от заголовка с
                // его именем (не рядом с кнопкой (i) в шапке). Для «Все
                // устройства» и NextDNS кнопки нет.
                // v6.11: капсула не сжимается на длинных именах устройств —
                // `fixedSize` + приоритет отдают её ширину целиком, а имя
                // подстраивается через `minimumScaleFactor`.
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        HStack(spacing: 7) {
                            // v6.36: верхняя шапка свёрнута — слева от имени
                            // устройства компактная кнопка выбора устройства
                            // (открывает тот же список, что и селектор в шапке).
                            if headerCollapsed {
                                compactDevicePickerButton
                            }
                            Text(selectedDevice?.name ?? "Все устройства")
                                .font(.system(size: 20, weight: .bold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                            if let device = selectedDevice {
                                devicePauseButton(device)
                                    .layoutPriority(1)
                            }
                            // v6.24: кнопка редактора вида Журнала — правее
                            // «Пауза интернета» (компактная иконка-слайдеры).
                            Button {
                                if appearance.hapticsEnabled { Haptics.tap() }
                                // v6.26: пикер «Тема» стартует с той темы, что
                                // сейчас показана (режим темы Журнала).
                                styleStore.editDark = effectiveIsDark
                                tagBody("ui")
                                activeSheet = .style
                            } label: {
                                Image(systemName: "slider.horizontal.3")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .frame(width: 28, height: 26)
                                    .foregroundStyle(accent)
                                    .background(accent.opacity(0.14),
                                                in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                    .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .layoutPriority(1)
                            .accessibilityLabel("Настройка вида Журнала")
                        }
                    }
                }
                // Ряд фильтров живёт вне List: в строке списка горизонтальный
                // ScrollView обрезал левый чип («ытия» вместо «Все события»).
                // Здесь он под заголовком, всегда виден и ничего не режет.
                .safeAreaInset(edge: .top, spacing: 0) {
                    filtersRow
                        .padding(.horizontal, 10)
                        .padding(.top, 6)
                        .padding(.bottom, 8)
                        .frame(maxWidth: .infinity)
                        // v6.20: без живого `.ultraThinMaterial` под прокруткой —
                        // непрозрачная плашка в тоне Aurora (120 Гц без блюра
                        // на каждом кадре).
                        .background(filtersBarColor)
                        .overlay(alignment: .bottom) {
                            Rectangle()
                                .fill(Color.primary.opacity(0.06))
                                .frame(height: 0.5)
                        }
                }
                .refreshable {
                    await refreshAll()
                    tagBody("ui")
                    actionToken += 1
                }
                // 6.1: повторный тап по вкладке «Журнал» — в самое начало
                // ленты (тот же жест, что у стандартных приложений).
                .onReceive(NotificationCenter.default.publisher(for: .v5LogScrollToTop)) { _ in
                    if uikitFeed {
                        // v6.20: UIKit-лента прокручивается через scrollToItem.
                        tagBody("scroll")
                        scrollToTopAnimated = true
                        scrollToTopToken += 1
                    } else {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            proxy.scrollTo(LogV5View.topAnchorID, anchor: .top)
                        }
                    }
                    // Имена устройств обновляем по свежему TTL (30 с), чтобы
                    // журнал не держал старые имена с прошлого открытия.
                    Task { await client.refreshRouterDeviceNamesIfStale() }
                }
                // v6.17: разморозка по тапу на «↑ N новых» — сразу к верху ленты.
                .onChange(of: scrollToTopToken) { _, _ in
                    guard !uikitFeed else { return }   // UIKit-лента: см. scrollToItem в координаторе
                    var transaction = Transaction()
                    transaction.disablesAnimations = true
                    withTransaction(transaction) {
                        proxy.scrollTo(LogV5View.topAnchorID, anchor: .top)
                    }
                }
                // v6.20: фоновый пересчёт ленты при смене данных/фильтров.
                .onChange(of: derivedKey, initial: true) { old, _ in
                    requestDerived(immediate: old == nil)
                }
                // v6.17: .task вместо .onAppear { Task } — отменяется при уходе с экрана.
                .task {
                    await client.refreshRouterDeviceNamesIfStale()
                }
                .onChange(of: routeBatchKey, initial: true) { _, _ in
                    // v6.10: пакетный route_map для ВСЕХ доменов журнала — не
                    // только первых 60. Клиент копит очередь и сам шлёт её
                    // пачками по 60 уникальных доменов без свежего кэша.
                    let domains = routeBatchDomains
                    guard !domains.isEmpty else { return }
                    client.enqueueRouteBatch(domains: domains)
                }
                .task(id: liveKey) {
                    // v6.17: стартовые загрузки Журнала идут параллельно,
                    // а не строго друг за другом (имена, журнал, NextDNS,
                    // улица, онлайн-устройства, история выбранного устройства).
                    let client = self.client
                    let tools = self.tools
                    let nextdns = self.nextdns
                    let needLog = client.queryLog.isEmpty
                    let needNextDNS = nextdns.logs.isEmpty
                    let needStreet = client.streetDomains.isEmpty
                    let needOnline = client.onlineDevices.isEmpty || tools.devices.isEmpty
                    let needDevices = tools.devices.isEmpty
                    let historyIP = deviceHistoryClient
                    let historyBefore = client.queryLogOldest
                    let needHistory = historyIP != nil && client.deviceHistoryClient != historyIP
                    await withTaskGroup(of: Void.self) { group in
                        // 6.1: имена с роутера обновляем при каждом открытии
                        // Журнала (словарь с диска мог устареть).
                        group.addTask { await client.refreshRouterDeviceNamesIfStale() }
                        if needLog { group.addTask { await client.refreshQueryLogOnly() } }
                        if needNextDNS { group.addTask { await nextdns.refreshLogsLive() } }
                        if needStreet { group.addTask { await client.loadStreetClients(silent: true) } }
                        // Пикеру нужны домашние устройства: клиенты AGH и список роутера.
                        if needOnline {
                            group.addTask { await client.refreshOnlineDevices() }
                            if needDevices { group.addTask { await tools.loadDevices(silent: true) } }
                        }
                        // v6.15: если в Журнале уже выбрано домашнее устройство
                        // (сохранено в AppStorage), сразу тянем его историю
                        // серверным фильтром client=<ip> — вплоть до 11 декабря.
                        if needHistory, let ip = historyIP {
                            group.addTask { _ = await client.loadDeviceHistory(ip: ip, before: historyBefore) }
                        }
                    }
                    tickModel.at = Date()

                    guard isLive, scenePhase == .active else { return }
                    var tick = 0
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        if Task.isCancelled { break }
                        guard isLive, scenePhase == .active else { break }
                        // v6.29: полная пауза Live-публикаций во время прокрутки —
                        // ни опроса, ни @Published (тело экрана и ячейки не
                        // пересобираются под пальцем). После остановки инерции
                        // делает один тихий опрос.
                        if V5LogLiveGate.shared.isScrolling {
                            V5LogLiveGate.shared.tickPending = true
                            continue
                        }
                        await client.refreshQueryLogOnly()
                        // День «Сегодня» держим живым: новые записи дописываем
                        // к догруженному журналу дня, а не теряем их.
                        client.appendFreshToDayLog(from: client.queryLog)
                        await nextdns.refreshLogsLive()
                        // Соединения с улицы — раз в десять секунд: CGI роутера
                        // разбирает лог, дёргать его каждые две секунды незачем.
                        // v6.29: после паузы на прокрутке — освежаем сразу.
                        tick += 1
                        let pending = V5LogLiveGate.shared.tickPending
                        if tick % 5 == 0 || pending {
                            V5LogLiveGate.shared.tickPending = false
                            await client.loadStreetClients(silent: true)
                            await client.refreshOnlineDevices()
                            if pending { tick = 0 }
                        }
                        tickModel.at = Date()
                    }
                }
                .onChange(of: scenePhase) { _, phase in
                    // Вернулись из фона — один тихий опрос, дальше цикл сам продолжится.
                    if phase == .active, isLive {
                        Task {
                            await refreshAll()
                        }
                    }
                }
                .sheet(item: $activeSheet) { item in
                    switch item {
                    case .style:
                        // v6.26: пока лист открыт, Журнал (и сам лист) живьём
                        // показывает тему, выбранную в пикере «Тема» (`editDark`).
                        V5LogStyleSheet(accent: accent, routeLabels: styleRouteLabels)
                            .environment(\.colorScheme, styleStore.editDark ? .dark : .light)
                            .presentationDetents([.medium, .large])
                            .presentationBackgroundInteraction(.enabled)
                            .presentationBackground(.ultraThinMaterial)
                            .presentationDragIndicator(.visible)
                    case .details(let row):
                        V5LogDetailSheet(row: row)
                            .environmentObject(client)
                            .environmentObject(tools)
                            .environmentObject(theme)
                    case .why(let domain):
                        WhyBlockedSheet(domain: domain)
                            .environmentObject(client)
                            .environmentObject(tools)
                            .environmentObject(theme)
                    case .route(let domain):
                        V5DomainRouteSheet(domain: domain)
                            .environmentObject(client)
                            .environmentObject(tools)
                            .environmentObject(theme)
                    case .devices:
                        V5LogDevicePickerSheet(deviceRaw: Binding(get: { deviceRaw },
                                                                  set: { tagBody("ui"); deviceRaw = $0 }),
                                               devices: feed.devices,
                                               totalEvents: feed.rows.count)
                            .environmentObject(theme)
                    case .device(let device):
                        V5LogDeviceSheet(device: device)
                            .environmentObject(client)
                            .environmentObject(nextdns)
                            .environmentObject(tools)
                            .environmentObject(theme)
                    }
                }
                .sheet(isPresented: $showDayPicker) {
                    dayPickerSheet
                }
                .onChange(of: dateFilter) { _, filter in
                    tagBody("ui")
                    visibleLimit = 400
                    unfreezeLive(scrollToTop: false)
                    resetAutoLoad()
                    actionToken += 1
                    Task { await applyDayFilter(filter) }
                }
                .onChange(of: deviceRaw) { _, _ in
                    tagBody("ui")
                    visibleLimit = 400
                    unfreezeLive(scrollToTop: false)
                    resetAutoLoad()
                    actionToken += 1
                    // v6.15: выбрано домашнее устройство — сразу подгружаем
                    // его историю (1 запрос с client=<ip>).
                    ensureDeviceHistory()
                }
                .onChange(of: logFilter) { _, _ in
                    tagBody("ui")
                    visibleLimit = 400
                    unfreezeLive(scrollToTop: false)
                    resetAutoLoad()
                    actionToken += 1
                }
                .onChange(of: search) { _, _ in
                    tagBody("ui")
                    clearAutoLoadCounters()
                    actionToken += 1
                }
                }
            }
        }
        // 6.12: Aurora на весь экран вкладки (edge-to-edge, включая статус-бар
        // и область Liquid Glass таббара). Шапка «Журнала» лежит над стеком,
        // поэтому фон здесь, а внутри NavigationStack — прозрачный контейнер
        // (`auroraNavigationClear`), чтобы стек не закрывал градиент белым.
        .background {
            journalBackground
                .ignoresSafeArea()
        }
        // v6.26: тема Журнала — режим из редактора («Как в iPhone» / всегда
        // светлая / всегда тёмная) или живой предпросмотр темы в открытом листе
        // «Вид Журнала». Меняем окружение только для Журнала, чтобы системные
        // цвета (.label/.secondaryLabel) и UIKit-лента (overrideUserInterfaceStyle)
        // совпадали с выбранной темой.
        .environment(\.colorScheme, effectiveIsDark ? .dark : .light)
        .preferredColorScheme(journalPreferredScheme)
        .animation(appearance.uiAnimation, value: headerCollapsed)
        .onChange(of: appearance.showFloatingStackToggle) { _, on in
            if !on { tagBody("ui"); floatingStackCollapsed = false }
        }
        // v6.28: монитор фризов включается/выключается тумблером и живёт,
        // пока открыт Журнал; выключен — не создаётся CADisplayLink вообще.
        .onAppear {
            if appearance.showHitchLogger { V5LogHitchMonitor.shared.start() }
        }
        .onDisappear {
            pump.cancelDerivedDebounce()
            V5LogHitchMonitor.shared.stop()
        }
        .onChange(of: appearance.showHitchLogger) { _, on in
            if on { V5LogHitchMonitor.shared.start() } else { V5LogHitchMonitor.shared.stop() }
        }
        // v6.33: LogV5View больше НЕ @EnvironmentObject — пульсы объектов
        // приходят сюда, копятся в `pump` (одна пересборка на серию, ноль
        // во время прокрутки) и помечаются для отчёта монитора фризов.
        .onReceive(client.objectWillChange) { _ in externalPulse("client") }
        .onReceive(nextdns.objectWillChange) { _ in externalPulse("nextdns") }
        .onReceive(tools.objectWillChange) { _ in externalPulse("tools") }
        .onReceive(theme.objectWillChange) { _ in externalPulse("theme") }
        .onReceive(feedStore.objectWillChange) { _ in V5LogHitchMonitor.noteBodyReason("derived") }
        // v6.35: правка вида в редакторе (в т. ч. тумблеры LOCAL/TS, цвета маршрутов).
        .onReceive(styleStore.objectWillChange) { _ in V5LogHitchMonitor.noteBodyReason("style") }
        .sheet(isPresented: $showHitchSheet) {
            V5LogHitchSheet(accent: accent)
        }
        // v6.25: собственный центрированный диалог подтверждения отключения
        // интернета — вместо системного `.confirmationDialog` (в iOS 27 он
        // рисовался белым пузырём снизу поверх таббара, IMG_1720).
        .overlay {
            if let device = pendingPauseDevice {
                pauseConfirmCard(device)
            }
        }
        .animation(appearance.uiAnimation, value: pendingPauseDevice?.id)
    }

    /// v6.25: центрированная карточка «Вы точно хотите отключить интернет?»:
    /// затемнённый фон (тап по нему — отмена), squircle 24, `.regularMaterial`,
    /// ширина до 320 pt, две равные кнопки в ряд — «Нет» и красная «Да».
    @ViewBuilder
    private func pauseConfirmCard(_ device: V5JournalDevice) -> some View {
        ZStack {
            Color.black.opacity(0.32)
                .ignoresSafeArea()
                .onTapGesture {
                    tagBody("ui")
                    withAnimation(appearance.uiAnimation) { pendingPauseDevice = nil }
                }
            VStack(spacing: 0) {
                VStack(spacing: 8) {
                    Image(systemName: "wifi.slash")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.red)
                        .frame(width: 46, height: 46)
                        .background(Color.red.opacity(0.12), in: Circle())
                    Text("Вы точно хотите отключить интернет?")
                        .font(.system(size: 17, weight: .bold))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Интернет для «\(device.name)» пропадёт до повторного включения.")
                        .font(.system(size: 13))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 22)
                .padding(.top, 22)
                .padding(.bottom, 18)

                HStack(spacing: 10) {
                    Button {
                        if appearance.hapticsEnabled { Haptics.tap() }
                        tagBody("ui")
                        withAnimation(appearance.uiAnimation) { pendingPauseDevice = nil }
                    } label: {
                        Text("Нет")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(Color.primary.opacity(0.08),
                                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button {
                        if appearance.hapticsEnabled { Haptics.warning() }
                        tagBody("ui")
                        if let target = pauseTarget(device) {
                            performPauseToggle(device: device, target: target, pause: true)
                        }
                        withAnimation(appearance.uiAnimation) { pendingPauseDevice = nil }
                    } label: {
                        Text("Да")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(Color.red,
                                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
            .frame(maxWidth: 320)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.7)
            )
            .shadow(color: .black.opacity(0.22), radius: 26, y: 10)
            .padding(.horizontal, 28)
        }
        .transition(.opacity)
    }

    /// v6.24: фон экрана Журнала из редактора вида (`Стандарт / Тёплый /
    /// Холодный / OLED-чёрный / свой цвет`).
    @ViewBuilder
    private var journalBackground: some View {
        switch appearance.screenBackground {
        case .standard:
            AuroraBackground(accent: accent).opacity(0.9)
        case .warm:
            LinearGradient(
                colors: journalIsDark
                    ? [Color(red: 0.12, green: 0.095, blue: 0.07), Color(red: 0.07, green: 0.055, blue: 0.045)]
                    : [Color(red: 1.0, green: 0.965, blue: 0.915), Color(red: 0.965, green: 0.93, blue: 0.875)],
                startPoint: .top, endPoint: .bottom)
        case .cold:
            LinearGradient(
                colors: journalIsDark
                    ? [Color(red: 0.06, green: 0.08, blue: 0.115), Color(red: 0.035, green: 0.045, blue: 0.07)]
                    : [Color(red: 0.93, green: 0.96, blue: 1.0), Color(red: 0.88, green: 0.925, blue: 0.985)],
                startPoint: .top, endPoint: .bottom)
        case .oled:
            Color.black
        case .custom:
            appearance.customBackground.color
        }
    }

    /// v6.24: подложка ряда фильтров под выбранный фон (без блюра).
    private var filtersBarColor: Color {
        switch appearance.screenBackground {
        case .standard:
            return Self.filtersBarFill(accent: accent)
        case .warm:
            return journalIsDark ? Color(red: 0.12, green: 0.10, blue: 0.085)
                                 : Color(red: 0.97, green: 0.94, blue: 0.89)
        case .cold:
            return journalIsDark ? Color(red: 0.07, green: 0.085, blue: 0.115)
                                 : Color(red: 0.91, green: 0.94, blue: 0.98)
        case .oled:
            return Color.black
        case .custom:
            return appearance.customBackground.color
        }
    }

    // MARK: - Шапка

    private var header: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text("Журнал")
                    .font(.system(size: 20, weight: .bold))
                Spacer(minLength: 4)

                Button {
                    Haptics.tap()
                    tagBody("ui")
                    isLive.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(isLive ? Color.green : Color.secondary)
                            .frame(width: 7, height: 7)
                        Text(isLive ? "Live" : "Пауза")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .foregroundStyle(isLive ? Color.green : Color.secondary)
                    .glassPill(tint: isLive ? .green : .gray, active: isLive)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isLive
                                    ? "Живой режим включён, нажми, чтобы поставить на паузу"
                                    : "Живой режим на паузе, нажми, чтобы включить")

                Button {
                    Haptics.tap()
                    Task { await refreshAll() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(accent)
                .accessibilityLabel("Обновить журнал")
            }
            .padding(.horizontal, 16)

            // Одна кнопка вместо полосы чипов: она открывает список всех
            // устройств, а выбранное устройство видно на самой кнопке.
            HStack(spacing: 6) {
                devicePickerButton
                if let device = selectedDevice {
                    Button {
                        Haptics.tap()
                        tagBody("ui")
                        activeSheet = .device(device)
                    } label: {
                        Image(systemName: "info.circle")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(width: 38, height: 38)
                            .foregroundStyle(accent)
                            .background(accent.opacity(0.14),
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Об устройстве \(device.name)")
                }
            }
            .padding(.horizontal, 16)

            // Поиск общей ленты живёт в шапке, чтобы у журнала был один вход.
            V5SearchField(placeholder: "Домен, устройство или IP",
                          text: Binding(get: { search },
                                        set: { tagBody("ui"); search = $0 }),
                          tint: accent)
                .padding(.horizontal, 16)
        }
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    private var devicePickerButton: some View {
        Button {
            Haptics.tap()
            tagBody("ui")
            activeSheet = .devices
        } label: {
            HStack(spacing: 9) {
                Image(systemName: selectedDevice?.symbol ?? "square.stack.3d.up")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(selectedDevice?.tint ?? accent)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(selectedDevice?.name ?? "Все устройства")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(devicePickerSubtitle)
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background((selectedDevice?.tint ?? accent).opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(selectedDevice == nil
                            ? "Все устройства, выбрать устройство"
                            : "Выбрано устройство \(selectedDevice?.name ?? ""), изменить")
    }

    /// v6.36: кнопка выбора устройства слева от названия в свёрнутой шапке
    /// (когда верхняя панель скрыта кнопкой «Свернуть» — `headerCollapsed`).
    /// Та же форма и цвет, что у кнопки настроек вида справа; открывает тот
    /// же список устройств `V5LogDevicePickerSheet`, что и селектор в шапке.
    private var compactDevicePickerButton: some View {
        Button {
            if appearance.hapticsEnabled { Haptics.tap() }
            tagBody("ui")
            activeSheet = .devices
        } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 11, weight: .bold))
                .frame(width: 28, height: 26)
                .foregroundStyle(selectedDevice?.tint ?? accent)
                .background((selectedDevice?.tint ?? accent).opacity(0.14),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(selectedDevice == nil
                            ? "Все устройства, выбрать устройство"
                            : "Выбрано устройство \(selectedDevice?.name ?? ""), изменить")
    }

    private var devicePickerSubtitle: String {
        if let device = selectedDevice {
            var parts = [device.countLabel]
            if device.blocked > 0 { parts.append("\(device.blocked) блок") }
            parts.append(device.statusText)
            return parts.joined(separator: " · ")
        }
        return "\(feed.rows.count) событий · \(feed.devices.count) устройств"
    }

    /// v6.24: вверху ТОЛЬКО 3 кнопки по центру в одну строку — «Все события»,
    /// «Только блокировки», «Только разрешённые» (равные доли ширины,
    /// `minimumScaleFactor` — правая больше не обрезается). Кнопки
    /// «Все / Сегодня / Вчера / Дата» убраны: дата — отдельная плавающая
    /// кнопка справа под пилюлей «↑ N новых».
    private var filtersRow: some View {
        HStack(spacing: 5) {
            V5LogFilterChip(title: "Все события", icon: "square.stack.3d.up", tint: accent,
                            active: logFilter == .all,
                            haptic: appearance.hapticsEnabled) {
                tagBody("ui")
                logFilter = .all
            }
            V5LogFilterChip(title: "Только блокировки", icon: "hand.raised.fill", tint: .red,
                            active: logFilter == .blocked,
                            haptic: appearance.hapticsEnabled) {
                tagBody("ui")
                logFilter = .blocked
            }
            V5LogFilterChip(title: "Только разрешённые", icon: "checkmark.shield.fill", tint: .green,
                            active: logFilter == .allowed,
                            haptic: appearance.hapticsEnabled) {
                tagBody("ui")
                logFilter = .allowed
            }
        }
        .padding(.vertical, 1)
    }

    private var isCustomDay: Bool {
        if case .day = dateFilter { return true }
        return false
    }

    /// На кнопке «Дата» — «Дата», «Сегодня», «Вчера» или выбранное число («10.12»).
    private var dayChipTitle: String {
        switch dateFilter {
        case .day(let date): return V5LogDayFilter.shortTitle(date)
        case .today: return "Сегодня"
        case .yesterday: return "Вчера"
        case .all: return "Дата"
        }
    }

    // MARK: - День из календаря

    private var dayPickerSheet: some View {
        NavigationStack {
            List {
                Section {
                    dayChoiceRow("Все дни", filter: .all, icon: "square.stack.3d.up")
                    dayChoiceRow("Сегодня", filter: .today, icon: "sun.max")
                    dayChoiceRow("Вчера", filter: .yesterday, icon: "arrow.uturn.backward")
                } header: {
                    Text("Быстрый выбор")
                }

                DatePicker("День журнала",
                           selection: Binding(get: { pickedDay },
                                              set: { tagBody("ui"); pickedDay = $0 }),
                           in: ...Date(), displayedComponents: .date)
                    .datePickerStyle(.graphical)

                Section {
                } footer: {
                    Text("AdGuard Home держит журнал ограниченное время: старые дни могут быть уже вытеснены. За выбранный день журнал догружается с роутера.")
                }
            }
            .navigationTitle("Дата в журнале")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { tagBody("ui"); showDayPicker = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Показать") {
                        tagBody("ui")
                        showDayPicker = false
                        dateFilter = .day(pickedDay)
                    }
                }
            }
        }
        .presentationDetents([.large])
    }

    /// Что подгрузить при смене фильтра даты: журнал дня из AdGuard Home
    /// и, для прошлого дня, журнал NextDNS (у него есть свой фильтр по дню).
    private func applyDayFilter(_ filter: V5LogDayFilter) async {
        if let day = filter.historyDay {
            await client.loadQueryLogDay(day)
        }
        switch filter {
        case .all:
            if nextdns.logDateFilter != .all { await nextdns.setLogDateFilter(.all) }
        case .today:
            if nextdns.logDateFilter != .today { await nextdns.setLogDateFilter(.today) }
        case .yesterday:
            if nextdns.logDateFilter != .yesterday { await nextdns.setLogDateFilter(.yesterday) }
        case .day(let date):
            await nextdns.setLogDateFilter(.day(date))
        }
    }

    private func dayChoiceRow(_ title: String, filter: V5LogDayFilter, icon: String) -> some View {
        Button {
            if appearance.hapticsEnabled { Haptics.tap() }
            tagBody("ui")
            showDayPicker = false
            dateFilter = filter
        } label: {
            HStack {
                Label(title, systemImage: icon)
                Spacer()
                if dateFilter == filter {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(accent)
                }
            }
        }
        .foregroundStyle(.primary)
    }

    private var counterText: String {
        if let day = historyDay {
            if client.isLoadingDayLog {
                return "Догружаю \(V5LogDayFilter.longTitle(day))… \(client.dayLogScanned) записей"
            }
            let total = derived.matchingCount
            return total == 1 ? "1 событие за \(V5LogDayFilter.longTitle(day))" : "\(total) событий за \(V5LogDayFilter.longTitle(day))"
        }
        // v6.14: «9 из 16726» больше не показывается — считаем по текущему
        // виду (выбранное устройство / фильтр / поиск).
        let total = derived.matchingCount
        let shown = rows.count
        if shown < total { return "\(shown) из \(total) событий" }
        return "\(total) событий"
    }

    // MARK: - Строка

    /// v6.8: метка маршрута у домена — «DIRECT» или конкретный узел
    /// («SE #1», «Finland-AWG», «Albania-AWG»). Берётся из пакетного route_map.
    /// v6.35: до route_map — локальная классификация служебных зон:
    /// `TS` для Tailscale (*.ts.net) и `LOCAL` для *.local / PTR /
    /// *.in-addr.arpa / *.ip6.arpa (в route_map они не отправляются).
    private func routeBadgeInfo(for row: V5MergedRow) -> (text: String?, tint: Color) {
        if row.source != "NextDNS" {
            let key = row.routeKey.isEmpty ? routeDomainKey(row.domain) : row.routeKey
            if let kind = V5LogLocalRoute.classify(key: key, qtype: row.qtype) {
                // Свой тумблер капсулы (LOCAL/TS) + общий showRouteCapsule.
                guard V5LogLocalRoute.isShown(kind, in: appearance) else { return (nil, .clear) }
                let label = kind.label
                let tint = appearance.routeColor(for: label) ?? kind.defaultColor
                let display: String
                if appearance.showRouteFlags, let flag = V5LogRouteFlags.flag(for: label) {
                    display = "\(flag) \(label)"
                } else {
                    display = label
                }
                return (display, tint)
            }
        }
        // v6.17: ключ домена для route_map уже предвычислен в строке.
        if row.source != "NextDNS", let match = client.routeMatches[row.routeKey],
           let text = match.shortLabel {
            // v6.24: свой цвет маршрута из редактора вида + флаги стран.
            let baseTint: Color = match.isDirect ? .green : (match.isRejected ? .red : .purple)
            let tint = appearance.routeColor(for: text) ?? baseTint
            let display: String
            if appearance.showRouteFlags, let flag = V5LogRouteFlags.flag(for: text) {
                display = "\(flag) \(text)"
            } else {
                display = text
            }
            return (display, tint)
        }
        return (nil, .clear)
    }

    /// Куда ведёт тумблер паузы устройства из строки журнала.
    private struct PauseTarget {
        var street: StreetClient?
        var mac: String?
        var ip: String?
    }

    private func pauseTarget(_ device: V5JournalDevice) -> PauseTarget? {
        if device.kind == .street, let street = device.street {
            return PauseTarget(street: street, mac: nil, ip: device.ip)
        }
        if device.kind == .home {
            if let street = device.street {
                return PauseTarget(street: street, mac: nil, ip: device.ip)
            }
            let mac = device.router?.mac ?? device.mac ?? ""
            let ip = device.router?.ip ?? device.ip ?? ""
            if !mac.isEmpty || !ip.isEmpty {
                return PauseTarget(street: nil, mac: mac, ip: ip)
            }
        }
        return nil
    }

    /// v6.9: одна общая кнопка «Пауза интернета / Включить интернет» всего
    /// трафика выбранного устройства — справа от его имени в заголовке.
    /// Домашние LAN — `/cgi-bin/devices` `action=internet`, уличные `xray_sr` —
    /// `action=street_pause`.
    /// v6.11: подписи «Пауза интернета» / «Включить интернет» — понятно, что
    /// именно ставится на паузу (интернет устройства, а не запись журнала).
    /// Для «Все устройства» (device == nil), NextDNS и локальных не показывается.
    @ViewBuilder
    private func devicePauseButton(_ dev: V5JournalDevice) -> some View {
        if dev.kind != .nextdns, dev.id != V5JournalFeed.localDeviceID,
           let target = pauseTarget(dev) {
            let working = pausingDeviceID == dev.id
            Button {
                if appearance.hapticsEnabled { Haptics.tap() }
                guard pausingDeviceID == nil else { return }
                // v6.24: перед отключением интернета — подтверждение
                // «Вы точно хотите отключить интернет?»; включение обратно — сразу.
                if dev.paused {
                    performPauseToggle(device: dev, target: target, pause: false)
                } else {
                    tagBody("ui")
                    pendingPauseDevice = dev
                }
            } label: {
                HStack(spacing: 4) {
                    if working {
                        ProgressView().scaleEffect(0.6).frame(width: 12, height: 12)
                    } else {
                        Image(systemName: dev.paused ? "play.circle.fill" : "pause.circle.fill")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    Text(dev.paused ? "Включить интернет" : "Пауза интернета")
                        .font(.system(size: 10.5, weight: .bold))
                        .lineLimit(1)
                }
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(dev.paused ? Color.orange : Color.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background((dev.paused ? Color.orange : Color.secondary).opacity(0.14), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(working)
            .accessibilityLabel(dev.paused
                                ? "Включить интернет для \(dev.name)"
                                : "Поставить на паузу интернет \(dev.name)")
        }
    }

    /// v6.24: само переключение паузы (после подтверждения для отключения).
    private func performPauseToggle(device dev: V5JournalDevice, target: PauseTarget, pause: Bool) {
        guard pausingDeviceID == nil else { return }
        tagBody("ui")
        pausingDeviceID = dev.id
        Task {
            if let street = target.street {
                _ = await tools.setStreetPaused(id: street.id, paused: pause)
                await client.loadStreetClients(silent: true)
            } else {
                _ = await tools.setInternet(mac: target.mac ?? "",
                                            ip: target.ip ?? "",
                                            on: !pause)
                await client.refreshOnlineDevices()
            }
            tagBody("ui")
            pausingDeviceID = nil
        }
    }

    /// Устройство строки: из общего списка, иначе собираем по месту.
    private func device(for row: V5MergedRow) -> V5JournalDevice {
        if let found = feed.devices.first(where: { $0.id == row.deviceID }) {
            return found
        }
        if let ip = row.ip, !ip.isEmpty {
            return V5JournalDevices.home(ip: ip, name: row.device, client: client, tools: tools)
        }
        return V5JournalDevice(id: row.deviceID.isEmpty ? "home|\(row.device)" : row.deviceID,
                                name: row.device,
                                kind: .home,
                                ip: nil,
                                mac: nil,
                                online: true,
                                paused: false)
    }

    // MARK: - Данные

    private func refreshAll() async {
        resetAutoLoad()
        // v6.17: независимые обновления — параллельно.
        let client = self.client
        let tools = self.tools
        let nextdns = self.nextdns
        let day = historyDay
        let needDevices = tools.devices.isEmpty
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await client.refreshQueryLogOnly() }
            if let day { group.addTask { await client.loadQueryLogDay(day) } }
            group.addTask { await nextdns.refreshLogsLive() }
            group.addTask { await client.loadStreetClients(silent: true) }
            group.addTask { await client.refreshOnlineDevices() }
            if needDevices { group.addTask { await tools.loadDevices(silent: true) } }
        }
        tickModel.at = Date()
    }
}

/// v6.19: фаза прокрутки ленты (iOS 18+). `onScrollPhaseChange` есть только
/// с iOS 18, а приложение собирается под iOS 17 — на 17 модификатор просто
/// не вешается, и экран работает как в 6.18.
private struct V5ScrollPhaseObserver: ViewModifier {
    let onChange: (Bool) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollPhaseChange { _, newPhase in
                switch newPhase {
                case .tracking, .interacting, .decelerating:
                    onChange(true)
                case .idle, .animating:
                    onChange(false)
                @unknown default:
                    onChange(false)
                }
            }
        } else {
            content
        }
    }
}

/// v6.24: компактный чип ряда фильтров Журнала — равная доля ширины,
/// плотная подложка без `.ultraThinMaterial`, `minimumScaleFactor` —
/// «Только разрешённые» больше не обрезается справа (IMG_1715).
private struct V5LogFilterChip: View {
    let title: String
    let icon: String
    let tint: Color
    let active: Bool
    var haptic: Bool = true
    let action: () -> Void

    var body: some View {
        Button {
            if haptic { Haptics.tap() }
            action()
        } label: {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.62)
            }
            .foregroundStyle(active ? tint : Color.secondary)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 4)
            .padding(.vertical, 6)
            .background(Capsule().fill((active ? tint : Color.primary).opacity(active ? 0.18 : 0.06)))
            .overlay(
                Capsule().strokeBorder((active ? tint : Color.primary).opacity(active ? 0.5 : 0.08), lineWidth: 0.7)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

/// v6.16: сама лента Журнала в `List`, вынесенная в дочернюю `Equatable`-вьюху.
/// Получает только готовые данные (`sections`, строки счётчика, снимок низа)
/// и замыкания действий. Фоновый тик `AGHClient` (каждые 2 с) пересчитывает
/// `LogV5View.body`, но если `sections` и подписи не изменились, `==`
/// останавливает пересборку списка — строки и `V5LogRowContent` не
/// пересобираются. Время последнего опроса живёт в `V5LogTickModel` и
/// обновляет только маленькую строку счётчика.
private struct V5LogFeedList: View, Equatable {
    let sections: [V5LogDaySection]
    let counterText: String
    let sourceSummary: String
    let isLive: Bool
    let emptyText: String
    let canResetDevice: Bool
    let loadMore: V5LogLoadMoreModel
    let accent: Color
    /// v6.26: вид Журнала — для шапки дня и капсул в SwiftUI-ленте.
    let appearance: V5LogAppearance
    let tick: V5LogTickModel
    let badgeSignature: String
    let badgeFor: (V5MergedRow) -> (text: String?, tint: Color)

    let onShowAll: () -> Void
    let onRowTap: (V5MergedRow) -> Void
    let onBlock: (V5MergedRow) -> Void
    let onAllow: (V5MergedRow) -> Void
    let onAllowTemp: (V5MergedRow) -> Void
    let onWhy: (V5MergedRow) -> Void
    let onRoute: (V5MergedRow) -> Void
    let onDevice: (V5MergedRow) -> Void
    let onLoadMore: () -> Void
    let onAutoLoad: () -> Void
    let onTopVisible: () -> Void
    let onTopHidden: () -> Void
    /// v6.19: идёт ли сейчас прокрутка (`onScrollPhaseChange`, iOS 18+).
    let onScrollPhaseChange: (Bool) -> Void

    static func == (lhs: V5LogFeedList, rhs: V5LogFeedList) -> Bool {
        lhs.sections == rhs.sections
            && lhs.counterText == rhs.counterText
            && lhs.sourceSummary == rhs.sourceSummary
            && lhs.isLive == rhs.isLive
            && lhs.emptyText == rhs.emptyText
            && lhs.canResetDevice == rhs.canResetDevice
            && lhs.loadMore == rhs.loadMore
            && lhs.accent == rhs.accent
            && lhs.appearance == rhs.appearance
            && lhs.badgeSignature == rhs.badgeSignature
    }

    var body: some View {
        List {
            Section {
                V5LogCounterRow(counterText: counterText,
                                sourceSummary: sourceSummary,
                                isLive: isLive,
                                tick: tick)
                    // 6.1: якорь для повторного тапа по вкладке «Журнал».
                    .id(LogV5View.topAnchorID)
                    // v6.17: единственный признак «пользователь наверху» —
                    // срабатывает ровно при уходе с верха и возврате наверх.
                    .onAppear { onTopVisible() }
                    .onDisappear { onTopHidden() }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 4, trailing: 16))

                if sections.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: emptyText)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        if canResetDevice {
                            Button(action: onShowAll) {
                                Text("Показать все устройства")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(accent)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .listRowBackground(Color.clear)
                }
            }

            // v6.16: день = Section: заголовок-разделитель дня и его строки,
            // один тип строки в ForEach (без switch по .day/.row).
            ForEach(sections) { section in
                Section {
                    ForEach(section.rows) { row in
                        rowCell(row)
                            .contentShape(Rectangle())
                            // v6.16: плотный адаптивный фон ячейки без материала и
                            // полупрозрачного смешивания — 120 Гц при прокрутке.
                            .listRowBackground(Color(uiColor: .secondarySystemGroupedBackground))
                            .onTapGesture { onRowTap(row) }
                            .swipeActions(edge: .trailing) {
                                if row.blocked {
                                    Button("Разрешить") { onAllow(row) }
                                        .tint(.green)
                                } else {
                                    Button("Блок") { onBlock(row) }
                                        .tint(.red)
                                }
                            }
                            .contextMenu {
                                Button {
                                    UIPasteboard.general.string = row.domain
                                    Haptics.success()
                                } label: {
                                    Label("Скопировать домен", systemImage: "doc.on.doc")
                                }
                                Button {
                                    onBlock(row)
                                } label: {
                                    Label("В чёрный список", systemImage: "hand.raised.fill")
                                }
                                Button {
                                    onAllow(row)
                                } label: {
                                    Label("В белый список", systemImage: "checkmark.shield.fill")
                                }
                                Button {
                                    onAllowTemp(row)
                                } label: {
                                    Label("Разрешить на 15 минут", systemImage: "clock.badge.checkmark")
                                }
                                Button {
                                    onWhy(row)
                                } label: {
                                    Label("Почему так?", systemImage: "questionmark.circle")
                                }
                                Button {
                                    onRoute(row)
                                } label: {
                                    Label("Маршрут в 1 тап", systemImage: "arrow.triangle.branch")
                                }
                            }
                    }
                } header: {
                    if let day = section.day {
                        daySeparator(day)
                    }
                }
            }

            if !loadMore.isEmpty {
                Section {
                    if loadMore.deviceDone {
                        // v6.15: история устройства исчерпана — честная
                        // подпись без кнопки и без маячка автодогрузки.
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle")
                                .font(.system(size: 12, weight: .semibold))
                            Text("Вся история загружена")
                                .font(.system(size: 12, weight: .semibold))
                            Spacer(minLength: 0)
                            if let caption = loadMore.caption {
                                Text(verbatim: caption)
                                    .font(.system(size: 10).monospacedDigit())
                            }
                        }
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    } else {
                        // Маячок автодогрузки: пока он на экране (прокрутка
                        // дошла до низа заполненного списка), история
                        // подтягивается сама — строго по одной странице.
                        // v6.16: единственный `.onAppear` ленты — здесь; на
                        // строках его нет (WWDC26 #321: prefetch iOS 27).
                        Color.clear
                            .frame(height: 1)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets())
                            .listRowSeparator(.hidden)
                            .id("auto-load-\(loadMore.pageTick)")
                            .onAppear { onAutoLoad() }

                        if loadMore.isLoading {
                            // v6.17: вместо постоянной кнопки «Показать ещё 500» —
                            // компактный индикатор, пока идёт страница.
                            HStack(spacing: 6) {
                                ProgressView()
                                    .scaleEffect(0.6)
                                    .frame(width: 14, height: 14)
                                Text("Подгружаю историю…")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 0)
                                if let caption = loadMore.caption {
                                    Text(verbatim: caption)
                                        .font(.system(size: 10).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                        } else if loadMore.failed {
                            // Кнопка «Повторить» — только когда страница не пришла
                            // или не добавила ни одной строки.
                            Button(action: onLoadMore) {
                                HStack(spacing: 6) {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 12, weight: .semibold))
                                    Text("Повторить")
                                        .font(.system(size: 12, weight: .semibold))
                                    Spacer(minLength: 0)
                                    if let caption = loadMore.caption {
                                        Text(verbatim: caption)
                                            .font(.system(size: 10).monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .foregroundStyle(accent)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(loadMore.disabled)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                        } else if loadMore.manual {
                            // v6.26: страница пришла, но новых строк этого
                            // устройства в ней не было — это не ошибка,
                            // а честная кнопка «Загрузить ещё».
                            Button(action: onLoadMore) {
                                HStack(spacing: 6) {
                                    Image(systemName: "arrow.down.circle")
                                        .font(.system(size: 12, weight: .semibold))
                                    Text("Загрузить ещё")
                                        .font(.system(size: 12, weight: .semibold))
                                    Spacer(minLength: 0)
                                    if let caption = loadMore.caption {
                                        Text(verbatim: caption)
                                            .font(.system(size: 10).monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .foregroundStyle(accent)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(loadMore.disabled)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                        }
                    }
                }
            }
        }
        .modifier(V5ScrollPhaseObserver(onChange: onScrollPhaseChange))
    }

    /// v6.14–6.16: строка ленты. Вёрстка в `V5LogRowContent` (Equatable) —
    /// живой тик и метки маршрута не перерисовывают строки без изменений.
    private func rowCell(_ row: V5MergedRow) -> some View {
        let badge = badgeFor(row)
        return V5LogRowContent(row: row, accent: accent, appearance: appearance,
                               badgeText: badge.text, badgeTint: badge.tint) {
            Haptics.tap()
            onDevice(row)
        }
        .equatable()
    }

    /// 6.13: разделитель дня — тонкие линии и дата по центру.
    /// v6.26: вид шапки дня из редактора (`dayHeader*`): по центру/слева,
    /// размер 12–17 pt, жирность, цвет (основной `.label` по умолчанию),
    /// тонкие линии по бокам (тумблер).
    private func daySeparator(_ day: Date) -> some View {
        let centered = appearance.dayHeaderAlignment == .center
        let showLines = appearance.dayHeaderSideLines && centered
        let text = V5LogDayTitle.title(for: day)
            + dayCountSuffix(for: day)
        let label = Text(verbatim: text)
            .font(.system(size: CGFloat(appearance.dayHeaderFontSize),
                          weight: appearance.dayHeaderFontWeight))
            .foregroundStyle(appearance.dayHeaderTextColor)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
        return HStack(spacing: 8) {
            if showLines {
                Rectangle()
                    .fill(Color.primary.opacity(0.14))
                    .frame(height: 0.7)
                    .frame(maxWidth: .infinity)
            }
            label
            if showLines {
                Rectangle()
                    .fill(Color.primary.opacity(0.14))
                    .frame(height: 0.7)
                    .frame(maxWidth: .infinity)
            }
            if !centered {
                Spacer(minLength: 0)
            }
        }
        .padding(.vertical, 4)
        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 2, trailing: 16))
        .listRowSeparator(.hidden)
        .textCase(nil)
    }

    /// v6.26: « · 25 запр. · 2 блок.» в шапке дня, если включён счётчик.
    private func dayCountSuffix(for day: Date) -> String {
        guard appearance.showDayCounts else { return "" }
        let rows = sections.first { s in
            guard let d = s.day else { return false }
            return Calendar.current.isDate(d, inSameDayAs: day)
        }?.rows ?? []
        let total = rows.count
        let blocked = rows.filter { $0.blocked }.count
        var out = " · \(total) запр."
        if blocked > 0 { out += " · \(blocked) блок." }
        return out
    }
}

/// v6.16: строка-счётчик ленты. Время последнего опроса читается из
/// `V5LogTickModel` — обновляется только эта строка, а не весь список.
private struct V5LogCounterRow: View {
    let counterText: String
    let sourceSummary: String
    let isLive: Bool
    @ObservedObject var tick: V5LogTickModel

    var body: some View {
        HStack(spacing: 6) {
            PulseDot(color: isLive ? .green : .secondary, size: 6)
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: counterText)
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if isLive, let lastTick = tick.at {
                    Text(verbatim: "обновлено \(ToolFormat.time(lastTick))")
                        .font(.system(size: 8.5).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 4)
            Text(verbatim: sourceSummary)
                .font(.system(size: 9).monospacedDigit())
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
    }
}

/// v6.14: одна строка ленты Журнала — отдельная лёгкая вьюха с `Equatable`.
/// При живом тике и приходе меток маршрута SwiftUI перерисовывает только
/// те строки, у которых реально изменились данные или метка.
private struct V5LogRowContent: View, Equatable {
    let row: V5MergedRow
    let accent: Color
    /// v6.26: вид Журнала — тумблеры и цвета фона капсул.
    let appearance: V5LogAppearance
    let badgeText: String?
    let badgeTint: Color
    let onDevice: () -> Void

    static func == (lhs: V5LogRowContent, rhs: V5LogRowContent) -> Bool {
        lhs.row == rhs.row && lhs.accent == rhs.accent
            && lhs.appearance == rhs.appearance
            && lhs.badgeText == rhs.badgeText && lhs.badgeTint == rhs.badgeTint
    }

    private func sourceTint(_ source: String) -> Color {
        switch source {
        case "NextDNS": return .blue
        case "С улицы": return .teal
        default: return accent
        }
    }

    /// v6.16: плотный оттенок плашки (цвет, заранее смешанный с фоном строки),
    /// вместо `.opacity(0.14)` — на каждой ячейке `List` только один
    /// непрозрачный слой, без полупрозрачного смешивания на GPU.
    private static func badgeFill(_ tint: Color, fraction: CGFloat = 0.14) -> Color {
        let top = UIColor(tint)
        return Color(uiColor: UIColor { traits in
            let base = UIColor.secondarySystemGroupedBackground.resolvedColor(with: traits)
            let color = top.resolvedColor(with: traits)
            var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
            var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
            guard color.getRed(&r1, green: &g1, blue: &b1, alpha: &a1),
                  base.getRed(&r2, green: &g2, blue: &b2, alpha: &a2) else { return base }
            return UIColor(red: r1 * fraction + r2 * (1 - fraction),
                           green: g1 * fraction + g2 * (1 - fraction),
                           blue: b1 * fraction + b2 * (1 - fraction),
                           alpha: 1)
        })
    }

    var body: some View {
        HStack(spacing: 9) {
            DomainIconView(domain: row.domain, size: 24)
                .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(verbatim: row.domain)
                        .font(.system(size: 13, weight: row.blocked ? .semibold : .regular))
                        .foregroundStyle(row.blocked ? Color.red : Color.primary)
                        .lineLimit(1)
                }
                HStack(spacing: 5) {
                    if appearance.showSourceCapsule {
                        Text(verbatim: row.source)
                            .font(.system(size: 8.5, weight: .bold))
                            .lineLimit(1)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .foregroundStyle(sourceTint(row.source))
                            .background(Color(uiColor: appearance.capsuleFillColor(
                                tint: UIColor(sourceTint(row.source)),
                                group: appearance.sourceCapsuleColor)), in: Capsule())
                    }
                    if appearance.showDeviceCapsule {
                        deviceButton
                    }
                    // v6.9: метка маршрута (узел прокси / DIRECT / REJECT)
                    // в нижней строке после источника и имени устройства.
                    if appearance.showRouteCapsule, let text = badgeText {
                        Text(verbatim: text)
                            .font(.system(size: 8, weight: .bold))
                            .lineLimit(1)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .foregroundStyle(badgeTint)
                            .background(Color(uiColor: appearance.capsuleFillColor(
                                tint: UIColor(badgeTint),
                                group: appearance.routeCapsuleColor)), in: Capsule())
                    }
                }
                if let rule = row.rule, !rule.isEmpty {
                    // Подсветка виновника: какой список и какое правило закрыли домен.
                    HStack(spacing: 3) {
                        Image(systemName: "hand.raised.fill")
                            .font(.system(size: 7.5, weight: .bold))
                        Text(verbatim: rule)
                            .font(.system(size: 9))
                            .lineLimit(1)
                    }
                    .foregroundStyle(Color.red)
                }
            }

            Spacer(minLength: 4)

            VStack(alignment: .trailing, spacing: 2) {
                Text(verbatim: row.timeWithDate)
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                // v5.3.1: сначала тип записи, пинг — у самого правого края.
                HStack(spacing: 3) {
                    if let detail = row.detailText {
                        Text(verbatim: detail)
                            .font(.system(size: 8.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    if let latency = row.elapsedLabel {
                        if row.detailText != nil {
                            Text("·")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(.quaternary)
                        }
                        Text(verbatim: latency)
                            .font(.system(size: 8.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(row.elapsedTint)
                            .lineLimit(1)
                    }
                    // v6.26: склеенная с DNS-строкой TCP-подпись «:443».
                    if let port = row.mergedPort {
                        if row.detailText != nil || row.elapsedLabel != nil {
                            Text("·")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(.quaternary)
                        }
                        Text(verbatim: port)
                            .font(.system(size: 8.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
            }
        }
        // v6.16: предсказуемая минимальная высота строки — иконка и бейдж
        // маршрута не меняют геометрию ячейки при прокрутке.
        .frame(minHeight: 34, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// Имя устройства в строке — кнопка: тап открывает карточку устройства,
    /// а не карточку запроса.
    private var deviceButton: some View {
        Button(action: onDevice) {
            HStack(spacing: 2) {
                Text(verbatim: row.device)
                    .font(.system(size: 10))
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 7, weight: .bold))
            }
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Устройство \(row.device), открыть карточку")
    }
}

/// Обёртка для домена: осталась адресом для листов «Почему так?».
struct V5WhyDomain: Identifiable {
    let domain: String
    var id: String { domain }
}

// MARK: - Детали строки из единой ленты

struct V5LogDetailSheet: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    let row: V5MergedRow

    /// v5.3.2: замер выходного IP идёт своим ходом — кнопка «обновить» и надпись
    /// «обновляется…» должны быть живыми, поэтому состояние здесь.
    @State private var routeRefreshing = false

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }
    private var tracker: TrackerInfo? { TrackerLookup.find(row.domain) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    headCard
                    if row.source != "NextDNS" {
                        routeCard
                    }
                    detailsCard
                    if !row.mergedDnsDetails.isEmpty {
                        mergedDnsCard
                    }
                    if !row.answers.isEmpty {
                        answersCard
                    }
                    if let tracker {
                        trackerCard(tracker)
                    }
                    actionsCard
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, 24)
            }
            .auroraNavigationBackground(accent: accent)
            .navigationTitle("Запрос")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task {
            // Маршрут и настоящий выходной IP — только у домашних запросов
            // и «с улицы»: у NextDNS трафик идёт мимо OpenClash.
            guard row.source != "NextDNS" else { return }
            await client.loadRouteMap(for: row.domain)
        }
    }

    // MARK: - Маршрут и выходной IP

    private var route: RouteMatch? { client.routeMatch(for: row.domain) }

    /// «DIRECT · МТС» или «YouTube → Albania-AWG» и адрес, с которого этот
    /// узел сейчас выходит в интернет. Строка одна на все экраны журнала.
    private var routeCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ToolSectionHeader(title: "Маршрут и выход", icon: "arrow.triangle.branch",
                                  tint: .purple)
                Spacer(minLength: 4)
                Button {
                    Haptics.tap()
                    Task {
                        routeRefreshing = true
                        await client.loadRouteMap(for: row.domain, force: true)
                        routeRefreshing = false
                    }
                } label: {
                    Image(systemName: routeRefreshing ? "arrow.triangle.2.circlepath" : "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .disabled(routeRefreshing)
                .accessibilityLabel("Обновить маршрут и выходной IP")
            }
            if let route {
                InfoRow(name: "Маршрут", value: route.routeTitle, tint: route.isRejected ? .red : (route.isDirect ? .green : .primary), mono: true)
                if !route.isRejected {
                    InfoRow(name: "Выходной IP", value: exitText(route), tint: route.exitIP == nil ? .secondary : .primary, mono: true)
                }
                if let chain = route.chainTitle {
                    InfoRow(name: "Цепочка", value: chain, tint: .secondary, mono: true)
                }
                if let rule = route.rule, !rule.isEmpty {
                    InfoRow(name: "Правило", value: rule, tint: .secondary, mono: true)
                }
            } else {
                InfoRow(name: "Маршрут", value: "Запрашиваю…", tint: .secondary)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: .purple, padding: 0)
    }

    private func exitText(_ route: RouteMatch) -> String {
        if let ip = route.exitIP, !ip.isEmpty { return ip }
        return routeRefreshing ? "обновляется…" : "—"
    }

    // MARK: - Шапка

    private var headCard: some View {
        V5RequestHeadCard(domain: row.domain,
                          source: row.source,
                          stamp: row.stamp ?? row.time,
                          blocked: row.blocked,
                          rule: row.rule)
    }

    // MARK: - Детали

    /// Полная карточка, а не только домен и время: тип запроса, протокол,
    /// задержка, upstream, кэш и правило — то же, что показывает журнал Flint 4.
    private var detailsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "Детали ответа", icon: "doc.text.magnifyingglass", tint: accent)
            InfoRow(name: "Устройство", value: row.device)
            if let ip = row.ip, !ip.isEmpty {
                InfoRow(name: "IP", value: ip, mono: true)
            }
            InfoRow(name: "Источник", value: row.source)
            if let connection = row.connection {
                InfoRow(name: "Соединение", value: connection, mono: true)
            }
            // v6.26: склейка DNS + TCP :443 — второе соединение сохранено здесь.
            if let merged = row.mergedConnection, !merged.isEmpty {
                InfoRow(name: "Соединение (склеено)", value: merged, mono: true)
            }
            if let qtype = row.mergedTypesLabel ?? row.qtype, !qtype.isEmpty {
                InfoRow(name: "Тип записи", value: qtype, mono: true)
            }
            if let proto = row.proto, !proto.isEmpty {
                InfoRow(name: "Протокол", value: proto)
            }
            if let elapsed = elapsedText {
                InfoRow(name: "Ответ за", value: elapsed, tint: row.elapsedTint, mono: true)
            }
            if let upstream = row.upstream, !upstream.isEmpty {
                InfoRow(name: "Upstream", value: upstream, mono: true)
            }
            if let cached = row.cached {
                InfoRow(name: "Из кэша", value: cached ? "да" : "нет",
                        tint: cached ? .green : .secondary)
            }
            InfoRow(name: "Время", value: row.stamp ?? row.time)
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private var elapsedText: String? {
        guard let raw = row.elapsed?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else {
            return nil
        }
        guard let value = row.elapsedValue else { return raw }
        return V5MergedRow.formatElapsed(value)
    }

    // MARK: - Склеенные записи (v6.27)

    /// Каждая запись пачки `A + HTTPS (+ AAAA)` отдельно: тип, пинг, статус,
    /// ответы и время. Пишет строки — максимальный пинг пачки.
    private var mergedDnsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ToolSectionHeader(title: "Склеенные записи", icon: "link", tint: .indigo)
                Spacer(minLength: 4)
                Text(verbatim: "\(row.mergedDnsDetails.count)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Text("Показаны одной строкой в ленте; на строке — максимальный пинг из них.")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(Array(row.mergedDnsDetails.enumerated()), id: \.element.id) { index, rec in
                if index > 0 {
                    Divider().opacity(0.25)
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(verbatim: rec.type)
                            .font(.system(size: 8.5, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .foregroundStyle(.indigo)
                            .background(Color.indigo.opacity(0.14), in: Capsule())
                        if let ping = rec.elapsedLabel {
                            Text(verbatim: ping)
                                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                                .foregroundStyle(rec.elapsedValue.map(Self.elapsedTint) ?? .secondary)
                        }
                        Text(rec.blocked ? "Заблокирован" : "Разрешён")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(rec.blocked ? Color.red : Color.green)
                        Spacer(minLength: 4)
                        Text(verbatim: rec.time)
                            .font(.system(size: 9.5).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if let rule = rec.rule, !rule.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "hand.raised.fill")
                                .font(.system(size: 8, weight: .bold))
                            Text(verbatim: rule)
                                .font(.system(size: 9.5))
                                .lineLimit(2)
                        }
                        .foregroundStyle(.red.opacity(0.9))
                    }
                    ForEach(rec.answers) { answer in
                        HStack(spacing: 6) {
                            Text(verbatim: answer.type)
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(.blue)
                            Text(verbatim: answer.value)
                                .font(.system(size: 11, design: .monospaced))
                                .lineLimit(1)
                                .textSelection(.enabled)
                            Spacer(minLength: 4)
                            if let ttl = answer.ttl {
                                Text(verbatim: "ttl \(ttl)")
                                    .font(.system(size: 9).monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                    if rec.answers.isEmpty {
                        Text("Ответа нет")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: .indigo, padding: 0)
    }

    private static func elapsedTint(_ value: Double) -> Color {
        if value < 1 { return .secondary }
        if value < 50 { return .green }
        if value < 150 { return .orange }
        return .red
    }

    // MARK: - Ответы DNS

    private var answersCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                ToolSectionHeader(title: "Ответы", icon: "arrow.left.arrow.right", tint: .blue)
                Spacer(minLength: 4)
                Text(verbatim: "\(row.answers.count)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ForEach(row.answers) { answer in
                HStack(spacing: 6) {
                    Text(verbatim: answer.type)
                        .font(.system(size: 8.5, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .foregroundStyle(.blue)
                        .background(Color.blue.opacity(0.14), in: Capsule())
                    Text(verbatim: answer.value)
                        .font(.system(size: 11, design: .monospaced))
                        .lineLimit(1)
                        .textSelection(.enabled)
                    Spacer(minLength: 4)
                    if let ttl = answer.ttl {
                        Text(verbatim: "ttl \(ttl)")
                            .font(.system(size: 9).monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.vertical, 1)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: .blue, padding: 0)
    }

    // MARK: - Трекер

    private func trackerCard(_ info: TrackerInfo) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "Известный трекер", icon: "eye.trianglebadge.exclamationmark", tint: .orange)
            InfoRow(name: "Имя", value: info.name)
            InfoRow(name: "Категория", value: info.category, tint: .orange)
            InfoRow(name: "Источник", value: info.source)
        }
        .padding(12)
        .glassCard(corner: 18, tint: .orange, padding: 0)
    }

    // MARK: - Действия

    private var actionsCard: some View {
        VStack(spacing: 0) {
            V5RequestActionRow(icon: "hand.raised.fill", tint: .red,
                               title: "Заблокировать домен",
                               subtitle: "Правило в пользовательские правила AGH") {
                Haptics.warning()
                Task { await client.toggleBlockDomain(row.domain, block: true) }
                dismiss()
            }
            Divider().opacity(0.28).padding(.leading, 40)
            V5RequestActionRow(icon: "checkmark.shield.fill", tint: .green,
                               title: "Разрешить домен",
                               subtitle: "Белый список для всей домашней сети") {
                Haptics.select()
                Task { await client.toggleBlockDomain(row.domain, block: false) }
                dismiss()
            }
            if row.blocked {
                Divider().opacity(0.28).padding(.leading, 40)
                V5RequestActionRow(icon: "clock.badge.checkmark", tint: .orange,
                                   title: "Разрешить на 15 минут",
                                   subtitle: "Снимется само, домен вернётся в блок") {
                    Haptics.select()
                    Task { _ = await client.allowTemporarily(row.domain, minutes: 15) }
                    dismiss()
                }
            }
        }
        .glassCard(corner: 18, tint: accent, padding: 4)
    }
}

// MARK: - Общие карточки запроса (Flint 4 · Все · С улицы · устройство)

/// Верхняя плашка карточки запроса: иконка домена, домен, источник и время,
/// статус-пилюля и правило-виновник. Одна на все экраны — чтобы карточка
/// «С улицы» совпадала с Flint 4 в точности (эталон Fibeo, 11-12).
struct V5RequestHeadCard: View {
    let domain: String
    let source: String
    let stamp: String
    let blocked: Bool
    var rule: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 9) {
                DomainIconView(domain: domain, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: domain)
                        .font(.system(size: 13.5, weight: .bold, design: .monospaced))
                        .lineLimit(2)
                    Text(verbatim: "\(source) · \(stamp)")
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(blocked ? "Заблокирован" : "Разрешён")
                    .font(.system(size: 9.5, weight: .bold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .foregroundStyle(blocked ? Color.red : Color.green)
                    .background((blocked ? Color.red : Color.green).opacity(0.14),
                                in: Capsule())
            }

            if let rule, !rule.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "hand.raised.fill")
                        .font(.system(size: 8, weight: .bold))
                    Text(verbatim: rule)
                        .font(.system(size: 9.5))
                        .lineLimit(2)
                }
                .foregroundStyle(.red.opacity(0.9))
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: blocked ? .red : .green, padding: 0)
    }
}

/// Строка действия карточки: иконка в цветном квадрате, название и подпись.
struct V5RequestActionRow: View {
    let icon: String
    let tint: Color
    let title: String
    let subtitle: String
    var trailing: String? = nil
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(tint.opacity(0.14))
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(tint)
                }
                .frame(width: 29, height: 29)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(verbatim: subtitle)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if let trailing, !trailing.isEmpty {
                    Text(verbatim: trailing)
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

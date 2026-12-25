import SwiftUI
import UIKit
import Combine

// MARK: - v6.20–6.24: лента Журнала на чистом UIKit (NetNewsWire 7-подход)
//
// `UICollectionView` + `UICollectionViewCompositionalLayout.list(using:)` +
// `UICollectionViewDiffableDataSource` + `UICollectionViewDataSourcePrefetching`.
// Никакого SwiftUI в ячейках и `reloadData`: обновления меток маршрута —
// `reconfigureItems` с `animatingDifferences: false`. Старый SwiftUI
// `V5LogFeedList` остаётся под флагом `v5_log_uikit_feed` для отката.
// v6.22: дизайн iOS 27 — секция дня = мягкая скруглённая карточка
// (`V5LogDayCardView` decoration, cornerCurve .continuous, radius 21, контур
// 0.5 pt) с боковыми полями 16 pt, шапка дня — чистый заголовок слева.
// v6.24: живой вид из `V5LogAppearance` — перекраска видимых ячеек через
// `reconfigureItems` + `reconfigureSections` (шапки дней), без `reloadData`;
// жёсткая привязка к верхнему видимому элементу при любом изменении снимка,
// пока пользователь не наверху (лента больше не сдвигается от новых запросов,
// автодогрузки и тика Live); подсветка свежих строк после тапа по «↑ N новых».

enum V5LogSectionKind: Hashable {
    case top
    case day(String)
    case footer
}

enum V5LogItemID: Hashable {
    case counter
    case empty
    case row(String, Int)
    /// v6.28: маячок автодогрузки с постоянным id — больше не пересоздаётся
    /// на каждой странице (`pageTick` убран из structuralToken).
    case sentinel
    /// v6.28: единая ячейка низа ленты — статус (.idle / .loading / .retry /
    /// .more / .done) меняется через reconfigureItems, без структурной перестройки.
    case footer
}

struct V5LogCollectionView: UIViewRepresentable {
    /// Дешёвая подпись содержимого ленты (новый снимок производных данных).
    let token: String
    let sections: [V5LogDaySection]
    /// v6.32: всего строк до фильтра/лимита — для шапки отчёта монитора.
    let totalRows: Int
    let counterText: String
    let sourceSummary: String
    let isLive: Bool
    let emptyText: String
    let canResetDevice: Bool
    let loadMore: V5LogLoadMoreModel
    /// v6.35: контроллер состояния loadMore (флаги страницы/лимит показа).
    /// Его изменения приходят прямо в координатор (`onStateChange`) — без
    /// пересборки тяжёлого `LogV5View.body`.
    let pager: V5LogLoadMoreController
    let accent: Color
    let tick: V5LogTickModel
    let badgeSignature: String
    let badgeFor: (V5MergedRow) -> (text: String?, tint: Color)
    let scrollToTopToken: Int
    let scrollToTopAnimated: Bool
    /// v6.24: настройки вида Журнала (текущая тема уже выбрана по colorScheme).
    let appearance: V5LogAppearance
    /// Лёгкий токен смены вида («ревизия стора | тема»).
    let appearanceToken: String
    /// Толчок подсветки новых строк после тапа по «↑ N новых».
    let highlightToken: Int
    /// v6.30: номер явного действия пользователя (фильтр/устройство/поиск/
    /// «Повторить»/pull-to-refresh) — такие обновления применяются мгновенно,
    /// без паузы оседания после прокрутки (v6.32: 500 мс).
    let actionToken: Int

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
    let onScrollPhaseChange: (Bool) -> Void
    let onRefresh: () async -> Void
    let onPrefetchRoutes: ([String]) -> Void
    /// v6.34: видимые на экране строки — в начало очереди route_map.
    let onPrioritizeRoutes: ([String]) -> Void

    func makeCoordinator() -> V5LogFeedCoordinator {
        V5LogFeedCoordinator()
    }

    func makeUIView(context: Context) -> UICollectionView {
        context.coordinator.makeCollectionView(props: self)
    }

    func updateUIView(_ uiView: UICollectionView, context: Context) {
        context.coordinator.update(props: self)
    }
}

@MainActor
final class V5LogFeedCoordinator: NSObject, UICollectionViewDelegate, UICollectionViewDataSourcePrefetching {
    private(set) var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<V5LogSectionKind, V5LogItemID>!
    private var snapshot = NSDiffableDataSourceSnapshot<V5LogSectionKind, V5LogItemID>()

    private var props: V5LogCollectionView?
    private var rowMap: [V5LogItemID: V5MergedRow] = [:]
    /// v6.34: порядковый номер строки в ленте (для раннего loadMore: сколько
    /// строк осталось до конца) и всего строк в снимке.
    private var rowOrdinals: [V5LogItemID: Int] = [:]
    private var rowItemTotal = 0
    private var currentItemSet = Set<V5LogItemID>()
    /// Последняя строка каждой секции дня — у неё скрыт hairline-разделитель.
    private var lastRowItems = Set<V5LogItemID>()
    private var sectionKinds: [V5LogSectionKind] = []
    private var dayBaseTitles: [String: String] = [:]
    private var dayCounts: [String: (total: Int, blocked: Int)] = [:]

    private var lastStructural = ""
    // v6.30: вместо пересборки строковых токенов — прямые поля для сравнения.
    private var lastCounterText = ""
    private var lastSourceSummary = ""
    private var lastIsLive = false
    private var lastEmptyText = ""
    private var lastCanResetDevice = false
    private var lastFooterModel = V5LogLoadMoreModel()
    private var lastBadgeSignature = ""
    private var lastAccent: Color?
    private var lastScrollToken = 0
    private var lastAppearanceToken = ""
    private var lastHighlightToken = 0
    private var lastActionToken = 0
    private var lastPageTick = 0
    /// v6.35: актуальная модель низа ленты — из `props` или напрямую из
    /// контроллера `pager` (без пересборки `body`).
    private var currentLoadMore = V5LogLoadMoreModel()
    /// v6.35: контроллер loadMore, чьи изменения слушаем.
    private weak var loadMoreController: V5LogLoadMoreController?
    /// v6.35: новая страница пришла во время прокрутки — проверить низ
    /// ленты после оседания (а не дёргать `scheduleAutoLoad` в скролле).
    private var autoLoadAfterScroll = false
    /// v6.29: дешёвая подпись последних применённых props — если ключевые
    /// поля не изменились, `update` выходит мгновенно.
    private var lastUpdateSignature = ""

    /// v6.28: во время прокрутки пришедшие props и структурные снимки
    /// копятся и применяются после остановки (без рывка «подтыкается»).
    private var pendingProps = false
    /// v6.30: отложенное на 500 мс после остановки прокрутки применение
    /// (v6.32: поднято с 300 мс, чтобы applySnapshot не бил между короткими
    /// паузами пальца).
    private var scrollSettlePending = false
    private var settleWorkItem: DispatchWorkItem?
    /// v6.28: готовая палитра ячеек — пересобирается только при смене вида/темы.
    private var palette = V5LogResolvedPalette(appearance: .defaultAppearance(forDark: false))
    /// v6.28: кэш разобранных меток маршрута (строка → текст + UIColor)
    /// на время одной подписи `badgeSignature`.
    private var badgeCache: [String: (text: String?, tint: UIColor?)] = [:]
    private var accentUIColor: UIColor = .systemGreen

    private var currentAppearance = V5LogAppearance.defaultAppearance(forDark: false)
    private var layoutMetrics = V5LogLayoutMetrics()

    private var atTop = true
    private var isScrolling = false
    /// v6.34: заслонка раннего автозапроса loadMore (≤ 15 строк до конца):
    /// град вызовов willDisplay/prefetch на одном кадре — один запрос.
    private var lastAutoLoadAsk: CFAbsoluteTime = 0
    /// v6.34: сколько строк до конца ленты считается «пора догружать».
    private let autoLoadAheadRows = 15
    private weak var counterCell: V5LogCounterCell?
    private var tickModel: V5LogTickModel?
    private var tickCancellable: AnyCancellable?

    // v6.24: подсветка свежих строк.
    // v6.25: автоскрытие шапки при скролле убрано — шапка теперь ручная
    // (кнопка «Свернуть / Показать» в плавающем стеке).
    private var highlightArmed = false
    private var highlightedItems = Set<V5LogItemID>()
    private var highlightTask: Task<Void, Never>?

    // MARK: Регистрации ячеек (создаются один раз)

    private lazy var entryRegistration = UICollectionView.CellRegistration<V5LogEntryCell, V5LogItemID> { [weak self] cell, _, item in
        self?.configureEntry(cell: cell, item: item)
    }

    private lazy var counterRegistration = UICollectionView.CellRegistration<V5LogCounterCell, V5LogItemID> { [weak self] cell, _, item in
        self?.configureCounter(cell: cell, item: item)
    }

    private lazy var emptyRegistration = UICollectionView.CellRegistration<V5LogEmptyCell, V5LogItemID> { [weak self] cell, _, item in
        self?.configureEmpty(cell: cell, item: item)
    }

    private lazy var footerRegistration = UICollectionView.CellRegistration<V5LogFooterCell, V5LogItemID> { [weak self] cell, _, item in
        self?.configureFooter(cell: cell, item: item)
    }

    private lazy var sentinelRegistration = UICollectionView.CellRegistration<V5LogSentinelCell, V5LogItemID> { _, _, _ in }

    private lazy var headerRegistration = UICollectionView.SupplementaryRegistration<V5LogDayHeaderView>(
        elementKind: UICollectionView.elementKindSectionHeader) { [weak self] header, _, indexPath in
        self?.configureHeader(header: header, indexPath: indexPath)
    }

    // MARK: Создание коллекции

    func makeCollectionView(props: V5LogCollectionView) -> UICollectionView {
        self.props = props
        currentLoadMore = props.loadMore
        loadMoreController = props.pager
        props.pager.onStateChange = { [weak self] in
            self?.applyLoadMoreFromController()
        }
        currentAppearance = props.appearance
        palette = V5LogResolvedPalette(appearance: props.appearance)
        accentUIColor = UIColor(props.accent)
        lastPageTick = props.loadMore.pageTick
        layoutMetrics = V5LogLayoutMetrics(appearance: props.appearance)
        lastAppearanceToken = props.appearanceToken
        lastHighlightToken = props.highlightToken
        V5LogStyleRuntime.cardStyle = V5LogCardStyle(appearance: props.appearance)

        let layout = UICollectionViewCompositionalLayout { [weak self] sectionIndex, environment in
            let kind = self?.sectionKind(at: sectionIndex) ?? .top
            let metrics = self?.layoutMetrics ?? V5LogLayoutMetrics()
            // v6.22: .plain — проверенная база 6.21 (без лишних отступов grouped),
            // но с отключённым pin-ом шапки: в .plain списки по умолчанию
            // прилипают шапки — выключаем, чтобы заголовок дня не висел над строками.
            var config = UICollectionLayoutListConfiguration(appearance: .plain)
            config.headerTopPadding = 0
            config.showsSeparators = false
            switch kind {
            case .day:
                config.headerMode = .supplementary
                config.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
                    self?.swipeConfiguration(for: indexPath)
                }
            case .top, .footer:
                config.headerMode = .none
            }
            let section = NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
            switch kind {
            case .day:
                section.boundarySupplementaryItems.forEach { $0.pinToVisibleBounds = false }
                // v6.24: боковые поля карточек и отступ между карточками — из
                // редактора вида (`cardSideMargin`, `cardSpacing`).
                section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: metrics.side, bottom: 0, trailing: metrics.side)
                let card = NSCollectionLayoutDecorationItem.background(elementKind: V5LogDayCardView.elementKind)
                // v6.26: высота шапки дня зависит от размера шрифта из редактора.
                let headerHeight = V5LogDayHeaderView.height(
                    for: self?.currentAppearance ?? V5LogAppearance.defaultAppearance(forDark: false))
                card.contentInsets = NSDirectionalEdgeInsets(top: headerHeight,
                                                            leading: metrics.side, bottom: metrics.cardSpacing, trailing: metrics.side)
                section.decorationItems = [card]
            case .top:
                section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0)
            case .footer:
                section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: 12, trailing: 0)
            }
            return section
        }
        layout.register(V5LogDayCardView.self, forDecorationViewOfKind: V5LogDayCardView.elementKind)

        let cv = UICollectionView(frame: .zero, collectionViewLayout: layout)
        cv.backgroundColor = .clear
        cv.alwaysBounceVertical = true
        // v6.26: системные цвета ячеек (.label/.secondaryLabel) — под тему Журнала.
        cv.overrideUserInterfaceStyle = props.appearance.isDarkTheme ? .dark : .light
        // Авто-инсеты: если SwiftUI отдал всю высоту — учтём safe area сами;
        // если уже врезал в safe area — insets у вью нулевые, лишнего не будет.
        cv.contentInsetAdjustmentBehavior = .automatic
        cv.isPrefetchingEnabled = true
        cv.delegate = self
        cv.prefetchDataSource = self
        collectionView = cv
        // v6.32: слабый указатель для монитора фризов — фаза/скорость/offset
        // читаются в CADisplayLink, в scrollViewDidScroll ничего не добавлено.
        V5LogHitchMonitor.shared.attachScrollView(cv)

        // v6.21: ВСЕ регистрации (ячейки и заголовок дня) материализуем здесь,
        // до создания data source и назначения провайдеров. UIKit запрещает
        // создавать CellRegistration/SupplementaryRegistration внутри
        // cellProvider/supplementaryViewProvider — иначе крэш
        // «Attempted to dequeue a supplementary view using a registration
        // that was created inside …» (было в 6.20 для headerRegistration).
        let entryReg = entryRegistration
        let counterReg = counterRegistration
        let emptyReg = emptyRegistration
        let footerReg = footerRegistration
        let sentinelReg = sentinelRegistration
        let headerReg = headerRegistration
        let ds = UICollectionViewDiffableDataSource<V5LogSectionKind, V5LogItemID>(collectionView: cv) { cv, indexPath, item in
            switch item {
            case .counter:
                return cv.dequeueConfiguredReusableCell(using: counterReg, for: indexPath, item: item)
            case .empty:
                return cv.dequeueConfiguredReusableCell(using: emptyReg, for: indexPath, item: item)
            case .row:
                return cv.dequeueConfiguredReusableCell(using: entryReg, for: indexPath, item: item)
            case .sentinel:
                return cv.dequeueConfiguredReusableCell(using: sentinelReg, for: indexPath, item: item)
            case .footer:
                return cv.dequeueConfiguredReusableCell(using: footerReg, for: indexPath, item: item)
            }
        }
        dataSource = ds
        ds.supplementaryViewProvider = { cv, _, indexPath in
            cv.dequeueConfiguredReusableSupplementary(using: headerReg, for: indexPath)
        }

        let refresh = UIRefreshControl()
        refresh.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        cv.refreshControl = refresh

        observeTick(props.tick)
        lastStructural = structuralToken(props)
        applySnapshot(props: props)
        // v6.29: стартовые подписи — первый update с теми же полями выйдет
        // сразу, без лишнего reconfigure видимых ячеек.
        let lm0 = props.loadMore
        lastBadgeSignature = props.badgeSignature
        lastAccent = props.accent
        lastCounterText = props.counterText
        lastSourceSummary = props.sourceSummary
        lastIsLive = props.isLive
        lastEmptyText = props.emptyText
        lastCanResetDevice = props.canResetDevice
        lastFooterModel = lm0
        lastActionToken = props.actionToken
        lastScrollToken = props.scrollToTopToken
        lastHighlightToken = props.highlightToken
        lastPageTick = props.loadMore.pageTick
        lastUpdateSignature = updateSignature(props)
        return cv
    }

    // MARK: v6.29–6.30: дешёвая подпись ключевых полей props

    /// v6.29: всё, что видит лента: токен снимка, счётчик, источники, Live,
    /// метки маршрута, вид/тема, подсветка, прокрутка к верху, пусто/сброс,
    /// низ ленты и явное действие пользователя. Акцент проверяется отдельно.
    private func updateSignature(_ props: V5LogCollectionView) -> String {
        let lm = currentLoadMore
        return props.token
            + "|\(props.counterText)|\(props.sourceSummary)|\(props.isLive)"
            + "|\(props.emptyText)|\(props.canResetDevice)"
            + "|\(lm.title)|\(lm.icon)|\(lm.caption ?? "")|\(lm.disabled)|\(lm.manual)|\(lm.failed)|\(lm.isLoading)|\(lm.deviceDone)|\(lm.isEmpty)"
            + "|\(props.badgeSignature)|\(props.appearanceToken)"
            + "|\(props.highlightToken)|\(props.scrollToTopToken)|\(props.scrollToTopAnimated ? 1 : 0)"
            + "|\(lm.pageTick)|\(props.actionToken)"
    }

    private func structuralToken(_ props: V5LogCollectionView) -> String {
        // v6.28: статус низа (.loading / .retry / .more / .idle) и pageTick — не
        // структурные: футер обновляется через reconfigureItems, а повторная
        // автодогрузка запускается по смене pageTick без пересборки снимка.
        props.token
            + "|\(currentLoadMore.isEmpty)|\(currentLoadMore.deviceDone)"
            + "|\(props.sections.isEmpty)|\(props.canResetDevice)"
    }

    // MARK: Обновление из SwiftUI

    func update(props: V5LogCollectionView) {
        V5LogHitchMonitor.shared.mark("update")
        let span = V5LogHitchMonitor.beginSpan("update")
        defer { V5LogHitchMonitor.endSpan("update", start: span) }
        // v6.28: самая свежая модель всегда доступна новым ячейкам (cellProvider
        // читает self.props при обычной конфигурации), но структурные снимки
        // и restoreAnchor во время прокрутки не применяются — копим до остановки.
        self.props = props
        // v6.35: свежая модель низа из `body` (могла измениться и сама модель).
        currentLoadMore = props.loadMore
        // v6.29: дешёвая проверка равенства ключевых полей — если ничего
        // реально не изменилось (живой тик без новых событий, пересборка
        // тела от чужих @Published), мгновенно выходим: без applyUpdate,
        // observeTick и пересчёта токенов.
        let sig = updateSignature(props)
        if sig == lastUpdateSignature && lastAccent == props.accent { return }
        let explicit = isExplicitAction(props)
        if explicit {
            // v6.30: явное действие (фильтр/устройство/вид/«↑ N новых»/
            // «Повторить»/pull-to-refresh/scrollToTop) — мгновенно, без паузы.
            settleWorkItem?.cancel()
            settleWorkItem = nil
            scrollSettlePending = false
            pendingProps = false
            observeTick(props.tick)
            applyUpdate(props: props)
            return
        }
        // v6.30: во время прокрутки и 500-мс паузы после неё обновления
        // копим — применим одним проходом после остановки.
        if isScrolling || scrollSettlePending {
            pendingProps = true
            return
        }
        observeTick(props.tick)
        applyUpdate(props: props)
    }

    /// v6.30: пришло ли обновление от явного действия пользователя.
    private func isExplicitAction(_ props: V5LogCollectionView) -> Bool {
        props.scrollToTopToken != lastScrollToken
            || props.appearanceToken != lastAppearanceToken
            || props.highlightToken != lastHighlightToken
            || props.actionToken != lastActionToken
            || currentLoadMore.pageTick != lastPageTick
    }

    private func applyUpdate(props: V5LogCollectionView) {
        self.props = props
        observeTick(props.tick)
        let span = V5LogHitchMonitor.beginSpan("applyUpdate")
        defer {
            V5LogHitchMonitor.endSpan("applyUpdate", start: span)
            lastUpdateSignature = updateSignature(props)
        }

        // v6.24: живой вид из редактора — перекраска видимых ячеек и шапок
        // без reloadData (только reconfigureItems/reconfigureSections).
        if props.appearanceToken != lastAppearanceToken {
            lastAppearanceToken = props.appearanceToken
            badgeCache.removeAll(keepingCapacity: true)
            applyAppearance(props)
        }
        if props.highlightToken != lastHighlightToken {
            lastHighlightToken = props.highlightToken
            highlightArmed = true
        }

        // v6.28: цвет акцента и подпись меток маршрута — до applySnapshot,
        // чтобы ячейки, перекрашенные в том же apply, уже видели свежие цвета
        // и не брали старые из кэша `badgeCache`.
        let accentChanged = lastAccent != props.accent
        if accentChanged {
            lastAccent = props.accent
            accentUIColor = UIColor(props.accent)
            badgeCache.removeAll(keepingCapacity: true)
        }
        let badgeChanged = props.badgeSignature != lastBadgeSignature
        if badgeChanged {
            lastBadgeSignature = props.badgeSignature
            badgeCache.removeAll(keepingCapacity: true)
        }

        let structural = structuralToken(props)
        let structuralChanged = structural != lastStructural
        if structuralChanged {
            lastStructural = structural
            applySnapshot(props: props)
        }

        let lm = currentLoadMore
        lastActionToken = props.actionToken

        // v6.30: если структура не менялась — не собираем строковые токены,
        // сравниваем поля напрямую и перекрашиваем только видимые ячейки
        // (~10) через cellForItem(at:) — без reconfigureItems/dataSource.apply.
        if !structuralChanged {
            let counterChanged = props.counterText != lastCounterText
                || props.sourceSummary != lastSourceSummary
                || props.isLive != lastIsLive
            let emptyChanged = props.emptyText != lastEmptyText
                || props.canResetDevice != lastCanResetDevice
            let footerChanged = footerModelChanged(lm, lastFooterModel)
            let rowsChanged = accentChanged || badgeChanged
            if rowsChanged || counterChanged || emptyChanged || footerChanged || accentChanged {
                repaintVisible(rows: rowsChanged,
                               counter: accentChanged || counterChanged,
                               empty: accentChanged || emptyChanged,
                               footer: accentChanged || footerChanged)
            }
        }
        // Запоминаем применённые значения для следующего сравнения.
        lastCounterText = props.counterText
        lastSourceSummary = props.sourceSummary
        lastIsLive = props.isLive
        lastEmptyText = props.emptyText
        lastCanResetDevice = props.canResetDevice
        lastFooterModel = lm

        // v6.28: стабильный маячок — после очередной страницы (`pageTick`)
        // автодогрузка продолжается, если маячок всё ещё виден у низа.
        if lm.pageTick != lastPageTick {
            lastPageTick = lm.pageTick
            // v6.34: новая страница — заслонка раннего автозапроса снята.
            lastAutoLoadAsk = 0
            scheduleAutoLoadIfSentinelNearBottom()
        }
        // v6.35: страница пришла во время прокрутки — проверить низ ленты
        // после оседания (флаг ставит applyLoadMoreFromController).
        if autoLoadAfterScroll, !isScrolling {
            autoLoadAfterScroll = false
            lastAutoLoadAsk = 0
            scheduleAutoLoadIfSentinelNearBottom()
        }

        if props.scrollToTopToken != lastScrollToken {
            lastScrollToken = props.scrollToTopToken
            V5LogHitchMonitor.shared.mark("scrollToTop")
            scrollToTop(animated: props.scrollToTopAnimated)
        }
    }

    /// v6.35: состояние loadMore изменилось из контроллера `pager` — БЕЗ
    /// пересборки `LogV5View.body`. Перекрашиваем только нижнюю ячейку
    /// (статус «Загружаю… / Повторить / Загрузить ещё») и, если пришла новая
    /// страница (`pageTick`), запускаем следующую автодогрузку, когда лента
    /// у низа.
    private func applyLoadMoreFromController() {
        guard let pager = loadMoreController, let props else { return }
        let lm = pager.model
        let old = currentLoadMore
        currentLoadMore = lm
        let structuralChanged = old.isEmpty != lm.isEmpty || old.deviceDone != lm.deviceDone
        if structuralChanged {
            applySnapshot(props: props)
        } else if footerModelChanged(lm, old) {
            repaintVisible(rows: false, counter: false, empty: false, footer: true)
        }
        if lm.pageTick != lastPageTick {
            lastPageTick = lm.pageTick
            lastAutoLoadAsk = 0
            if isScrolling || scrollSettlePending {
                autoLoadAfterScroll = true
            } else {
                scheduleAutoLoadIfSentinelNearBottom()
            }
        }
        lastFooterModel = lm
    }

    /// v6.30: изменилось ли что-то в нижней ячейке (кроме `pageTick`).
    private func footerModelChanged(_ a: V5LogLoadMoreModel, _ b: V5LogLoadMoreModel) -> Bool {
        a.title != b.title || a.icon != b.icon || a.caption != b.caption
            || a.disabled != b.disabled || a.manual != b.manual || a.failed != b.failed
            || a.isLoading != b.isLoading || a.deviceDone != b.deviceDone
            || a.isEmpty != b.isEmpty
    }

    /// v6.30: прямая перекраска только видимых ячеек (≈10) — O(видимых), ноль
    /// диффинга и ноль вызовов `dataSource.apply`/`reconfigureItems`.
    private func repaintVisible(rows: Bool, counter: Bool, empty: Bool, footer: Bool) {
        guard rows || counter || empty || footer else { return }
        let span = V5LogHitchMonitor.beginSpan("repaintVisible")
        defer { V5LogHitchMonitor.endSpan("repaintVisible", start: span) }
        for ip in collectionView.indexPathsForVisibleItems {
            guard let item = dataSource.itemIdentifier(for: ip),
                  let cell = collectionView.cellForItem(at: ip) else { continue }
            switch item {
            case .row where rows:
                if let entry = cell as? V5LogEntryCell { configureEntry(cell: entry, item: item) }
            case .counter where counter:
                if let c = cell as? V5LogCounterCell { configureCounter(cell: c, item: item) }
            case .empty where empty:
                if let c = cell as? V5LogEmptyCell { configureEmpty(cell: c, item: item) }
            case .footer where footer:
                if let c = cell as? V5LogFooterCell { configureFooter(cell: c, item: item) }
            default:
                break
            }
        }
    }

    /// v6.28: с постоянным id маячка `willDisplay` не срабатывает заново
    /// после каждой страницы — сами просим следующую страницу, если маячок
    /// в видимой области или у её низа (как раньше с новым `pageTick`).
    private func scheduleAutoLoadIfSentinelNearBottom() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if let ip = self.dataSource.indexPath(for: .sentinel),
               let attrs = self.collectionView.layoutAttributesForItem(at: ip) {
                let visible = self.collectionView.bounds
                    .inset(by: UIEdgeInsets(top: -120, left: 0, bottom: -220, right: 0))
                if attrs.frame.intersects(visible) {
                    self.requestAutoLoad()
                    return
                }
            }
            // v6.34: маячок ещё не у подвала, но до конца ленты ≤ 15 строк —
            // просим страницу так же заранее.
            self.maybeAutoLoad(remaining: self.visibleRowsRemaining())
        }
    }

    // MARK: v6.34: ранняя автодогрузка loadMore (за ≤ 15 строк до конца)

    /// Сколько строк ленты лежит ниже данного элемента (`Int.max` — не строка).
    private func rowsRemaining(after item: V5LogItemID) -> Int {
        guard let ordinal = rowOrdinals[item] else { return Int.max }
        return max(0, rowItemTotal - 1 - ordinal)
    }

    /// До конца ленты ≤ 15 строк (по самому нижнему видимому элементу).
    private func visibleRowsRemaining() -> Int {
        var best = Int.max
        for ip in collectionView.indexPathsForVisibleItems {
            guard let item = dataSource.itemIdentifier(for: ip), case .row = item else { continue }
            best = min(best, rowsRemaining(after: item))
        }
        return best
    }

    /// Попросить следующую страницу, если до конца ленты осталось ≤ 15 строк.
    private func maybeAutoLoad(remaining: Int) {
        guard remaining <= autoLoadAheadRows else { return }
        requestAutoLoad()
    }

    /// Один запрос в полёте: пока страница грузится, `loadMore.disabled`
    /// (isLoadingMore) глушит повторы, а 0,5-с заслонка — град вызовов
    /// willDisplay/prefetch на одном кадре. `onAutoLoad` меняет `@State`
    /// экрана — зовём вне стека обновления представления.
    private func requestAutoLoad() {
        guard props != nil else { return }
        let lm = currentLoadMore
        guard !lm.disabled, !lm.deviceDone, !lm.isEmpty else { return }
        let now = CFAbsoluteTimeGetCurrent()
        if lastAutoLoadAsk > 0, now - lastAutoLoadAsk < 0.5 { return }
        lastAutoLoadAsk = now
        DispatchQueue.main.async { [weak self] in
            self?.props?.onAutoLoad()
        }
    }

    /// v6.34: видимые на экране строки — в начало очереди route_map
    /// (вызывается при остановке прокрутки).
    private func prioritizeVisibleRoutes() {
        var routes: [String] = []
        let indexPaths = collectionView.indexPathsForVisibleItems.sorted {
            ($0.section, $0.item) < ($1.section, $1.item)
        }
        for ip in indexPaths {
            guard let item = dataSource.itemIdentifier(for: ip), let row = rowMap[item] else { continue }
            guard row.source != "NextDNS", !row.routeKey.isEmpty else { continue }
            guard row.qtype?.uppercased() != "PTR", !routeMapSkipsKey(row.routeKey) else { continue }
            routes.append(row.routeKey)
        }
        guard !routes.isEmpty else { return }
        props?.onPrioritizeRoutes(routes)
    }

    // MARK: v6.24: применение настроек вида без reloadData

    private func applyAppearance(_ props: V5LogCollectionView) {
        V5LogHitchMonitor.shared.mark("appearance")
        let span = V5LogHitchMonitor.beginSpan("applyAppearance")
        defer { V5LogHitchMonitor.endSpan("applyAppearance", start: span) }
        let appearance = props.appearance
        currentAppearance = appearance
        palette = V5LogResolvedPalette(appearance: appearance)
        lastAccent = props.accent
        accentUIColor = UIColor(props.accent)
        // v6.26: системные цвета UIKit-ячеек и заголовков — под выбранную тему
        // Журнала (живой предпросмотр «Светлая / Тёмная» в листе редактора).
        let uiStyle: UIUserInterfaceStyle = appearance.isDarkTheme ? .dark : .light
        if collectionView.overrideUserInterfaceStyle != uiStyle {
            collectionView.overrideUserInterfaceStyle = uiStyle
        }

        let newMetrics = V5LogLayoutMetrics(appearance: appearance)
        layoutMetrics = newMetrics
        V5LogStyleRuntime.cardStyle = V5LogCardStyle(appearance: appearance)

        var snap = snapshot
        var visible: [V5LogItemID] = []
        for ip in collectionView.indexPathsForVisibleItems {
            guard let item = dataSource.itemIdentifier(for: ip) else { continue }
            switch item {
            case .row, .counter, .empty, .footer:
                visible.append(item)
            case .sentinel:
                break
            }
        }
        if !visible.isEmpty { snap.reconfigureItems(visible) }
        snapshot = snap

        let anchor = !atTop ? captureAnchor() : nil
        V5LogHitchMonitor.shared.mark("appearance")
        UIView.performWithoutAnimation {
            dataSource.apply(snap, animatingDifferences: false)
            // Высота строк зависит от шрифтов/иконок/отступов/раскладки —
            // пересчитываем layout (без reloadData, только видимые ячейки).
            collectionView.collectionViewLayout.invalidateLayout()
            if let anchor { restoreAnchor(anchor) }
        }
        applyCardStyleToVisible()
        // Шапки дней — не ячейки: обновим их текст (счётчики/тумблер) прямо
        // во видимой иерархии, без reloadSections/reloadData.
        applyHeaderTitles(in: collectionView)
    }

    /// Рекурсивно обновить заголовки видимых дней (шапки — supplementary-вью).
    private func applyHeaderTitles(in view: UIView) {
        if let header = view as? V5LogDayHeaderView, let id = header.sectionID {
            header.apply(title: headerTitle(for: id), appearance: currentAppearance)
        }
        for sub in view.subviews {
            applyHeaderTitles(in: sub)
        }
    }

    private func applyCardStyleToVisible() {
        let style = V5LogStyleRuntime.cardStyle
        for subview in collectionView.subviews {
            if let card = subview as? V5LogDayCardView {
                card.apply(style: style)
            }
        }
    }

    // MARK: v6.24: якорь верхней видимой строки (лента не сдвигается внизу)

    private struct V5LogAnchor {
        let item: V5LogItemID
        /// contentOffset.y − верх ячейки: позиция якоря относительно окна.
        let delta: CGFloat
    }

    private func captureAnchor() -> V5LogAnchor? {
        let indexPaths = collectionView.indexPathsForVisibleItems.sorted {
            ($0.section, $0.item) < ($1.section, $1.item)
        }
        for ip in indexPaths {
            guard let item = dataSource.itemIdentifier(for: ip), case .row = item,
                  let attrs = collectionView.layoutAttributesForItem(at: ip) else { continue }
            let delta = collectionView.contentOffset.y - attrs.frame.minY
            return V5LogAnchor(item: item, delta: delta)
        }
        return nil
    }

    private func restoreAnchor(_ anchor: V5LogAnchor) {
        V5LogHitchMonitor.shared.mark("restoreAnchor")
        let span = V5LogHitchMonitor.beginSpan("restoreAnchor")
        defer { V5LogHitchMonitor.endSpan("restoreAnchor", start: span) }
        collectionView.layoutIfNeeded()
        guard let ip = dataSource.indexPath(for: anchor.item),
              let attrs = collectionView.layoutAttributesForItem(at: ip) else { return }
        let topLimit = -collectionView.adjustedContentInset.top
        let bottomLimit = max(topLimit, collectionView.contentSize.height
                              - collectionView.bounds.height + collectionView.adjustedContentInset.bottom)
        let target = min(max(attrs.frame.minY + anchor.delta, topLimit), bottomLimit)
        if abs(collectionView.contentOffset.y - target) > 0.5 {
            collectionView.setContentOffset(CGPoint(x: collectionView.contentOffset.x, y: target), animated: false)
        }
    }

    // MARK: Снимок diffable data source

    private func applySnapshot(props: V5LogCollectionView) {
        V5LogHitchMonitor.shared.mark("applySnapshot")
        let span = V5LogHitchMonitor.beginSpan("applySnapshot")
        defer { V5LogHitchMonitor.endSpan("applySnapshot", start: span) }
        let anchor = !atTop ? captureAnchor() : nil
        let oldItems = currentItemSet
        let oldOrder = snapshot.itemIdentifiers

        var snap = NSDiffableDataSourceSnapshot<V5LogSectionKind, V5LogItemID>()
        var rows: [V5LogItemID: V5MergedRow] = [:]
        var baseTitles: [String: String] = [:]
        var counts: [String: (total: Int, blocked: Int)] = [:]
        var kinds: [V5LogSectionKind] = []
        var lastItems = Set<V5LogItemID>()

        snap.appendSections([.top])
        kinds.append(.top)
        if props.sections.isEmpty {
            snap.appendItems([.counter, .empty], toSection: .top)
        } else {
            snap.appendItems([.counter], toSection: .top)
        }

        var seen: [String: Int] = [:]
        // v6.34: порядковые номера строк — для раннего loadMore (≤ 15 строк).
        var ordinals: [V5LogItemID: Int] = [:]
        var ordinal = 0
        for section in props.sections {
            let kind = V5LogSectionKind.day(section.id)
            snap.appendSections([kind])
            kinds.append(kind)
            if let day = section.day {
                baseTitles[section.id] = V5LogDayTitle.title(for: day)
            }
            var blocked = 0
            for row in section.rows where row.blocked { blocked += 1 }
            counts[section.id] = (section.rows.count, blocked)
            var items: [V5LogItemID] = []
            items.reserveCapacity(section.rows.count)
            for row in section.rows {
                let occurrence = seen[row.id, default: 0]
                seen[row.id] = occurrence + 1
                let item = V5LogItemID.row(row.id, occurrence)
                items.append(item)
                rows[item] = row
                ordinals[item] = ordinal
                ordinal += 1
            }
            snap.appendItems(items, toSection: kind)
            if let last = items.last { lastItems.insert(last) }
        }

        if !currentLoadMore.isEmpty {
            let kind = V5LogSectionKind.footer
            snap.appendSections([kind])
            kinds.append(kind)
            snap.appendItems(footerItems(currentLoadMore), toSection: kind)
        }

        // v6.24: «Подсветка новых строк» — после тапа по «↑ N новых» мягко
        // подсвечиваем строки, которых не было в предыдущем снимке (~1.5 с).
        if highlightArmed && currentAppearance.highlightNewRows {
            let added = snap.itemIdentifiers.filter { item in
                guard case .row = item else { return false }
                return !oldItems.contains(item)
            }
            highlightArmed = false
            if !added.isEmpty {
                armHighlight(Set(added))
            }
        }

        let sectionsChanged = kinds != sectionKinds
        sectionKinds = kinds
        dayBaseTitles = baseTitles
        dayCounts = counts
        rowMap = rows
        rowOrdinals = ordinals
        rowItemTotal = ordinal
        lastRowItems = lastItems
        // v6.32: лёгкий контекст для шапки отчёта монитора — только здесь,
        // при применении снимка (не в скролле), три Int без аллокаций.
        V5LogHitchMonitor.shared.setContext(rows: rows.count,
                                            sections: props.sections.count,
                                            total: props.totalRows)
        let newOrder = snap.itemIdentifiers
        let newItems = Set(newOrder)
        currentItemSet = newItems
        snapshot = snap
        // v6.30: состав и порядок ID не изменились — поменялись только данные
        // (статус/пинг/текст). Полный `dataSource.apply` не нужен: обновляем
        // видимые ячейки напрямую (~10) через cellForItem(at:).
        if !sectionsChanged && oldOrder == newOrder {
            repaintVisible(rows: true, counter: true, empty: true, footer: true)
            return
        }
        if let anchor {
            // v6.24: пока пользователь не наверху — жёстко держим верхнюю
            // видимую строку на том же месте (новые запросы сверху, автодогрузка,
            // тик Live и смена снимка больше не двигают ленту).
            UIView.performWithoutAnimation {
                dataSource.apply(snap, animatingDifferences: false)
                if sectionsChanged { collectionView.collectionViewLayout.invalidateLayout() }
                restoreAnchor(anchor)
            }
        } else {
            dataSource.apply(snap, animatingDifferences: false)
            if sectionsChanged { collectionView.collectionViewLayout.invalidateLayout() }
        }
        applyCardStyleToVisible()
        // v6.30: без `reconfigureItems` в снимке — пережившие apply видимые
        // ячейки перекрашиваем напрямую (новые уже собраны регистрацией).
        repaintVisible(rows: true, counter: true, empty: true, footer: true)
    }

    private func armHighlight(_ items: Set<V5LogItemID>) {
        highlightTask?.cancel()
        highlightedItems = items
        highlightTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled, let self else { return }
            self.highlightedItems.removeAll()
            // v6.30: снять подсветку — прямой перекраской видимых строк.
            self.repaintVisible(rows: true, counter: false, empty: false, footer: false)
        }
    }

    private func footerItems(_ loadMore: V5LogLoadMoreModel) -> [V5LogItemID] {
        guard !loadMore.isEmpty else { return [] }
        if loadMore.deviceDone { return [.footer] }
        return [.sentinel, .footer]
    }

    private func sectionKind(at index: Int) -> V5LogSectionKind {
        guard index >= 0, index < sectionKinds.count else { return .top }
        return sectionKinds[index]
    }

    // MARK: Конфигурация ячеек

    private func configureEntry(cell: V5LogEntryCell, item: V5LogItemID) {
        guard let props, let row = rowMap[item] else { return }
        V5LogHitchMonitor.shared.mark("cellConfigure")
        let span = V5LogHitchMonitor.beginSpan("cellConfigure")
        defer { V5LogHitchMonitor.endSpan("cellConfigure", start: span) }
        // v6.28: метка маршрута (текст + цвет) разбирается один раз на ключ
        // домена до смены badgeSignature — без Color→UIColor на каждую ячейку.
        let badgeKey = (row.source == "NextDNS" ? "n|" : "r|") + row.routeKey
            + "|" + (row.qtype?.uppercased() == "PTR" ? "ptr" : "-")
        let badge: (text: String?, tint: UIColor?)
        if let cached = badgeCache[badgeKey] {
            badge = cached
        } else {
            let info = props.badgeFor(row)
            badge = (text: info.text, tint: info.text == nil ? nil : UIColor(info.tint))
            badgeCache[badgeKey] = badge
        }
        cell.apply(row: row, badgeText: badge.text, badgeTint: badge.tint, accent: accentUIColor,
                   showsSeparator: !lastRowItems.contains(item),
                   palette: palette,
                   isHighlighted: highlightedItems.contains(item))
        cell.onDevice = { [weak self] in
            self?.props?.onDevice(row)
        }
    }

    private func configureCounter(cell: V5LogCounterCell, item: V5LogItemID) {
        guard let props else { return }
        cell.apply(counterText: props.counterText,
                   sourceSummary: props.sourceSummary,
                   isLive: props.isLive,
                   tickAt: props.tick.at,
                   accent: accentUIColor)
        counterCell = cell
    }

    private func configureEmpty(cell: V5LogEmptyCell, item: V5LogItemID) {
        guard let props else { return }
        cell.apply(text: props.emptyText,
                   canResetDevice: props.canResetDevice,
                   accent: accentUIColor)
        cell.onShowAll = { [weak self] in
            self?.props?.onShowAll()
        }
    }

    private func configureFooter(cell: V5LogFooterCell, item: V5LogItemID) {
        guard props != nil else { return }
        let lm = currentLoadMore
        let mode: V5LogFooterMode
        if lm.deviceDone {
            mode = .done
        } else if lm.isLoading {
            mode = .loading
        } else if lm.failed {
            mode = .retry
        } else if lm.manual {
            mode = .more
        } else {
            mode = .idle
        }
        cell.apply(mode: mode, loadMore: lm, accent: accentUIColor)
    }

    private func configureHeader(header: V5LogDayHeaderView, indexPath: IndexPath) {
        let kind = sectionKind(at: indexPath.section)
        if case .day(let id) = kind {
            header.sectionID = id
            header.apply(title: headerTitle(for: id), appearance: currentAppearance)
        } else {
            header.sectionID = nil
            header.apply(title: "", appearance: currentAppearance)
        }
    }

    /// Заголовок дня + счётчик событий/блокировок (если включён тумблер).
    private func headerTitle(for id: String) -> String {
        var title = dayBaseTitles[id] ?? ""
        if currentAppearance.showDayCounts {
            let total = dayCounts[id]?.total ?? 0
            let blocked = dayCounts[id]?.blocked ?? 0
            // v6.26: понятнее — «· 25 запр.» (число показанных запросов дня).
            title += " · \(total) запр."
            if blocked > 0 { title += " · \(blocked) блок." }
        }
        return title
    }

    // MARK: Тик счётчика (без пересборки снимка)

    private func observeTick(_ tick: V5LogTickModel) {
        if tickModel === tick { return }
        tickModel = tick
        tickCancellable = tick.$at.sink { [weak self] date in
            guard let self, let cell = self.counterCell else { return }
            cell.setTick(date: date, isLive: self.props?.isLive ?? false)
        }
    }

    // MARK: Прокрутка

    private func scrollToTop(animated: Bool) {
        // v6.24: после тапа по «↑ N новых» лента уже считается «наверху» —
        // новый снимок со свежими строками сверху не удерживает старый якорь.
        atTop = true
        guard collectionView.numberOfSections > 0,
              collectionView.numberOfItems(inSection: 0) > 0 else { return }
        collectionView.scrollToItem(at: IndexPath(item: 0, section: 0), at: .top, animated: animated)
        // v6.33: прыжок без анимации во время инерции гасит decelerate, и
        // `scrollViewDidEndDecelerating` может не прийти — отпускаем ворота
        // прокрутки сами, иначе отложенная пересборка body не сработает.
        if !animated && isScrolling { setScrolling(false) }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let y = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        if atTop {
            if y > 56 {
                atTop = false
                notifyTop(false)
            }
        } else if y <= 8 {
            atTop = true
            notifyTop(true)
        }
    }

    private func notifyTop(_ visible: Bool) {
        // Вне стека обновления представления: обработчик меняет @State экрана.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if visible {
                self.props?.onTopVisible()
            } else {
                self.props?.onTopHidden()
            }
        }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        // v6.30: свайп начался — отменяем отложенное применение (внутри
        // setScrolling(true)); после его остановки будет новый 500-мс таймер.
        settleWorkItem?.cancel()
        settleWorkItem = nil
        scrollSettlePending = false
        setScrolling(true)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { setScrolling(false) }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        setScrolling(false)
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        setScrolling(false)
    }

    private func setScrolling(_ active: Bool) {
        guard isScrolling != active else { return }
        isScrolling = active
        // v6.29: синхронно сообщаем Live-циклу (он спит, пока идёт прокрутка).
        V5LogLiveGate.shared.isScrolling = active
        V5LogHitchMonitor.shared.mark("scrollPhase")
        if active {
            // v6.30: новый свайп во время 500-мс паузы — отменяем отложенное
            // применение (оно случится после остановки уже этого свайпа).
            settleWorkItem?.cancel()
            settleWorkItem = nil
            scrollSettlePending = false
        } else {
            // v6.30: не бьём applySnapshot в ту же миллисекунду после останова
            // пальца/инерции — планируем через ~500 мс.
            scrollSettlePending = true
            scheduleSettle()
            // v6.34: остановка прокрутки — видимые строки в начало очереди
            // route_map (кружочки на экране появляются первыми).
            DispatchQueue.main.async { [weak self] in
                self?.prioritizeVisibleRoutes()
            }
        }
        // v6.28: не мутируем @State экрана синхронно внутри делегата UIKit
        // (это давало рывок на старте свайпа) — только со следующим витком
        // главного потока.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.props?.onScrollPhaseChange(active)
        }
    }

    /// v6.30: применение накопленных props через 500 мс после остановки
    /// (v6.32: было 300 мс — не бьём applySnapshot между короткими паузами
    /// пальца).
    private func scheduleSettle() {
        settleWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.settleWorkItem = nil
            self.scrollSettlePending = false
            guard !self.isScrolling else { return }
            if self.pendingProps {
                self.pendingProps = false
                if let latest = self.props {
                    self.applyUpdate(props: latest)
                }
            }
            if self.autoLoadAfterScroll, !self.isScrolling {
                self.autoLoadAfterScroll = false
                self.lastAutoLoadAsk = 0
                self.scheduleAutoLoadIfSentinelNearBottom()
            }
        }
        settleWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.50, execute: work)
    }

    @objc private func handleRefresh() {
        guard let props else { return }
        let handler = props.onRefresh
        Task { [weak self] in
            await handler()
            self?.collectionView.refreshControl?.endRefreshing()
        }
    }

    // MARK: Delegate

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        if case .sentinel = item {
            // Маячок автодогрузки: вне стека обновления представления,
            // потому что onAutoLoad меняет @State экрана.
            requestAutoLoad()
            return
        }
        // v6.34: ранняя автодогрузка — до конца ленты осталось ≤ 15 строк,
        // страница запрашивается заранее, не дожидаясь маячка у подвала.
        if case .row = item {
            maybeAutoLoad(remaining: rowsRemaining(after: item))
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath), let props else { return }
        switch item {
        case .row:
            if let row = rowMap[item] { props.onRowTap(row) }
        case .footer:
            if !currentLoadMore.disabled,
               (currentLoadMore.failed || currentLoadMore.manual) {
                props.onLoadMore()
            }
        default:
            break
        }
    }

    func collectionView(_ collectionView: UICollectionView,
                        contextMenuConfigurationForItemAt indexPath: IndexPath,
                        point: CGPoint) -> UIContextMenuConfiguration? {
        guard let item = dataSource.itemIdentifier(for: indexPath),
              case .row = item, let row = rowMap[item], props != nil else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            self?.contextMenu(for: row) ?? UIMenu(title: "", children: [])
        }
    }

    private func contextMenu(for row: V5MergedRow) -> UIMenu? {
        guard let props else { return nil }
        let copy = UIAction(title: "Скопировать домен", image: UIImage(systemName: "doc.on.doc")) { _ in
            UIPasteboard.general.string = row.domain
            Haptics.success()
        }
        let block = UIAction(title: "В чёрный список", image: UIImage(systemName: "hand.raised.fill")) { _ in
            props.onBlock(row)
        }
        let allow = UIAction(title: "В белый список", image: UIImage(systemName: "checkmark.shield.fill")) { _ in
            props.onAllow(row)
        }
        let temp = UIAction(title: "Разрешить на 15 минут", image: UIImage(systemName: "clock.badge.checkmark")) { _ in
            props.onAllowTemp(row)
        }
        let why = UIAction(title: "Почему так?", image: UIImage(systemName: "questionmark.circle")) { _ in
            props.onWhy(row)
        }
        let route = UIAction(title: "Маршрут в 1 тап", image: UIImage(systemName: "arrow.triangle.branch")) { _ in
            props.onRoute(row)
        }
        return UIMenu(title: "", children: [copy, block, allow, temp, why, route])
    }

    private func swipeConfiguration(for indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard let item = dataSource.itemIdentifier(for: indexPath),
              case .row = item, let row = rowMap[item], let props else { return nil }
        let action: UIContextualAction
        if row.blocked {
            action = UIContextualAction(style: .normal, title: "Разрешить") { _, _, completion in
                props.onAllow(row)
                completion(true)
            }
            action.backgroundColor = .systemGreen
        } else {
            action = UIContextualAction(style: .normal, title: "Блок") { _, _, completion in
                props.onBlock(row)
                completion(true)
            }
            action.backgroundColor = .systemRed
        }
        let configuration = UISwipeActionsConfiguration(actions: [action])
        configuration.performsFirstActionWithFullSwipe = true
        return configuration
    }

    // MARK: Prefetch (иконки и маршруты)

    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        guard let props else { return }
        var routes: [String] = []
        var nearestRemaining = Int.max
        for ip in indexPaths {
            guard let item = dataSource.itemIdentifier(for: ip), let row = rowMap[item] else { continue }
            if !row.iconRoot.isEmpty {
                DomainIconStore.shared.prefetch(for: row.iconRoot)
            }
            // v6.34: локальный reverse-DNS и тип PTR в очередь route_map не шлём.
            if row.source != "NextDNS", !row.routeKey.isEmpty,
               row.qtype?.uppercased() != "PTR", !routeMapSkipsKey(row.routeKey) {
                routes.append(row.routeKey)
            }
            if case .row = item {
                nearestRemaining = min(nearestRemaining, rowsRemaining(after: item))
            }
        }
        if !routes.isEmpty {
            props.onPrefetchRoutes(routes)
        }
        // v6.34: до конца ленты ≤ 15 строк — догружаем заранее.
        maybeAutoLoad(remaining: nearestRemaining)
    }

    func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
        // Иконки грузятся общим inFlight-кэшем — отменять нечего.
    }
}

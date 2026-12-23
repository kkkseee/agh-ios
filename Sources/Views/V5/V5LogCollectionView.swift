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
    case sentinel(Int)
    case loading
    case retry
    case done
}

struct V5LogCollectionView: UIViewRepresentable {
    /// Дешёвая подпись содержимого ленты (новый снимок производных данных).
    let token: String
    let sections: [V5LogDaySection]
    let counterText: String
    let sourceSummary: String
    let isLive: Bool
    let emptyText: String
    let canResetDevice: Bool
    let loadMore: V5LogLoadMoreModel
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
    /// v6.24: «Сворачивать шапку при скролле вниз» — true = свернуть.
    let onHeaderCollapse: (Bool) -> Void
    let onRefresh: () async -> Void
    let onPrefetchRoutes: ([String]) -> Void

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
    private var currentItemSet = Set<V5LogItemID>()
    /// Последняя строка каждой секции дня — у неё скрыт hairline-разделитель.
    private var lastRowItems = Set<V5LogItemID>()
    private var sectionKinds: [V5LogSectionKind] = []
    private var dayBaseTitles: [String: String] = [:]
    private var dayCounts: [String: (total: Int, blocked: Int)] = [:]

    private var lastStructural = ""
    private var lastCounterToken = ""
    private var lastEmptyToken = ""
    private var lastFooterToken = ""
    private var lastBadgeSignature = ""
    private var lastAccent: Color?
    private var lastScrollToken = 0
    private var lastAppearanceToken = ""
    private var lastHighlightToken = 0

    private var currentAppearance = V5LogAppearance.defaultAppearance(forDark: false)
    private var layoutMetrics = V5LogLayoutMetrics()

    private var atTop = true
    private var isScrolling = false
    private weak var counterCell: V5LogCounterCell?
    private var tickModel: V5LogTickModel?
    private var tickCancellable: AnyCancellable?

    // v6.24: подсветка свежих строк и сворачивание шапки.
    private var highlightArmed = false
    private var highlightedItems = Set<V5LogItemID>()
    private var highlightTask: Task<Void, Never>?
    private var lastContentY: CGFloat = 0
    private var collapseSent = false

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
        currentAppearance = props.appearance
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
                card.contentInsets = NSDirectionalEdgeInsets(top: V5LogDayHeaderView.preferredHeight,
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
        // Авто-инсеты: если SwiftUI отдал всю высоту — учтём safe area сами;
        // если уже врезал в safe area — insets у вью нулевые, лишнего не будет.
        cv.contentInsetAdjustmentBehavior = .automatic
        cv.isPrefetchingEnabled = true
        cv.delegate = self
        cv.prefetchDataSource = self
        collectionView = cv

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
            case .loading, .retry, .done:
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
        return cv
    }

    private func structuralToken(_ props: V5LogCollectionView) -> String {
        props.token
            + "|\(props.loadMore.isEmpty)|\(props.loadMore.deviceDone)|\(props.loadMore.isLoading)|\(props.loadMore.failed)|\(props.loadMore.pageTick)"
            + "|\(props.sections.isEmpty)|\(props.canResetDevice)"
    }

    // MARK: Обновление из SwiftUI

    func update(props: V5LogCollectionView) {
        self.props = props
        observeTick(props.tick)

        // v6.24: живой вид из редактора — перекраска видимых ячеек и шапок
        // без reloadData (только reconfigureItems/reconfigureSections).
        if props.appearanceToken != lastAppearanceToken {
            lastAppearanceToken = props.appearanceToken
            applyAppearance(props)
        }
        if props.highlightToken != lastHighlightToken {
            lastHighlightToken = props.highlightToken
            highlightArmed = true
        }

        let structural = structuralToken(props)
        var structuralChanged = false
        if structural != lastStructural {
            lastStructural = structural
            applySnapshot(props: props)
            structuralChanged = true
        }

        let accentChanged = lastAccent != props.accent
        if accentChanged { lastAccent = props.accent }

        // v6.20: всё, что изменилось, — одним `reconfigureItems` и одним
        // `apply(false)` за обновление (без reloadData и без N применений).
        var toReconfigure: [V5LogItemID] = []

        let counterToken = "\(props.counterText)|\(props.sourceSummary)|\(props.isLive)"
        if structuralChanged || accentChanged || counterToken != lastCounterToken {
            lastCounterToken = counterToken
            toReconfigure.append(.counter)
        }

        let emptyToken = "\(props.emptyText)|\(props.canResetDevice)"
        if structuralChanged || accentChanged || emptyToken != lastEmptyToken {
            lastEmptyToken = emptyToken
            toReconfigure.append(.empty)
        }

        let footerToken = "\(props.loadMore.title)|\(props.loadMore.icon)|\(props.loadMore.caption ?? "")|\(props.loadMore.disabled)"
        if structuralChanged || accentChanged || footerToken != lastFooterToken {
            lastFooterToken = footerToken
            toReconfigure.append(contentsOf: footerItems(props.loadMore))
        }

        if structuralChanged || accentChanged || props.badgeSignature != lastBadgeSignature {
            lastBadgeSignature = props.badgeSignature
            // Только видимые строки — при прокрутке новые ячейки получат свежую
            // метку при обычной конфигурации (cellRegistration).
            for ip in collectionView.indexPathsForVisibleItems {
                if let item = dataSource.itemIdentifier(for: ip), case .row = item {
                    toReconfigure.append(item)
                }
            }
        }

        reconfigure(toReconfigure)

        if props.scrollToTopToken != lastScrollToken {
            lastScrollToken = props.scrollToTopToken
            scrollToTop(animated: props.scrollToTopAnimated)
        }
    }

    // MARK: v6.24: применение настроек вида без reloadData

    private func applyAppearance(_ props: V5LogCollectionView) {
        let appearance = props.appearance
        currentAppearance = appearance
        lastAccent = props.accent

        let newMetrics = V5LogLayoutMetrics(appearance: appearance)
        layoutMetrics = newMetrics
        V5LogStyleRuntime.cardStyle = V5LogCardStyle(appearance: appearance)

        if !appearance.collapseHeaderOnScroll && collapseSent {
            collapseSent = false
            notifyCollapse(false)
        }

        var snap = snapshot
        var visible: [V5LogItemID] = []
        for ip in collectionView.indexPathsForVisibleItems {
            guard let item = dataSource.itemIdentifier(for: ip) else { continue }
            switch item {
            case .row, .counter, .empty, .loading, .retry, .done:
                visible.append(item)
            case .sentinel:
                break
            }
        }
        if !visible.isEmpty { snap.reconfigureItems(visible) }
        snapshot = snap

        let anchor = !atTop ? captureAnchor() : nil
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
            header.apply(title: headerTitle(for: id))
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
        let anchor = !atTop ? captureAnchor() : nil
        let oldItems = currentItemSet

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
            }
            snap.appendItems(items, toSection: kind)
            if let last = items.last { lastItems.insert(last) }
        }

        if !props.loadMore.isEmpty {
            let kind = V5LogSectionKind.footer
            snap.appendSections([kind])
            kinds.append(kind)
            snap.appendItems(footerItems(props.loadMore), toSection: kind)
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
        lastRowItems = lastItems
        currentItemSet = Set(snap.itemIdentifiers)
        snapshot = snap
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
    }

    private func armHighlight(_ items: Set<V5LogItemID>) {
        highlightTask?.cancel()
        highlightedItems = items
        highlightTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled, let self else { return }
            self.highlightedItems.removeAll()
            var visible: [V5LogItemID] = []
            for ip in self.collectionView.indexPathsForVisibleItems {
                if let item = self.dataSource.itemIdentifier(for: ip), case .row = item {
                    visible.append(item)
                }
            }
            self.reconfigure(visible)
        }
    }

    /// v6.20: без `reloadData` — только `reconfigureItems` и применение без
    /// анимации (NetNewsWire: `snapshot.reconfigureItems([...])` + `apply(false)`).
    private func reconfigure(_ candidates: [V5LogItemID]) {
        var seen = Set<V5LogItemID>()
        let valid = candidates.filter { currentItemSet.contains($0) && seen.insert($0).inserted }
        guard !valid.isEmpty else { return }
        var snap = snapshot
        snap.reconfigureItems(valid)
        snapshot = snap
        dataSource.apply(snap, animatingDifferences: false)
    }

    private func footerItems(_ loadMore: V5LogLoadMoreModel) -> [V5LogItemID] {
        guard !loadMore.isEmpty else { return [] }
        if loadMore.deviceDone { return [.done] }
        var items: [V5LogItemID] = [.sentinel(loadMore.pageTick)]
        if loadMore.isLoading {
            items.append(.loading)
        } else if loadMore.failed {
            items.append(.retry)
        }
        return items
    }

    private func sectionKind(at index: Int) -> V5LogSectionKind {
        guard index >= 0, index < sectionKinds.count else { return .top }
        return sectionKinds[index]
    }

    // MARK: Конфигурация ячеек

    private func configureEntry(cell: V5LogEntryCell, item: V5LogItemID) {
        guard let props, let row = rowMap[item] else { return }
        let badge = props.badgeFor(row)
        let tint: UIColor? = badge.text == nil ? nil : UIColor(badge.tint)
        cell.apply(row: row, badgeText: badge.text, badgeTint: tint, accent: UIColor(props.accent),
                   showsSeparator: !lastRowItems.contains(item),
                   appearance: props.appearance,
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
                   accent: UIColor(props.accent))
        counterCell = cell
    }

    private func configureEmpty(cell: V5LogEmptyCell, item: V5LogItemID) {
        guard let props else { return }
        cell.apply(text: props.emptyText,
                   canResetDevice: props.canResetDevice,
                   accent: UIColor(props.accent))
        cell.onShowAll = { [weak self] in
            self?.props?.onShowAll()
        }
    }

    private func configureFooter(cell: V5LogFooterCell, item: V5LogItemID) {
        guard let props else { return }
        let mode: V5LogFooterMode
        switch item {
        case .done: mode = .done
        case .retry: mode = .retry
        default: mode = .loading
        }
        cell.apply(mode: mode, loadMore: props.loadMore, accent: UIColor(props.accent))
    }

    private func configureHeader(header: V5LogDayHeaderView, indexPath: IndexPath) {
        let kind = sectionKind(at: indexPath.section)
        if case .day(let id) = kind {
            header.sectionID = id
            header.apply(title: headerTitle(for: id))
        } else {
            header.sectionID = nil
            header.apply(title: "")
        }
    }

    /// Заголовок дня + счётчик событий/блокировок (если включён тумблер).
    private func headerTitle(for id: String) -> String {
        var title = dayBaseTitles[id] ?? ""
        if currentAppearance.showDayCounts {
            let total = dayCounts[id]?.total ?? 0
            let blocked = dayCounts[id]?.blocked ?? 0
            title += " · \(total)"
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
        if collapseSent {
            collapseSent = false
            notifyCollapse(false)
        }
        guard collectionView.numberOfSections > 0,
              collectionView.numberOfItems(inSection: 0) > 0 else { return }
        collectionView.scrollToItem(at: IndexPath(item: 0, section: 0), at: .top, animated: animated)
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
        // v6.24: «Сворачивать шапку при скролле вниз» — только во время
        // настоящего свайпа, с порогом 8 pt (шум и якорь не дёргают шапку).
        if isScrolling && currentAppearance.collapseHeaderOnScroll && !atTop {
            let delta = y - lastContentY
            if delta > 8 && !collapseSent {
                collapseSent = true
                notifyCollapse(true)
            } else if delta < -8 && collapseSent {
                collapseSent = false
                notifyCollapse(false)
            }
        }
        if y <= 8 && collapseSent {
            collapseSent = false
            notifyCollapse(false)
        }
        lastContentY = y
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

    private func notifyCollapse(_ collapsed: Bool) {
        DispatchQueue.main.async { [weak self] in
            self?.props?.onHeaderCollapse(collapsed)
        }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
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
        props?.onScrollPhaseChange(active)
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
            DispatchQueue.main.async { [weak self] in
                self?.props?.onAutoLoad()
            }
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath), let props else { return }
        switch item {
        case .row:
            if let row = rowMap[item] { props.onRowTap(row) }
        case .retry:
            if !props.loadMore.disabled { props.onLoadMore() }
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
        guard props != nil else { return }
        var routes: [String] = []
        for ip in indexPaths {
            guard let item = dataSource.itemIdentifier(for: ip), let row = rowMap[item] else { continue }
            if !row.iconRoot.isEmpty {
                DomainIconStore.shared.prefetch(for: row.iconRoot)
            }
            if row.source != "NextDNS", !row.routeKey.isEmpty {
                routes.append(row.routeKey)
            }
        }
        if !routes.isEmpty {
            props?.onPrefetchRoutes(routes)
        }
    }

    func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
        // Иконки грузятся общим inFlight-кэшем — отменять нечего.
    }
}

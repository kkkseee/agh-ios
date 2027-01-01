import SwiftUI
import UIKit

// MARK: - v6.39: нативный UIKit-движок прокрутки «как в Журнале»
//
// «Журнал» (`V5LogCollectionView`) плавный на 120 Гц потому, что это настоящий
// UIKit-список: ячейки переиспользуются, высоты кэшируются, а обновления данных
// не пересобирают весь экран. Остальные вкладки были на SwiftUI `ScrollView`,
// который на каждый тик `@Published` пересобирал и сравнивал сотни вью разом.
//
// Здесь тот же принцип для обычных экранов — `UITableView` с
// `UIHostingConfiguration` (iOS 16+, проект собирается под iOS 17+):
//
//  * `SmoothListHost` — таблица из секций-«групп» (`SmoothGroup`): обычные
//    строки (каждая карточка — своя строка, например карточки «Дома») или
//    карточка со строками внутри (`SmoothCardStyle` — стеклянная подложка
//    рисуется частями: первая строка со скруглением сверху, последняя снизу).
//  * Строка (`SmoothRow`) — маленькая SwiftUI-вью в `UIHostingConfiguration`;
//    ячейки переиспользуются, высота — `automaticDimension`, передаётся
//    окружение (`client`/`tools`/`router`/`theme`/`route`/`nextdns`, тема).
//  * `version` строки — дешёвая подпись содержимого. Таблица ничего не делает,
//    если ни одна версия не изменилась; при смене — обновляются только видимые
//    ячейки (без `reloadData` и без анимаций). Строки с постоянной версией
//    (поля ввода, привязанные к `@State` через `Binding`) не пересоздаются,
//    поэтому клавиатура и фокус не слетают при вводе.
//  * Изменение структуры (строки добавились/удалились, например поиск в
//    «Другом») — diff через `performBatchUpdates` (общий префикс/суффикс),
//    а не слепой `reloadData`: верхние строки с полем поиска остаются живыми.
//  * `UIRefreshControl` подключается сам, если к хосту применён `.refreshable`.
//  * Верхний soft-эффект iOS 26 (`topEdgeEffect.style = .soft`) — как у
//    `.softTopScrollEdgeEffect()`; нижний отступ под мини-плеер — как у
//    `.miniPlayerInset()`.
//
// `NativeScrollView` — тот же нативный `UIScrollView`, но для маленьких форм и
// экранов, где важнее сохранить произвольную раскладку SwiftUI (клавиатура:
// `keyboardDismissMode = .interactive`, `alwaysBounceVertical = true`).

// MARK: - Модель строк и групп

struct SmoothRow: Identifiable {
    let id: String
    /// Дешёвая подпись содержимого. Пустая строка — «обновлять при каждом
    /// изменении родителя»; непустая постоянная — строка не пересоздаётся
    /// (нужно полям ввода, чтобы не терять фокус и клавиатуру).
    let version: String
    /// v6.40: строка чистого UIKit (`NativeRowCell`) — ноль SwiftUI внутри ячейки.
    /// nil — обычная строка SwiftUI в `UIHostingConfiguration`.
    let native: NativeRowConfig?
    let build: () -> AnyView

    init<Content: View>(id: String, version: String = "", @ViewBuilder content: @escaping () -> Content) {
        self.id = id
        self.version = version
        self.native = nil
        self.build = { AnyView(content()) }
    }

    /// v6.40: чистая UIKit-строка: только `UILabel`/`UIImageView`/`UIButton`/`UISwitch`.
    init(id: String, version: String, native: NativeRowConfig) {
        self.id = id
        self.version = version
        self.native = native
        self.build = { AnyView(EmptyView()) }
    }
}

/// Стиль стеклянной карточки, внутри которой лежат несколько строк-ячеек.
///
/// Геометрия (одна на все 6 вкладок, v6.41):
///  * `padding` — внутренний отступ карточки: по горизонтали к контенту строки,
///    а также сверху у первой и снизу у последней строки (у строк, у которых
///    нет своего вертикального отступа, например заголовков «Фильтров»);
///  * `rowSpacing` — шаг между строками внутри карточки (над каждой строкой,
///    кроме первой);
///  * `dividerLeading` / `dividerTrailing` — отступы разделителя-волоска от
///    левого/правого края карточки сверх `padding`. По умолчанию волосок
///    начинается ровно по началу текста строки с иконкой 29×29 (`12 + 29 + 12`)
///    и заканчивается по внутреннему отступу контента (`12`).
struct SmoothCardStyle {
    var corner: CGFloat = 18
    var padding: CGFloat = 4
    var tint: Color? = nil
    var horizontalInset: CGFloat = 14
    var topSpacing: CGFloat = 0
    var bottomSpacing: CGFloat = 10
    var dividerLeading: CGFloat = 53
    /// Отступ разделителя от правого края карточки (сверх `padding`).
    var dividerTrailing: CGFloat = 12
    /// Разделители-волоски между строками карточки (как в «Другом»).
    var showsDividers: Bool = true
    /// Вертикальный шаг между строками внутри карточки (как `VStack(spacing:)`).
    var rowSpacing: CGFloat = 0
}

/// Группа строк: либо обычные строки с шагом `spacing`, либо одна стеклянная
/// карточка (`card`), нарезанная на строки-ячейки.
struct SmoothGroup: Identifiable {
    let id: String
    var rows: [SmoothRow]
    var card: SmoothCardStyle? = nil
    var spacing: CGFloat = 0
    var bottomSpacing: CGFloat = 0

    init(id: String,
         rows: [SmoothRow],
         card: SmoothCardStyle? = nil,
         spacing: CGFloat = 0,
         bottomSpacing: CGFloat = 0) {
        self.id = id
        self.rows = rows
        self.card = card
        self.spacing = spacing
        self.bottomSpacing = bottomSpacing
    }
}

// MARK: - Окружение для ячеек и нативного скролла

/// Шесть объектов окружения приложения + тема. `UIHostingConfiguration` и
/// `UIHostingController` внутри `UIScrollView` не наследуют окружение SwiftUI
/// автоматически — передаём его явно.
struct SmoothHostEnvironment {
    let client: AGHClient
    let nextdns: NextDNSClient
    let router: RouterClient
    let tools: ToolsClient
    let theme: ThemeSettings
    let route: RouteManager
    let colorScheme: ColorScheme

    func decorate(_ view: AnyView) -> AnyView {
        AnyView(
            view
                .environmentObject(client)
                .environmentObject(nextdns)
                .environmentObject(router)
                .environmentObject(tools)
                .environmentObject(theme)
                .environmentObject(route)
                .environment(\.colorScheme, colorScheme)
        )
    }
}

// MARK: - Карточка-строка (часть стеклянной карточки)

struct SmoothCardCellView<Content: View>: View {
    let style: SmoothCardStyle
    let first: Bool
    let last: Bool
    let divider: Bool
    let content: Content
    @Environment(\.colorScheme) private var scheme

    init(style: SmoothCardStyle, first: Bool, last: Bool, divider: Bool, @ViewBuilder content: () -> Content) {
        self.style = style
        self.first = first
        self.last = last
        self.divider = divider
        self.content = content()
    }

    var body: some View {
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: first ? style.corner : 0,
            bottomLeadingRadius: last ? style.corner : 0,
            bottomTrailingRadius: last ? style.corner : 0,
            topTrailingRadius: first ? style.corner : 0,
            style: .continuous
        )
        let fill = GlassFill.card(scheme, tint: style.tint)
        let showsDivider = divider && style.showsDividers
        VStack(spacing: 0) {
            if showsDivider {
                Divider()
                    .opacity(0.28)
                    .padding(.leading, style.padding + style.dividerLeading)
                    .padding(.trailing, style.padding + style.dividerTrailing)
            }
            content
                .padding(.horizontal, style.padding)
                // v6.41: первая строка получает сверху внутренний отступ карточки,
                // последняя — такой же снизу (раньше у первой было 0 — заголовки
                // «Фильтров» сплющивались в тонкую полоску), между строками — rowSpacing.
                .padding(.top, first ? style.padding : style.rowSpacing)
                .padding(.bottom, last ? style.padding : 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            // v6.40: одна непрозрачная заливка (tint уже внутри цвета) — без белого
            // градиентного слоя и без тени: GPU не смешивает 4–5 альфа-слоёв на пиксель.
            shape.fill(fill)
        }
        // v6.41: контур — один стиль на всё приложение (`GlassFill.stroke` == `NativePalette.border`).
        // strokeBorder рисует замкнутый периметр; у средних строк горизонтальные
        // стороны закрываются полосками цвета заливки, т.к. рамка карточки — только
        // по внешнему периметру (первая: верх+бока, средние: бока, последняя: низ+бока).
        .overlay {
            shape.strokeBorder(GlassFill.stroke(scheme), lineWidth: 1)
        }
        .overlay(alignment: .top) {
            if !first {
                Rectangle()
                    .fill(fill)
                    .frame(height: 1.5)
                    .padding(.horizontal, 1)
            }
        }
        .overlay(alignment: .bottom) {
            if !last {
                Rectangle()
                    .fill(fill)
                    .frame(height: 1.5)
                    .padding(.horizontal, 1)
            }
        }
        .padding(.horizontal, style.horizontalInset)
        .padding(.top, first ? style.topSpacing : 0)
        .padding(.bottom, last ? style.bottomSpacing : 0)
    }
}

// MARK: - Сам список (UITableView + UIHostingConfiguration)

struct SmoothListHost: UIViewRepresentable {
    let groups: [SmoothGroup]
    /// Доп. нижний отступ (например, под мини-плеер). Суммируется с безопасной зоной.
    var bottomExtra: CGFloat = 0
    /// Прокрутка к строке: id строки и номер запроса (меняется на каждый тап).
    var scrollToID: String? = nil
    var scrollToken: Int = 0
    var scrollAnimated: Bool = true

    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var nextdns: NextDNSClient
    @EnvironmentObject var router: RouterClient
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @EnvironmentObject var route: RouteManager
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.refresh) private var refreshAction
    /// Как `.miniPlayerInset()`: пока играет музыка, снизу остаётся место под мини-плеер.
    @ObservedObject private var player = MediaPlayer.shared

    var effectiveBottomExtra: CGFloat {
        bottomExtra + (player.current == nil ? 0 : 86)
    }

    /// Значения окружения для координатора (сами свойства — `private`).
    var refreshValue: RefreshAction? { refreshAction }
    var colorSchemeValue: ColorScheme { colorScheme }

    var environmentSnapshot: SmoothHostEnvironment {
        SmoothHostEnvironment(client: client, nextdns: nextdns, router: router,
                              tools: tools, theme: theme, route: route,
                              colorScheme: colorScheme)
    }

    func makeCoordinator() -> SmoothListCoordinator {
        SmoothListCoordinator()
    }

    func makeUIView(context: Context) -> UITableView {
        context.coordinator.makeTableView(host: self)
    }

    func updateUIView(_ uiView: UITableView, context: Context) {
        context.coordinator.updateTableView(host: self)
    }
}

struct SmoothFlatRow {
    let key: String
    let row: SmoothRow
    let card: SmoothCardStyle?
    let first: Bool
    let last: Bool
    let divider: Bool
    let topPadding: CGFloat
    let bottomPadding: CGFloat
}

@MainActor
final class SmoothListCoordinator: NSObject, UITableViewDataSource, UITableViewDelegate {
    private let reuseID = "v640.smooth.row"
    private let nativeReuseID = "v640.native.row"
    private weak var tableView: UITableView?
    private var flat: [SmoothFlatRow] = []
    private var keys: [String] = []
    private var versions: [String] = []
    /// Версия, с которой сейчас показана видимая ячейка (по ключу строки —
    /// переживает сдвиг индексов при вставке/удалении). Пустая версия строки =
    /// «пересобирать каждый раз».
    private var displayedVersion: [String: String] = [:]
    private var heights: [String: CGFloat] = [:]
    private var env: SmoothHostEnvironment?
    private var refreshAction: RefreshAction?
    private var lastScrollToken = 0
    private var lastBottomExtra: CGFloat = -1
    private var lastColorScheme: ColorScheme?
    /// v6.40: обновления, отложенные до остановки прокрутки (палец/инерция).
    private var pendingGroups: [SmoothGroup]?
    private var pendingForceVisible = false
    private var flushTask: Task<Void, Never>?

    /// Идёт ли сейчас прокрутка: палец на экране, торможение или тап-удержание.
    private var isUserScrolling: Bool {
        guard let tv = tableView else { return false }
        return tv.isDragging || tv.isDecelerating || tv.isTracking
    }

    // MARK: Создание таблицы

    func makeTableView(host: SmoothListHost) -> UITableView {
        let tv = UITableView(frame: .zero, style: .plain)
        tv.backgroundColor = .clear
        tv.separatorStyle = .none
        tv.rowHeight = UITableView.automaticDimension
        tv.estimatedRowHeight = 96
        tv.sectionHeaderHeight = 0
        tv.sectionFooterHeight = 0
        tv.contentInsetAdjustmentBehavior = .automatic
        tv.keyboardDismissMode = .interactive
        tv.alwaysBounceVertical = true
        tv.delaysContentTouches = false
        tv.showsVerticalScrollIndicator = true
        tv.dataSource = self
        tv.delegate = self
        tv.register(UITableViewCell.self, forCellReuseIdentifier: reuseID)
        tv.register(NativeRowCell.self, forCellReuseIdentifier: nativeReuseID)
        if #available(iOS 26.0, *) {
            tv.topEdgeEffect.style = .soft
        }
        let refresh = UIRefreshControl()
        refresh.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        tv.refreshControl = refresh
        tableView = tv

        env = host.environmentSnapshot
        refreshAction = host.refreshValue
        lastColorScheme = host.colorSchemeValue
        lastScrollToken = host.scrollToken
        applyBottomExtra(host.effectiveBottomExtra, on: tv)
        apply(groups: host.groups, initial: true)
        return tv
    }

    // MARK: Обновление из SwiftUI

    func updateTableView(host: SmoothListHost) {
        env = host.environmentSnapshot
        refreshAction = host.refreshValue
        if let tv = tableView {
            applyBottomExtra(host.effectiveBottomExtra, on: tv)
        }
        let schemeChanged = lastColorScheme != host.colorSchemeValue
        lastColorScheme = host.colorSchemeValue
        if isUserScrolling {
            // v6.40: пока идёт прокрутка — НИКАКИХ переконфигураций и
            // performBatchUpdates (это и были микрозамирания на 120 Гц).
            // Запоминаем последние группы и применим их, когда всё встанет.
            pendingGroups = host.groups
            pendingForceVisible = pendingForceVisible || schemeChanged
            armFlush()
        } else {
            apply(groups: host.groups, initial: false, forceVisible: schemeChanged)
        }
        if host.scrollToken != lastScrollToken {
            lastScrollToken = host.scrollToken
            scroll(to: host.scrollToID, animated: host.scrollAnimated)
        }
    }

    // MARK: v6.40: отложенные обновления — только после остановки прокрутки

    private func flushPendingIfStopped() {
        guard !isUserScrolling, let groups = pendingGroups else { return }
        pendingGroups = nil
        let force = pendingForceVisible
        pendingForceVisible = false
        apply(groups: groups, initial: false, forceVisible: force)
    }

    /// Страховка на случай, когда прокрутка закончилась без делегат-колбэка
    /// (например, палец только коснулся экрана и ушёл — `isTracking` без драга).
    private func armFlush() {
        guard flushTask == nil else { return }
        flushTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 80_000_000)
            guard let self else { return }
            self.flushTask = nil
            if self.isUserScrolling {
                self.armFlush()
            } else {
                self.flushPendingIfStopped()
            }
        }
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { flushPendingIfStopped() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        flushPendingIfStopped()
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        flushPendingIfStopped()
    }

    func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
        // Возврат к началу — тоже не ждём конца инерции, чтобы применить отложенное.
        Task { @MainActor [weak self] in self?.flushPendingIfStopped() }
        return true
    }

    private func applyBottomExtra(_ extra: CGFloat, on tv: UITableView) {
        guard lastBottomExtra != extra else { return }
        lastBottomExtra = extra
        var inset = tv.contentInset
        inset.bottom = extra
        tv.contentInset = inset
        tv.verticalScrollIndicatorInsets.bottom = extra
    }

    // MARK: Группы → плоский список строк

    private static func flatten(_ groups: [SmoothGroup]) -> [SmoothFlatRow] {
        var result: [SmoothFlatRow] = []
        for group in groups {
            let rows = group.rows
            guard !rows.isEmpty else { continue }
            if let card = group.card {
                let count = rows.count
                for (index, row) in rows.enumerated() {
                    let first = index == 0
                    let last = index == count - 1
                    result.append(
                        SmoothFlatRow(
                            key: group.id + "/" + row.id,
                            row: row,
                            card: card,
                            first: first,
                            last: last,
                            divider: !first,
                            topPadding: first ? card.topSpacing : 0,
                            bottomPadding: last ? card.bottomSpacing : 0
                        )
                    )
                }
            } else {
                let count = rows.count
                for (index, row) in rows.enumerated() {
                    let first = index == 0
                    let last = index == count - 1
                    result.append(
                        SmoothFlatRow(
                            key: group.id + "/" + row.id,
                            row: row,
                            card: nil,
                            first: first,
                            last: last,
                            divider: false,
                            topPadding: first ? 0 : group.spacing,
                            bottomPadding: last ? group.bottomSpacing : 0
                        )
                    )
                }
            }
        }
        return result
    }

    private func apply(groups: [SmoothGroup], initial: Bool, forceVisible: Bool = false) {
        // v6.40: во время прокрутки таблицу не трогаем — ждём остановки.
        if !initial && isUserScrolling {
            pendingGroups = groups
            pendingForceVisible = pendingForceVisible || forceVisible
            armFlush()
            return
        }
        let newFlat = Self.flatten(groups)
        let newKeys = newFlat.map { $0.key }
        let newVersions = newFlat.map { $0.row.version }
        let oldKeys = keys
        flat = newFlat

        guard let tv = tableView else {
            keys = newKeys
            versions = newVersions
            return
        }

        if newKeys != oldKeys {
            let oldCount = oldKeys.count
            // Общий префикс и суффикс — верхние строки (в т.ч. поле поиска)
            // остаются на месте и не теряют фокус клавиатуры.
            var prefix = 0
            while prefix < oldCount && prefix < newKeys.count && oldKeys[prefix] == newKeys[prefix] {
                prefix += 1
            }
            var suffix = 0
            while suffix < (oldCount - prefix) && suffix < (newKeys.count - prefix)
                    && oldKeys[oldCount - 1 - suffix] == newKeys[newKeys.count - 1 - suffix] {
                suffix += 1
            }
            let deleteRange = prefix..<(oldCount - suffix)
            let insertRange = prefix..<(newKeys.count - suffix)
            keys = newKeys
            versions = newVersions

            if initial || oldCount == 0 {
                UIView.performWithoutAnimation {
                    tv.reloadData()
                }
                displayedVersion.removeAll()
                return
            }
            UIView.performWithoutAnimation {
                tv.performBatchUpdates({
                    if !deleteRange.isEmpty {
                        tv.deleteRows(at: deleteRange.map { IndexPath(row: $0, section: 0) }, with: .none)
                    }
                    if !insertRange.isEmpty {
                        tv.insertRows(at: insertRange.map { IndexPath(row: $0, section: 0) }, with: .none)
                    }
                }, completion: nil)
            }
            // Сдвинутые строки могли получить новую версию — обновим видимые.
            refreshVisible(tv, force: forceVisible)
            return
        }

        // Структура та же: обновляются только видимые строки с новой версией
        // (или «живые» строки без версии).
        for i in 0..<newVersions.count {
            versions[i] = newVersions[i]
        }
        refreshVisible(tv, force: forceVisible)
    }

    /// Переконфигурировать видимые ячейки: только те, у кого версия изменилась
    /// (или строка без версии — «живая»), без `reloadData` и без анимаций.
    private func refreshVisible(_ tv: UITableView, force: Bool) {
        let indexPaths = tv.indexPathsForVisibleRows ?? []
        guard !indexPaths.isEmpty else { return }
        var touched = false
        for ip in indexPaths {
            guard ip.row < flat.count else { continue }
            let item = flat[ip.row]
            let version = item.row.version
            if !force {
                let shown = displayedVersion[item.key]
                if !version.isEmpty && shown == version { continue }
            }
            if let cell = tv.cellForRow(at: ip) {
                configure(cell, at: ip)
                touched = true
            }
        }
        guard touched else { return }
        UIView.performWithoutAnimation {
            tv.performBatchUpdates(nil, completion: nil)
        }
    }

    // MARK: Настройка ячейки

    private func configure(_ cell: UITableViewCell, at indexPath: IndexPath) {
        guard indexPath.row < flat.count, let env else { return }
        let item = flat[indexPath.row]
        // v6.40: плотные списки — чистая UIKit-ячейка, без SwiftUI внутри.
        if let native = item.row.native, let nativeCell = cell as? NativeRowCell {
            nativeCell.configure(native,
                                 card: item.card,
                                 first: item.first,
                                 last: item.last,
                                 divider: item.divider,
                                 scheme: env.colorScheme,
                                 topPad: item.topPadding,
                                 bottomPad: item.bottomPadding)
            cell.backgroundColor = .clear
            cell.contentView.backgroundColor = .clear
            cell.layer.shouldRasterize = false
            cell.contentView.layer.shouldRasterize = false
            displayedVersion[item.key] = item.row.version
            return
        }
        let content = env.decorate(item.row.build()).id(item.key)
        if let card = item.card {
            cell.contentConfiguration = UIHostingConfiguration {
                SmoothCardCellView(style: card, first: item.first, last: item.last, divider: item.divider) {
                    content
                }
            }
            .margins(.all, 0)
        } else {
            cell.contentConfiguration = UIHostingConfiguration {
                content
                    .padding(.top, item.topPadding)
                    .padding(.bottom, item.bottomPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .margins(.all, 0)
        }
        cell.backgroundColor = .clear
        cell.contentView.backgroundColor = .clear
        cell.selectionStyle = .none
        // v6.40: никакой растрируемой тени/слоя у ячейки.
        cell.layer.shouldRasterize = false
        cell.contentView.layer.shouldRasterize = false
        displayedVersion[item.key] = item.row.version
    }

    // MARK: Прокрутка к строке

    private func scroll(to id: String?, animated: Bool) {
        guard let id, let tv = tableView else { return }
        guard let index = flat.firstIndex(where: { $0.row.id == id || $0.key == id }) else { return }
        let indexPath = IndexPath(row: index, section: 0)
        let count = flat.count
        DispatchQueue.main.async {
            guard indexPath.row < count else { return }
            tv.layoutIfNeeded()
            tv.scrollToRow(at: indexPath, at: .top, animated: animated)
        }
    }

    // MARK: Обновление жестом (UIRefreshControl)

    @objc private func handleRefresh(_ sender: UIRefreshControl) {
        guard let action = refreshAction else {
            sender.endRefreshing()
            return
        }
        Task { @MainActor in
            await action()
            sender.endRefreshing()
        }
    }

    // MARK: UITableViewDataSource / Delegate

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        flat.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let identifier = (indexPath.row < flat.count && flat[indexPath.row].row.native != nil) ? nativeReuseID : reuseID
        let cell = tableView.dequeueReusableCell(withIdentifier: identifier, for: indexPath)
        configure(cell, at: indexPath)
        return cell
    }

    // v6.40: тап по чистой UIKit-строке — действие строки (шторка/экран/правка).
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        guard indexPath.row < flat.count else { return }
        let item = flat[indexPath.row]
        tableView.deselectRow(at: indexPath, animated: false)
        item.row.native?.onTap?()
    }

    // v6.40: строки без действия (переключатель, поле ввода) не выделяются тапом.
    func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        guard indexPath.row < flat.count else { return nil }
        return flat[indexPath.row].row.native?.onTap == nil ? nil : indexPath
    }

    func tableView(_ tableView: UITableView, estimatedHeightForRowAt indexPath: IndexPath) -> CGFloat {
        guard indexPath.row < flat.count else { return 96 }
        return heights[flat[indexPath.row].key] ?? 96
    }

    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        guard indexPath.row < flat.count else { return }
        let height = cell.frame.height
        if height > 1 {
            heights[flat[indexPath.row].key] = height
        }
    }

    func tableView(_ tableView: UITableView, didEndDisplaying cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        guard indexPath.row < flat.count else { return }
        displayedVersion.removeValue(forKey: flat[indexPath.row].key)
    }
}

// MARK: - NativeScrollView: нативный UIScrollView для форм и маленьких экранов

/// Замена вертикального SwiftUI `ScrollView` на настоящий `UIScrollView` с
/// `UIHostingController` внутри. Поддерживает `.refreshable` (через окружение
/// SwiftUI), `keyboardDismissMode = .interactive`, `alwaysBounceVertical`,
/// soft-эффект верхнего края iOS 26 и нижний отступ под мини-плеер.
struct NativeScrollView<Content: View>: View {
    private let showsIndicators: Bool
    private let content: Content

    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var nextdns: NextDNSClient
    @EnvironmentObject var router: RouterClient
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @EnvironmentObject var route: RouteManager
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.refresh) private var refreshAction
    @ObservedObject private var player = MediaPlayer.shared

    init(showsIndicators: Bool = true, @ViewBuilder content: () -> Content) {
        self.showsIndicators = showsIndicators
        self.content = content()
    }

    var body: some View {
        let env = SmoothHostEnvironment(client: client, nextdns: nextdns, router: router,
                                        tools: tools, theme: theme, route: route,
                                        colorScheme: colorScheme)
        let bottom: CGFloat = (player.current == nil ? 0 : 86)
        return NativeScrollRepresentable(
            content: env.decorate(AnyView(content)),
            showsIndicators: showsIndicators,
            refreshAction: refreshAction,
            bottomExtra: bottom
        )
    }
}

private struct NativeScrollRepresentable: UIViewControllerRepresentable {
    let content: AnyView
    let showsIndicators: Bool
    let refreshAction: RefreshAction?
    let bottomExtra: CGFloat

    func makeUIViewController(context: Context) -> NativeScrollHostController {
        NativeScrollHostController(content: content, showsIndicators: showsIndicators)
    }

    func updateUIViewController(_ controller: NativeScrollHostController, context: Context) {
        controller.update(content: content, refreshAction: refreshAction, bottomExtra: bottomExtra)
    }
}

final class NativeScrollHostController: UIViewController, UIScrollViewDelegate {
    private let scrollView = UIScrollView()
    private let hosting: UIHostingController<AnyView>
    private let refresh = UIRefreshControl()
    private let indicatorDefault: Bool
    private var refreshAction: RefreshAction?
    private var bottomExtra: CGFloat = 0
    private var lastBottomExtra: CGFloat = -1
    /// v6.40: контент, пришедший во время прокрутки, — применим, когда всё встанет.
    private var pendingContent: AnyView?
    private var flushTask: Task<Void, Never>?

    private var isScrolling: Bool {
        scrollView.isDragging || scrollView.isDecelerating || scrollView.isTracking
    }

    init(content: AnyView, showsIndicators: Bool) {
        self.hosting = UIHostingController(rootView: content)
        self.indicatorDefault = showsIndicators
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        scrollView.backgroundColor = .clear
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        scrollView.showsVerticalScrollIndicator = indicatorDefault
        scrollView.keyboardDismissMode = .interactive
        scrollView.contentInsetAdjustmentBehavior = .automatic
        scrollView.delaysContentTouches = false
        scrollView.canCancelContentTouches = true
        if #available(iOS 26.0, *) {
            scrollView.topEdgeEffect.style = .soft
        }
        scrollView.delegate = self
        view.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        addChild(hosting)
        hosting.view.backgroundColor = .clear
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        hosting.sizingOptions = [.intrinsicContentSize]
        scrollView.addSubview(hosting.view)
        NSLayoutConstraint.activate([
            hosting.view.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            hosting.view.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            hosting.view.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor)
        ])
        hosting.didMove(toParent: self)

        refresh.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        scrollView.refreshControl = refresh
    }

    func update(content: AnyView, refreshAction: RefreshAction?, bottomExtra: CGFloat) {
        self.refreshAction = refreshAction
        // v6.40: во время прокрутки не пересобираем `rootView` — ждём остановки.
        if isScrolling {
            pendingContent = content
            armFlush()
        } else {
            hosting.rootView = content
            pendingContent = nil
        }
        if lastBottomExtra != bottomExtra {
            lastBottomExtra = bottomExtra
            var inset = scrollView.contentInset
            inset.bottom = bottomExtra
            scrollView.contentInset = inset
            scrollView.verticalScrollIndicatorInsets.bottom = bottomExtra
        }
    }

    // MARK: v6.40: не пересобирать `rootView` во время прокрутки

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { flushPendingContent() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        flushPendingContent()
    }

    private func flushPendingContent() {
        guard !isScrolling, let pending = pendingContent else { return }
        pendingContent = nil
        hosting.rootView = pending
    }

    /// Страховка на случай, когда прокрутка закончилась без делегат-колбэка
    /// (палец только коснулся экрана и ушёл — `isTracking` без драга).
    private func armFlush() {
        guard flushTask == nil else { return }
        flushTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 80_000_000)
            guard let self else { return }
            self.flushTask = nil
            if self.isScrolling {
                self.armFlush()
            } else {
                self.flushPendingContent()
            }
        }
    }

    @objc private func handleRefresh(_ sender: UIRefreshControl) {
        guard let action = refreshAction else {
            sender.endRefreshing()
            return
        }
        Task { @MainActor in
            await action()
            sender.endRefreshing()
        }
    }
}

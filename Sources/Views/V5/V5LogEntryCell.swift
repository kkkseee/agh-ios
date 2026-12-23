import UIKit

// MARK: - v6.20: UIKit-ячейки ленты Журнала
//
// Чистый UIKit без SwiftUI внутри ячеек (NetNewsWire 7 / Jar): все подвью
// создаются один раз в `init`, `apply` только присваивает текст/цвета/готовый
// UIImage, `prepareForReuse` сбрасывает картинку. Никаких hosting-view,
// распознавателей жестов SwiftUI и пересборки строк на каждом тике.

/// Капсульная плашка с текстом («Flint 4» / «NextDNS» / «С улицы», метка
/// маршрута): маленькие отступы внутри, скругление по высоте.
@MainActor
final class V5LogPillLabel: UILabel {
    var insets = UIEdgeInsets(top: 1, left: 4, bottom: 1, right: 4)

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        layer.masksToBounds = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func textRect(forBounds bounds: CGRect, limitedToNumberOfLines numberOfLines: Int) -> CGRect {
        let insetBounds = bounds.inset(by: insets)
        return super.textRect(forBounds: insetBounds, limitedToNumberOfLines: numberOfLines)
    }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: ceil(size.width) + insets.left + insets.right,
                      height: ceil(size.height) + insets.top + insets.bottom)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
    }
}

/// Одна строка ленты: иконка домена, имя, капсула источника, устройство
/// (кнопка), метка маршрута, правило/статус блокировки, время с датой,
/// тип/пинг. Паритет с прежней SwiftUI-строкой `V5LogRowContent`.
@MainActor
final class V5LogEntryCell: UICollectionViewListCell {
    private let iconBackground = UIView()
    private let iconView = UIImageView()
    private let globeView = UIImageView()
    private let domainLabel = UILabel()
    private let sourceLabel = V5LogPillLabel()
    private let deviceButton = UIButton(type: .system)
    private let badgeLabel = V5LogPillLabel()
    private let metaRow = UIStackView()
    private let ruleIcon = UIImageView()
    private let ruleLabel = UILabel()
    private let ruleRow = UIStackView()
    private let textStack = UIStackView()
    private let timeLabel = UILabel()
    private let detailLabel = UILabel()
    private let dotLabel = UILabel()
    private let pingLabel = UILabel()
    private let detailRow = UIStackView()
    private let trailingStack = UIStackView()
    private let spacer = UIView()
    private let mainRow = UIStackView()

    private var iconTask: Task<Void, Never>?
    private var iconRoot = ""
    /// Тап по имени устройства — открыть карточку устройства.
    var onDevice: (() -> Void)?

    static let domainFont = UIFont.systemFont(ofSize: 13, weight: .regular)
    static let domainBlockedFont = UIFont.systemFont(ofSize: 13, weight: .semibold)
    static let sourceFont = UIFont.systemFont(ofSize: 8.5, weight: .bold)
    static let deviceFont = UIFont.systemFont(ofSize: 10, weight: .regular)
    static let badgeFont = UIFont.systemFont(ofSize: 8, weight: .bold)
    static let ruleFont = UIFont.systemFont(ofSize: 9, weight: .regular)
    static let timeFont = UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
    static let smallMonoFont = UIFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .semibold)
    static let dotFont = UIFont.systemFont(ofSize: 8.5, weight: .semibold)

    override init(frame: CGRect) {
        super.init(frame: frame)
        configureViews()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func configureViews() {
        var bg = UIBackgroundConfiguration.listPlainCell()
        bg.backgroundColor = .secondarySystemGroupedBackground
        backgroundConfiguration = bg

        iconBackground.translatesAutoresizingMaskIntoConstraints = false
        iconBackground.backgroundColor = UIColor.secondaryLabel.withAlphaComponent(0.12)
        iconBackground.layer.cornerRadius = 24 * 0.24
        iconBackground.layer.cornerCurve = .continuous
        iconBackground.clipsToBounds = true

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentMode = .scaleAspectFit
        iconBackground.addSubview(iconView)

        globeView.translatesAutoresizingMaskIntoConstraints = false
        globeView.image = UIImage(systemName: "globe",
                                  withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .regular))
        globeView.tintColor = .secondaryLabel
        globeView.contentMode = .scaleAspectFit
        iconBackground.addSubview(globeView)

        NSLayoutConstraint.activate([
            iconBackground.widthAnchor.constraint(equalToConstant: 24),
            iconBackground.heightAnchor.constraint(equalToConstant: 24),
            iconView.leadingAnchor.constraint(equalTo: iconBackground.leadingAnchor, constant: 3),
            iconView.trailingAnchor.constraint(equalTo: iconBackground.trailingAnchor, constant: -3),
            iconView.topAnchor.constraint(equalTo: iconBackground.topAnchor, constant: 3),
            iconView.bottomAnchor.constraint(equalTo: iconBackground.bottomAnchor, constant: -3),
            globeView.centerXAnchor.constraint(equalTo: iconBackground.centerXAnchor),
            globeView.centerYAnchor.constraint(equalTo: iconBackground.centerYAnchor),
            globeView.widthAnchor.constraint(equalToConstant: 14),
            globeView.heightAnchor.constraint(equalToConstant: 14),
        ])

        domainLabel.font = V5LogEntryCell.domainFont
        domainLabel.textColor = .label
        domainLabel.lineBreakMode = .byTruncatingTail
        domainLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        sourceLabel.font = V5LogEntryCell.sourceFont
        sourceLabel.setContentHuggingPriority(.required, for: .horizontal)
        sourceLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        deviceButton.addTarget(self, action: #selector(deviceTapped), for: .touchUpInside)
        deviceButton.setImage(UIImage(systemName: "chevron.right",
                                      withConfiguration: UIImage.SymbolConfiguration(pointSize: 7, weight: .bold)),
                              for: .normal)
        deviceButton.semanticContentAttribute = .forceRightToLeft
        deviceButton.tintColor = .secondaryLabel
        deviceButton.setTitleColor(.secondaryLabel, for: .normal)
        deviceButton.titleLabel?.lineBreakMode = .byTruncatingTail
        deviceButton.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        deviceButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        badgeLabel.font = V5LogEntryCell.badgeFont
        badgeLabel.setContentHuggingPriority(.required, for: .horizontal)
        badgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        metaRow.axis = .horizontal
        metaRow.alignment = .center
        metaRow.spacing = 5
        [sourceLabel, deviceButton, badgeLabel].forEach { metaRow.addArrangedSubview($0) }

        ruleIcon.image = UIImage(systemName: "hand.raised.fill",
                                 withConfiguration: UIImage.SymbolConfiguration(pointSize: 7.5, weight: .bold))
        ruleIcon.tintColor = .systemRed
        ruleIcon.contentMode = .scaleAspectFit
        ruleIcon.setContentHuggingPriority(.required, for: .horizontal)
        ruleLabel.font = V5LogEntryCell.ruleFont
        ruleLabel.textColor = .systemRed
        ruleLabel.lineBreakMode = .byTruncatingTail
        ruleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        ruleRow.axis = .horizontal
        ruleRow.alignment = .center
        ruleRow.spacing = 3
        [ruleIcon, ruleLabel].forEach { ruleRow.addArrangedSubview($0) }

        textStack.axis = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2
        [domainLabel, metaRow, ruleRow].forEach { textStack.addArrangedSubview($0) }

        timeLabel.font = V5LogEntryCell.timeFont
        timeLabel.textColor = .secondaryLabel
        timeLabel.textAlignment = .right
        timeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        detailLabel.font = V5LogEntryCell.smallMonoFont
        detailLabel.textColor = .tertiaryLabel
        detailLabel.textAlignment = .right
        detailLabel.lineBreakMode = .byTruncatingTail
        dotLabel.font = V5LogEntryCell.dotFont
        dotLabel.textColor = .quaternaryLabel
        dotLabel.text = "·"
        pingLabel.font = V5LogEntryCell.smallMonoFont
        pingLabel.textAlignment = .right
        pingLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        detailRow.axis = .horizontal
        detailRow.alignment = .center
        detailRow.spacing = 3
        detailRow.setContentHuggingPriority(.required, for: .horizontal)
        detailRow.setContentCompressionResistancePriority(.required, for: .horizontal)
        [detailLabel, dotLabel, pingLabel].forEach { detailRow.addArrangedSubview($0) }

        trailingStack.axis = .vertical
        trailingStack.alignment = .trailing
        trailingStack.spacing = 2
        trailingStack.setContentHuggingPriority(.required, for: .horizontal)
        trailingStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        [timeLabel, detailRow].forEach { trailingStack.addArrangedSubview($0) }

        spacer.setContentHuggingPriority(UILayoutPriority(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(UILayoutPriority(1), for: .horizontal)

        mainRow.axis = .horizontal
        mainRow.alignment = .center
        mainRow.spacing = 9
        [iconBackground, textStack, spacer, trailingStack].forEach { mainRow.addArrangedSubview($0) }

        contentView.addSubview(mainRow)
        mainRow.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            mainRow.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            mainRow.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            mainRow.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 5),
            mainRow.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -5),
            mainRow.heightAnchor.constraint(greaterThanOrEqualToConstant: 34),
        ])
    }

    // MARK: Применение модели

    func apply(row: V5MergedRow, badgeText: String?, badgeTint: UIColor?, accent: UIColor) {
        domainLabel.text = row.domain
        domainLabel.font = row.blocked ? V5LogEntryCell.domainBlockedFont : V5LogEntryCell.domainFont
        domainLabel.textColor = row.blocked ? .systemRed : .label

        let sourceTint = V5LogEntryCell.sourceTint(row.source, accent: accent)
        sourceLabel.text = row.source
        sourceLabel.textColor = sourceTint
        sourceLabel.backgroundColor = V5LogEntryCell.badgeFill(sourceTint)

        deviceButton.setTitle(row.device, for: .normal)
        deviceButton.titleLabel?.font = V5LogEntryCell.deviceFont

        if let badgeText {
            badgeLabel.isHidden = false
            badgeLabel.text = badgeText
            let tint = badgeTint ?? accent
            badgeLabel.textColor = tint
            badgeLabel.backgroundColor = V5LogEntryCell.badgeFill(tint)
        } else {
            badgeLabel.isHidden = true
            badgeLabel.text = nil
        }

        if let rule = row.rule, !rule.isEmpty {
            ruleRow.isHidden = false
            ruleLabel.text = rule
        } else {
            ruleRow.isHidden = true
            ruleLabel.text = nil
        }

        timeLabel.text = row.timeWithDate

        let detail = row.detailText
        detailLabel.text = detail
        detailLabel.isHidden = detail == nil
        let ping = row.elapsedLabel
        pingLabel.text = ping
        pingLabel.isHidden = ping == nil
        pingLabel.textColor = V5LogEntryCell.elapsedTint(row.elapsedValue)
        dotLabel.isHidden = (detail == nil || ping == nil)

        applyIcon(root: row.iconRoot)
    }

    // MARK: Иконка домена

    private func applyIcon(root: String) {
        if root == iconRoot { return }
        iconTask?.cancel()
        iconTask = nil
        iconRoot = root
        if root.isEmpty {
            iconView.image = nil
            globeView.isHidden = false
            return
        }
        if let cached = DomainIconStore.shared.cachedImage(for: root) {
            iconView.image = cached
            globeView.isHidden = true
            return
        }
        iconView.image = nil
        globeView.isHidden = false
        iconTask = Task { [weak self] in
            let image = await DomainIconStore.shared.image(for: root)
            guard !Task.isCancelled else { return }
            guard let self, self.iconRoot == root else { return }
            if let image {
                self.iconView.image = image
                self.globeView.isHidden = true
            }
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        iconTask?.cancel()
        iconTask = nil
        iconRoot = ""
        iconView.image = nil
        globeView.isHidden = false
        onDevice = nil
    }

    @objc private func deviceTapped() {
        onDevice?()
    }

    // MARK: Цвета

    static func sourceTint(_ source: String, accent: UIColor) -> UIColor {
        switch source {
        case "NextDNS": return .systemBlue
        case "С улицы": return .systemTeal
        default: return accent
        }
    }

    /// Плотный оттенок плашки (цвет, заранее смешанный с фоном строки) —
    /// непрозрачный слой без полупрозрачного смешивания на GPU.
    static func badgeFill(_ tint: UIColor) -> UIColor {
        UIColor { traits in
            let base = UIColor.secondarySystemGroupedBackground.resolvedColor(with: traits)
            let top = tint.resolvedColor(with: traits)
            var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
            var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
            guard top.getRed(&r1, green: &g1, blue: &b1, alpha: &a1),
                  base.getRed(&r2, green: &g2, blue: &b2, alpha: &a2) else { return base }
            let f: CGFloat = 0.14
            return UIColor(red: r1 * f + r2 * (1 - f),
                           green: g1 * f + g2 * (1 - f),
                           blue: b1 * f + b2 * (1 - f),
                           alpha: 1)
        }
    }

    static func elapsedTint(_ value: Double?) -> UIColor {
        guard let value else { return .secondaryLabel }
        if value < 1 { return .secondaryLabel }
        if value < 50 { return .systemGreen }
        if value < 150 { return .systemOrange }
        return .systemRed
    }
}

// MARK: - Счётчик ленты (с живым тиком «обновлено HH:mm:ss»)

@MainActor
final class V5LogCounterCell: UICollectionViewListCell {
    private let dot = UIView()
    private let counterLabel = UILabel()
    private let tickLabel = UILabel()
    private let sourceLabel = UILabel()
    private let textStack = UIStackView()
    private let spacer = UIView()
    private let row = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundConfiguration = UIBackgroundConfiguration.clear()

        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.layer.cornerRadius = 3
        dot.backgroundColor = .systemGreen
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 6),
            dot.heightAnchor.constraint(equalToConstant: 6),
        ])

        counterLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        counterLabel.textColor = .secondaryLabel
        counterLabel.lineBreakMode = .byTruncatingTail
        tickLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .regular)
        tickLabel.textColor = .tertiaryLabel

        textStack.axis = .vertical
        textStack.alignment = .leading
        textStack.spacing = 0
        [counterLabel, tickLabel].forEach { textStack.addArrangedSubview($0) }

        sourceLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular)
        sourceLabel.textColor = .tertiaryLabel
        sourceLabel.textAlignment = .right
        sourceLabel.lineBreakMode = .byTruncatingTail
        sourceLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

        spacer.setContentHuggingPriority(UILayoutPriority(1), for: .horizontal)

        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 6
        [dot, textStack, spacer, sourceLabel].forEach { row.addArrangedSubview($0) }

        contentView.addSubview(row)
        row.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 2),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func apply(counterText: String, sourceSummary: String, isLive: Bool,
               tickAt: Date?, accent: UIColor) {
        counterLabel.text = counterText
        sourceLabel.text = sourceSummary
        dot.backgroundColor = isLive ? .systemGreen : .secondaryLabel
        setTick(date: tickAt, isLive: isLive)
    }

    /// Тик обновляется напрямую в ячейке (подписка на `V5LogTickModel`) —
    /// без пересборки снимка diffable data source.
    func setTick(date: Date?, isLive: Bool) {
        if isLive, let date {
            tickLabel.isHidden = false
            tickLabel.text = "обновлено \(ToolFormat.time(date))"
        } else {
            tickLabel.isHidden = true
            tickLabel.text = nil
        }
    }
}

// MARK: - Пустое состояние

@MainActor
final class V5LogEmptyCell: UICollectionViewListCell {
    private let messageLabel = UILabel()
    private let showAllButton = UIButton(type: .system)
    private let stack = UIStackView()
    var onShowAll: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundConfiguration = UIBackgroundConfiguration.clear()

        messageLabel.font = UIFont.systemFont(ofSize: 11)
        messageLabel.textColor = .secondaryLabel
        messageLabel.numberOfLines = 0

        showAllButton.setTitle("Показать все устройства", for: .normal)
        showAllButton.titleLabel?.font = UIFont.systemFont(ofSize: 11, weight: .semibold)
        showAllButton.contentHorizontalAlignment = .leading
        showAllButton.addTarget(self, action: #selector(showAllTapped), for: .touchUpInside)

        stack.axis = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        [messageLabel, showAllButton].forEach { stack.addArrangedSubview($0) }

        contentView.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 2),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func apply(text: String, canResetDevice: Bool, accent: UIColor) {
        messageLabel.text = text
        showAllButton.isHidden = !canResetDevice
        showAllButton.tintColor = accent
    }

    @objc private func showAllTapped() {
        onShowAll?()
    }
}

// MARK: - Низ ленты: «Подгружаю…» / «Повторить» / «Вся история загружена»

enum V5LogFooterMode {
    case loading
    case retry
    case done
}

@MainActor
final class V5LogFooterCell: UICollectionViewListCell {
    private let iconView = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let titleLabel = UILabel()
    private let captionLabel = UILabel()
    private let spacer = UIView()
    private let row = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundConfiguration = UIBackgroundConfiguration.clear()

        iconView.contentMode = .scaleAspectFit
        iconView.setContentHuggingPriority(.required, for: .horizontal)
        spinner.hidesWhenStopped = true
        spinner.transform = CGAffineTransform(scaleX: 0.7, y: 0.7)

        titleLabel.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
        captionLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        captionLabel.textColor = .secondaryLabel
        captionLabel.textAlignment = .right
        captionLabel.setContentHuggingPriority(.required, for: .horizontal)
        spacer.setContentHuggingPriority(UILayoutPriority(1), for: .horizontal)

        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 6
        [spinner, iconView, titleLabel, spacer, captionLabel].forEach { row.addArrangedSubview($0) }

        contentView.addSubview(row)
        row.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -6),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func apply(mode: V5LogFooterMode, loadMore: V5LogLoadMoreModel, accent: UIColor) {
        switch mode {
        case .done:
            spinner.stopAnimating()
            spinner.isHidden = true
            iconView.isHidden = false
            iconView.image = UIImage(systemName: "checkmark.circle",
                                     withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
            iconView.tintColor = .secondaryLabel
            titleLabel.text = "Вся история загружена"
            titleLabel.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
            titleLabel.textColor = .secondaryLabel
        case .loading:
            spinner.isHidden = false
            spinner.startAnimating()
            iconView.isHidden = true
            iconView.image = nil
            titleLabel.text = "Подгружаю историю…"
            titleLabel.font = UIFont.systemFont(ofSize: 11, weight: .semibold)
            titleLabel.textColor = .secondaryLabel
        case .retry:
            spinner.stopAnimating()
            spinner.isHidden = true
            iconView.isHidden = false
            iconView.image = UIImage(systemName: "arrow.clockwise",
                                     withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
            iconView.tintColor = accent
            titleLabel.text = "Повторить"
            titleLabel.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
            titleLabel.textColor = accent
        }
        captionLabel.text = loadMore.caption
        captionLabel.isHidden = loadMore.caption == nil
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        spinner.stopAnimating()
    }
}

// MARK: - Маячок автодогрузки (1 pt)

/// Невидимая ячейка высотой 1 pt: когда она появляется на экране
/// (`willDisplay`), лента просит следующую страницу истории.
@MainActor
final class V5LogSentinelCell: UICollectionViewListCell {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundConfiguration = UIBackgroundConfiguration.clear()
        isAccessibilityElement = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func preferredLayoutAttributesFitting(_ layoutAttributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        let attrs = super.preferredLayoutAttributesFitting(layoutAttributes)
        var frame = attrs.frame
        frame.size.height = 1
        attrs.frame = frame
        return attrs
    }
}

// MARK: - Заголовок-разделитель дня

/// «Сегодня · 22 декабря 2026» / «Вчера · 21 декабря 2026» / «20 декабря 2026»
/// тонкими линиями по бокам — supplementary header дня в списке.
@MainActor
final class V5LogDayHeaderView: UICollectionReusableView {
    private let leftLine = UIView()
    private let rightLine = UIView()
    private let titleLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        titleLabel.font = UIFont.systemFont(ofSize: 10.5, weight: .semibold)
        titleLabel.textColor = .secondaryLabel
        titleLabel.textAlignment = .center
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        leftLine.backgroundColor = UIColor.label.withAlphaComponent(0.10)
        rightLine.backgroundColor = UIColor.label.withAlphaComponent(0.10)

        [leftLine, rightLine, titleLabel].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            titleLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            titleLabel.centerXAnchor.constraint(equalTo: centerXAnchor),

            leftLine.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            leftLine.trailingAnchor.constraint(equalTo: titleLabel.leadingAnchor, constant: -8),
            leftLine.heightAnchor.constraint(equalToConstant: 0.7),
            leftLine.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),

            rightLine.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 8),
            rightLine.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            rightLine.heightAnchor.constraint(equalToConstant: 0.7),
            rightLine.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func apply(title: String) {
        titleLabel.text = title
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        titleLabel.text = nil
    }
}

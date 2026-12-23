import UIKit

// MARK: - v6.20–6.22: UIKit-ячейки ленты Журнала в стиле iOS 27
//
// Чистый UIKit без SwiftUI внутри ячеек (NetNewsWire 7 / Jar): все подвью
// создаются один раз в `init`, `apply` только присваивает текст/цвета/готовый
// UIImage, `prepareForReuse` сбрасывает картинку. Никаких hosting-view,
// распознавателей жестов SwiftUI и пересборки строк на каждом тике.
//
// v6.22: возвращён красивый вид строк 6.19 и поднят до эстетики iOS 27 —
// squircle-карточки дней (cornerCurve = .continuous, radius 21) рисует
// decoration-вью секции (`V5LogDayCardView`, без blur и теней на ячейках),
// скруглённая иконка домена 30×30 с тонкой рамкой, домен 15.5 pt semibold,
// время 12 pt monospacedDigit, аккуратные капсулы-пилюли высотой 20 pt,
// неполные hairline-разделители от края текста домена (54 pt), чистые шапки
// дней слева. Всё, что дорого (blur/shadowPath/onAppear/reloadData), — нет.

/// Палитра ленты Журнала: плотные адаптивные цвета без blur и полупрозрачных
/// слоёв на GPU (одна подложка на карточку дня — decoration-вью секции).
enum V5LogStyle {
    /// Плотная скруглённая карточка дня: почти белая в светлой теме,
    /// глубокий графит — в тёмной.
    static let cardFill = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.118, green: 0.125, blue: 0.157, alpha: 0.94)
            : UIColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.90)
    }
    /// Тонкий внешний контур карточки 0.5 pt с низкой непрозрачностью.
    static let cardStroke = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.09)
            : UIColor.black.withAlphaComponent(0.055)
    }
    /// Нейтральная мягкая заливка капсулы (устройство).
    static let pillNeutralFill = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.10)
            : UIColor.black.withAlphaComponent(0.055)
    }
    /// Мягкая подложка и рамка иконки домена.
    static let iconFill = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.075)
            : UIColor.black.withAlphaComponent(0.045)
    }
    static let iconStroke = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor.white.withAlphaComponent(0.12)
            : UIColor.black.withAlphaComponent(0.07)
    }
    /// Неполный hairline-разделитель внутри карточки.
    static let hairline = UIColor { traits in
        UIColor.label.resolvedColor(with: traits).withAlphaComponent(0.09)
    }
    /// 1 / displayScale: 0.5 pt на 2x, 0.33 pt на 3x.
    static let hairlineHeight: CGFloat = {
        let scale = UITraitCollection.current.displayScale
        return 1.0 / max(2.0, scale > 0 ? scale : 3.0)
    }()

    /// Плотный оттенок капсулы: цвет акцента/маршрута (10–12 %), заранее
    /// смешанный с подложкой карточки — один непрозрачный слой без альфы.
    static func pillFill(_ tint: UIColor) -> UIColor {
        UIColor { traits in
            let base = cardFill.resolvedColor(with: traits)
            let top = tint.resolvedColor(with: traits)
            var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
            var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
            guard top.getRed(&r1, green: &g1, blue: &b1, alpha: &a1),
                  base.getRed(&r2, green: &g2, blue: &b2, alpha: &a2) else { return base }
            let f: CGFloat = 0.12
            return UIColor(red: r1 * f + r2 * (1 - f),
                           green: g1 * f + g2 * (1 - f),
                           blue: b1 * f + b2 * (1 - f),
                           alpha: 1)
        }
    }
}

/// Капсульная плашка с текстом («Flint 4» / «NextDNS» / метка маршрута):
/// скругление строго по высоте (cornerCurve = .continuous), единая высота.
@MainActor
final class V5LogPillLabel: UILabel {
    var insets = UIEdgeInsets(top: 2, left: 7, bottom: 2, right: 7)

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        layer.masksToBounds = true
        layer.cornerCurve = .continuous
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

/// Одна строка ленты: иконка домена, имя, капсулы источника / устройства /
/// маршрута, правило/статус блокировки, время с датой, тип/пинг и неполный
/// hairline-разделитель снизу (скрыт у последней строки дня).
@MainActor
final class V5LogEntryCell: UICollectionViewListCell {
    private let iconBackground = UIView()
    private let iconFill = UIView()
    private let iconView = UIImageView()
    private let globeView = UIImageView()
    private let domainLabel = UILabel()
    private let sourceLabel = V5LogPillLabel()
    private let deviceButton = UIButton(type: .custom)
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
    private let separator = UIView()

    private var iconTask: Task<Void, Never>?
    private var iconRoot = ""
    /// Тап по имени устройства — открыть карточку устройства.
    var onDevice: (() -> Void)?

    // Размеры и типографика v6.22 (iOS 27: чётко, воздушно, единая сетка).
    static let domainFont = UIFont.systemFont(ofSize: 15.5, weight: .semibold)
    static let domainBlockedFont = UIFont.systemFont(ofSize: 15.5, weight: .bold)
    static let sourceFont = UIFont.systemFont(ofSize: 10.5, weight: .semibold)
    static let deviceFont = UIFont.systemFont(ofSize: 10.5, weight: .semibold)
    static let badgeFont = UIFont.systemFont(ofSize: 10.5, weight: .semibold)
    static let ruleFont = UIFont.systemFont(ofSize: 11.5, weight: .medium)
    static let timeFont = UIFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
    static let detailFont = UIFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
    static let dotFont = UIFont.systemFont(ofSize: 11.5, weight: .semibold)

    static let pillHeight: CGFloat = 20
    static let iconSize: CGFloat = 30
    static let iconRadius: CGFloat = 9.5
    static let horizontalInset: CGFloat = 14
    static let verticalInset: CGFloat = 12
    static let iconTextGap: CGFloat = 10
    /// Левый край текста домена внутри карточки: 14 + 30 + 10 = 54 pt.
    static let separatorInset: CGFloat = horizontalInset + iconSize + iconTextGap

    private static let domainParagraph: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        style.alignment = .natural
        return style
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        configureViews()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func configureViews() {
        // Подложку карточки дня рисует decoration-вью секции — ячейка прозрачна.
        backgroundConfiguration = UIBackgroundConfiguration.clear()

        iconBackground.translatesAutoresizingMaskIntoConstraints = false
        // Двойной слой без CGColor: внешний = тонкий контур 0.5 pt, внутренний =
        // мягкая подложка. Оба цвета динамические — меняют тему сами.
        iconBackground.backgroundColor = V5LogStyle.iconStroke
        iconBackground.layer.cornerRadius = Self.iconRadius
        iconBackground.layer.cornerCurve = .continuous
        iconBackground.clipsToBounds = true
        iconBackground.layer.masksToBounds = true

        iconFill.translatesAutoresizingMaskIntoConstraints = false
        iconFill.isUserInteractionEnabled = false
        iconFill.backgroundColor = V5LogStyle.iconFill
        iconFill.layer.cornerRadius = Self.iconRadius - 0.5
        iconFill.layer.cornerCurve = .continuous
        iconFill.layer.masksToBounds = true
        iconBackground.addSubview(iconFill)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentMode = .scaleAspectFit
        iconFill.addSubview(iconView)

        globeView.translatesAutoresizingMaskIntoConstraints = false
        globeView.image = UIImage(systemName: "globe",
                                  withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .medium))
        globeView.tintColor = .secondaryLabel
        globeView.contentMode = .scaleAspectFit
        iconFill.addSubview(globeView)

        NSLayoutConstraint.activate([
            iconBackground.widthAnchor.constraint(equalToConstant: Self.iconSize),
            iconBackground.heightAnchor.constraint(equalToConstant: Self.iconSize),
            iconFill.leadingAnchor.constraint(equalTo: iconBackground.leadingAnchor, constant: 0.5),
            iconFill.trailingAnchor.constraint(equalTo: iconBackground.trailingAnchor, constant: -0.5),
            iconFill.topAnchor.constraint(equalTo: iconBackground.topAnchor, constant: 0.5),
            iconFill.bottomAnchor.constraint(equalTo: iconBackground.bottomAnchor, constant: -0.5),
            iconView.leadingAnchor.constraint(equalTo: iconFill.leadingAnchor, constant: 4),
            iconView.trailingAnchor.constraint(equalTo: iconFill.trailingAnchor, constant: -4),
            iconView.topAnchor.constraint(equalTo: iconFill.topAnchor, constant: 4),
            iconView.bottomAnchor.constraint(equalTo: iconFill.bottomAnchor, constant: -4),
            globeView.centerXAnchor.constraint(equalTo: iconFill.centerXAnchor),
            globeView.centerYAnchor.constraint(equalTo: iconFill.centerYAnchor),
            globeView.widthAnchor.constraint(equalToConstant: 15),
            globeView.heightAnchor.constraint(equalToConstant: 15),
        ])

        domainLabel.font = Self.domainFont
        domainLabel.textColor = .label
        domainLabel.lineBreakMode = .byTruncatingTail
        domainLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        sourceLabel.font = Self.sourceFont
        sourceLabel.insets = UIEdgeInsets(top: 2, left: 7, bottom: 2, right: 7)
        sourceLabel.setContentHuggingPriority(.required, for: .horizontal)
        sourceLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        // Устройство — мягкая нейтральная капсула с шевроном (открывает карточку).
        var deviceConfig = UIButton.Configuration.plain()
        deviceConfig.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 7, bottom: 0, trailing: 6)
        deviceConfig.imagePadding = 2
        deviceConfig.imagePlacement = .trailing
        deviceConfig.image = UIImage(systemName: "chevron.right",
                                     withConfiguration: UIImage.SymbolConfiguration(pointSize: 6.5, weight: .bold))
        deviceConfig.titleLineBreakMode = .byTruncatingTail
        deviceConfig.baseForegroundColor = .secondaryLabel
        deviceConfig.background.backgroundColor = V5LogStyle.pillNeutralFill
        deviceConfig.background.cornerRadius = Self.pillHeight / 2
        deviceButton.configuration = deviceConfig
        deviceButton.tintColor = .secondaryLabel
        deviceButton.addTarget(self, action: #selector(deviceTapped), for: .touchUpInside)
        deviceButton.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        deviceButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        badgeLabel.font = Self.badgeFont
        badgeLabel.insets = UIEdgeInsets(top: 2, left: 7, bottom: 2, right: 7)
        badgeLabel.setContentHuggingPriority(.required, for: .horizontal)
        badgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        metaRow.axis = .horizontal
        metaRow.alignment = .center
        metaRow.spacing = 5
        [sourceLabel, deviceButton, badgeLabel].forEach { metaRow.addArrangedSubview($0) }
        NSLayoutConstraint.activate([
            sourceLabel.heightAnchor.constraint(equalToConstant: Self.pillHeight),
            deviceButton.heightAnchor.constraint(equalToConstant: Self.pillHeight),
            badgeLabel.heightAnchor.constraint(equalToConstant: Self.pillHeight),
        ])

        ruleIcon.image = UIImage(systemName: "hand.raised.fill",
                                 withConfiguration: UIImage.SymbolConfiguration(pointSize: 9, weight: .bold))
        ruleIcon.tintColor = .systemRed
        ruleIcon.contentMode = .scaleAspectFit
        ruleIcon.setContentHuggingPriority(.required, for: .horizontal)
        ruleLabel.font = Self.ruleFont
        ruleLabel.textColor = .systemRed
        ruleLabel.lineBreakMode = .byTruncatingTail
        ruleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        ruleRow.axis = .horizontal
        ruleRow.alignment = .center
        ruleRow.spacing = 4
        [ruleIcon, ruleLabel].forEach { ruleRow.addArrangedSubview($0) }

        textStack.axis = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2
        [domainLabel, metaRow, ruleRow].forEach { textStack.addArrangedSubview($0) }

        timeLabel.font = Self.timeFont
        timeLabel.textColor = .secondaryLabel
        timeLabel.textAlignment = .right
        timeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        timeLabel.setContentHuggingPriority(.required, for: .horizontal)

        detailLabel.font = Self.detailFont
        detailLabel.textColor = .tertiaryLabel
        detailLabel.textAlignment = .right
        detailLabel.lineBreakMode = .byTruncatingTail
        dotLabel.font = Self.dotFont
        dotLabel.textColor = .quaternaryLabel
        dotLabel.text = "·"
        pingLabel.font = Self.detailFont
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
        trailingStack.spacing = 1.5
        trailingStack.setContentHuggingPriority(.required, for: .horizontal)
        trailingStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        [timeLabel, detailRow].forEach { trailingStack.addArrangedSubview($0) }

        spacer.setContentHuggingPriority(UILayoutPriority(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(UILayoutPriority(1), for: .horizontal)

        mainRow.axis = .horizontal
        mainRow.alignment = .center
        mainRow.spacing = Self.iconTextGap
        [iconBackground, textStack, spacer, trailingStack].forEach { mainRow.addArrangedSubview($0) }

        // Неполный hairline-разделитель: от левого края текста домена (54 pt)
        // до правого края ячейки; у последней строки дня hidden = true.
        separator.translatesAutoresizingMaskIntoConstraints = false
        separator.backgroundColor = V5LogStyle.hairline

        contentView.addSubview(mainRow)
        contentView.addSubview(separator)
        mainRow.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            mainRow.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Self.horizontalInset),
            mainRow.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -Self.horizontalInset),
            mainRow.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Self.verticalInset),
            mainRow.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Self.verticalInset),
            mainRow.heightAnchor.constraint(greaterThanOrEqualToConstant: 36),
            separator.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Self.separatorInset),
            separator.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -Self.horizontalInset),
            separator.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            separator.heightAnchor.constraint(equalToConstant: V5LogStyle.hairlineHeight),
        ])
    }

    // MARK: Применение модели

    func apply(row: V5MergedRow, badgeText: String?, badgeTint: UIColor?, accent: UIColor, showsSeparator: Bool) {
        let font = row.blocked ? Self.domainBlockedFont : Self.domainFont
        let color: UIColor = row.blocked ? .systemRed : .label
        domainLabel.attributedText = NSAttributedString(string: row.domain, attributes: [
            .font: font,
            .foregroundColor: color,
            .kern: -0.2,
            .paragraphStyle: Self.domainParagraph,
        ])

        let sourceTint = Self.sourceTint(row.source, accent: accent)
        sourceLabel.text = row.source
        sourceLabel.textColor = sourceTint
        sourceLabel.backgroundColor = V5LogStyle.pillFill(sourceTint)

        var deviceTitle = AttributedString(row.device)
        deviceTitle.font = Self.deviceFont
        deviceTitle.foregroundColor = .secondaryLabel
        if var config = deviceButton.configuration {
            config.attributedTitle = deviceTitle
            deviceButton.configuration = config
        }
        deviceButton.accessibilityLabel = "Устройство \(row.device), открыть карточку"

        if let badgeText {
            badgeLabel.isHidden = false
            badgeLabel.text = badgeText
            let tint = badgeTint ?? accent
            badgeLabel.textColor = tint
            badgeLabel.backgroundColor = V5LogStyle.pillFill(tint)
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
        pingLabel.textColor = Self.elapsedTint(row.elapsedValue)
        dotLabel.isHidden = (detail == nil || ping == nil)

        separator.isHidden = !showsSeparator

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
        separator.isHidden = false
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

    static func elapsedTint(_ value: Double?) -> UIColor {
        guard let value else { return .secondaryLabel }
        if value < 1 { return .secondaryLabel }
        if value < 50 { return .systemGreen }
        if value < 150 { return .systemOrange }
        return .systemRed
    }
}

// MARK: - Карточка дня (decoration-вью секции)

/// Мягкая скруглённая карточка дня: одна на секцию, рисуется за ячейками
/// (cornerCurve = .continuous, radius 21, тонкий контур 0.5 pt, лёгкая
/// полупрозрачная подложка). Без blur и теней — 120 Гц не страдают.
@MainActor
final class V5LogDayCardView: UICollectionReusableView {
    static let elementKind = "V5LogDayCardView"
    static let cornerRadius: CGFloat = 21
    static let borderWidth: CGFloat = 0.5

    private let fillView = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        // Внешний слой — динамический контур 0.5 pt, внутренний — подложка
        // карточки. Оба цвета динамические (без CGColor и без пересборки
        // при смене темы); cornerCurve = .continuous выставляется один раз.
        backgroundColor = V5LogStyle.cardStroke
        layer.cornerRadius = Self.cornerRadius
        layer.cornerCurve = .continuous
        layer.masksToBounds = true

        fillView.isUserInteractionEnabled = false
        fillView.backgroundColor = V5LogStyle.cardFill
        fillView.layer.cornerRadius = Self.cornerRadius - Self.borderWidth
        fillView.layer.cornerCurve = .continuous
        fillView.layer.masksToBounds = true
        fillView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(fillView)
        NSLayoutConstraint.activate([
            fillView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.borderWidth),
            fillView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.borderWidth),
            fillView.topAnchor.constraint(equalTo: topAnchor, constant: Self.borderWidth),
            fillView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.borderWidth),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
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

        counterLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        counterLabel.textColor = .secondaryLabel
        counterLabel.lineBreakMode = .byTruncatingTail
        tickLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        tickLabel.textColor = .tertiaryLabel

        textStack.axis = .vertical
        textStack.alignment = .leading
        textStack.spacing = 0
        [counterLabel, tickLabel].forEach { textStack.addArrangedSubview($0) }

        sourceLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        sourceLabel.textColor = .tertiaryLabel
        sourceLabel.textAlignment = .right
        sourceLabel.lineBreakMode = .byTruncatingTail
        sourceLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

        spacer.setContentHuggingPriority(UILayoutPriority(1), for: .horizontal)

        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 7
        [dot, textStack, spacer, sourceLabel].forEach { row.addArrangedSubview($0) }

        contentView.addSubview(row)
        row.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 22),
            row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -22),
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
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

        messageLabel.font = UIFont.systemFont(ofSize: 12.5)
        messageLabel.textColor = .secondaryLabel
        messageLabel.numberOfLines = 0

        showAllButton.setTitle("Показать все устройства", for: .normal)
        showAllButton.titleLabel?.font = UIFont.systemFont(ofSize: 12.5, weight: .semibold)
        showAllButton.contentHorizontalAlignment = .leading
        showAllButton.addTarget(self, action: #selector(showAllTapped), for: .touchUpInside)

        stack.axis = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        [messageLabel, showAllButton].forEach { stack.addArrangedSubview($0) }

        contentView.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -22),
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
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

        titleLabel.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        captionLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        captionLabel.textColor = .secondaryLabel
        captionLabel.textAlignment = .right
        captionLabel.setContentHuggingPriority(.required, for: .horizontal)
        spacer.setContentHuggingPriority(UILayoutPriority(1), for: .horizontal)

        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 7
        [spinner, iconView, titleLabel, spacer, captionLabel].forEach { row.addArrangedSubview($0) }

        contentView.addSubview(row)
        row.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 22),
            row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -22),
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),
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
            titleLabel.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
            titleLabel.textColor = .secondaryLabel
        case .loading:
            spinner.isHidden = false
            spinner.startAnimating()
            iconView.isHidden = true
            iconView.image = nil
            titleLabel.text = "Подгружаю историю…"
            titleLabel.font = UIFont.systemFont(ofSize: 12.5, weight: .semibold)
            titleLabel.textColor = .secondaryLabel
        case .retry:
            spinner.stopAnimating()
            spinner.isHidden = true
            iconView.isHidden = false
            iconView.image = UIImage(systemName: "arrow.clockwise",
                                     withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
            iconView.tintColor = accent
            titleLabel.text = "Повторить"
            titleLabel.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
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

// MARK: - Заголовок дня (iOS grouped header)

/// «Сегодня · 23 декабря 2026» / «Вчера · 21 декабря 2026» / «20 декабря 2026» —
/// чистый заголовок слева над скруглённой карточкой дня: 13 pt semibold,
/// приглушённый цвет, 16 pt сверху и 7 pt до карточки (высота 39 pt).
@MainActor
final class V5LogDayHeaderView: UICollectionReusableView {
    static let topPadding: CGFloat = 16
    static let bottomPadding: CGFloat = 7
    static let titleFont = UIFont.systemFont(ofSize: 13, weight: .semibold)
    static let titleLineHeight: CGFloat = ceil(UIFont.systemFont(ofSize: 13, weight: .semibold).lineHeight)
    /// Высота шапки — её же получает верхний отступ decoration-карточки.
    static let preferredHeight: CGFloat = topPadding + titleLineHeight + bottomPadding

    private let titleLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        titleLabel.font = Self.titleFont
        titleLabel.textColor = .secondaryLabel
        titleLabel.textAlignment = .natural
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.preferredHeight),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6),
            titleLabel.centerYAnchor.constraint(equalTo: topAnchor, constant: Self.topPadding + Self.titleLineHeight / 2),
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

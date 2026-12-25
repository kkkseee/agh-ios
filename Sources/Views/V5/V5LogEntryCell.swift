import UIKit

// MARK: - v6.29: аккуратное переключение isHidden

/// Не трогать `isHidden`, если значение уже совпадает: переключение `isHidden`
/// у arranged-подвью `UIStackView` каждый раз запускает его layout, а `apply`
/// вызывается на каждом реюзе ячейки.
@MainActor
@inline(__always)
private func v5SetHidden(_ view: UIView, _ hide: Bool) {
    if view.isHidden != hide { view.isHidden = hide }
}

// MARK: - v6.20–6.24: UIKit-ячейки ленты Журнала в стиле iOS 27
//
// Чистый UIKit без SwiftUI внутри ячеек (NetNewsWire 7 / Jar): все подвью
// создаются один раз в `init`, `apply` только присваивает текст/цвета/готовый
// UIImage, `prepareForReuse` сбрасывает картинку. Никаких hosting-view,
// распознавателей жестов SwiftUI и пересборки строк на каждом тике.
//
// v6.22: squircle-карточки дней (decoration-вью секции `V5LogDayCardView`,
// без blur и теней на ячейках), скруглённая иконка домена 30×30, домен
// 15.5 pt semibold, время 12 pt monospacedDigit, капсулы-пилюли высотой 20 pt,
// неполные hairline-разделители от края текста домена.
//
// v6.24 (build 81): все размеры/цвета/шрифты приходят из `V5LogAppearance`
// (живой редактор вида): гарнитура и размеры шрифтов, 1/2 строки домена,
// «Широкий домен», шеврон `›`, форма/размер/цвет иконок, цвет текста
// запросов, акцент и заливка блокировок, избранные домены (★), цвет пинга по
// скорости, подсветка новых строк, стиль и цвета капсул/маршрутов, флаги.
// Текст и иконки в капсулах выровнены строго по центру (UILabel `drawText`
// центрирует строку по вертикали, устройство — своя `UIControl`-пилюля).

/// v6.25: оптическое центрирование текста в капсулах.
enum V5LogOptical {
    /// Сдвиг вниз, компенсирующий разницу между центром строки (lineHeight)
    /// и визуальной серединой заглавных букв (capHeight): ascender шрифта
    /// закладывает место под акценты/выносные элементы, из-за чего текст
    /// в капсуле казался выше центра на ~1 pt.
    static func capCenterShift(for font: UIFont) -> CGFloat {
        let lineHeight = font.lineHeight > 0 ? font.lineHeight : (font.ascender - font.descender)
        return lineHeight / 2 - font.ascender + font.capHeight / 2
    }
}

/// v6.25: UILabel, рисующий текст с оптическим центрированием по capHeight
/// (без полей и фона) — текст внутри стека капсулы устройства и маршрута.
@MainActor
class V5LogOpticalLabel: UILabel {
    override func textRect(forBounds bounds: CGRect, limitedToNumberOfLines numberOfLines: Int) -> CGRect {
        var rect = super.textRect(forBounds: bounds, limitedToNumberOfLines: numberOfLines)
        let f = font ?? UIFont.systemFont(ofSize: 10.5, weight: .semibold)
        rect.origin.y = bounds.midY - rect.height / 2 + V5LogOptical.capCenterShift(for: f)
        return rect
    }

    override func drawText(in rect: CGRect) {
        super.drawText(in: textRect(forBounds: rect, limitedToNumberOfLines: numberOfLines))
    }
}

/// Капсульная плашка с текстом («Flint 4» / «NextDNS» / метка маршрута):
/// скругление строго по высоте (cornerCurve = .continuous), единая высота,
/// текст по центру и по вертикали, и по горизонтали.
@MainActor
final class V5LogPillLabel: UILabel {
    var insets = UIEdgeInsets(top: 0, left: 7, bottom: 0, right: 7)

    override init(frame: CGRect) {
        super.init(frame: frame)
        // v6.27: без masksToBounds/clipsToBounds — фон и рамка слоя сами
        // скругляются по cornerRadius, а дочерних картинок для обрезки нет:
        // убираем лишний offscreen-композит на каждой капсуле.
        layer.cornerCurve = .continuous
        textAlignment = .center
        lineBreakMode = .byTruncatingTail
        baselineAdjustment = .alignCenters
        contentMode = .redraw
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func textRect(forBounds bounds: CGRect, limitedToNumberOfLines numberOfLines: Int) -> CGRect {
        let insetBounds = bounds.inset(by: insets)
        var rect = super.textRect(forBounds: insetBounds, limitedToNumberOfLines: numberOfLines)
        // v6.25: строго по горизонтальному центру капсулы (раньше `origin.x`
        // оставался левым краем insetBounds — текст прижимался влево) и по
        // оптическому центру заглавных букв по вертикали.
        rect.origin.x = bounds.midX - rect.width / 2
        let f = font ?? UIFont.systemFont(ofSize: 10.5, weight: .semibold)
        rect.origin.y = bounds.midY - rect.height / 2 + V5LogOptical.capCenterShift(for: f)
        return rect
    }

    override func drawText(in rect: CGRect) {
        super.drawText(in: textRect(forBounds: rect, limitedToNumberOfLines: numberOfLines))
    }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: ceil(size.width) + insets.left + insets.right,
                      height: ceil(size.height) + insets.top + insets.bottom)
    }

    private var lastRadiusHeight: CGFloat = -1

    override func layoutSubviews() {
        super.layoutSubviews()
        let h = bounds.height
        guard h != lastRadiusHeight else { return }
        lastRadiusHeight = h
        layer.cornerRadius = h / 2
    }
}

/// Капсула устройства (`iPhone Ler Ulitca ›`): своя `UIControl` вместо
/// `UIButton.Configuration` — текст и шеврон лежат в одной строке-стеке и
/// выровнены строго по центру капсулы (IMG_1715: текст был смещён).
@MainActor
final class V5LogDevicePill: UIControl {
    let label = V5LogOpticalLabel()
    let chevron = UIImageView()
    private let stack = UIStackView()
    var onTap: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        // v6.27: без masksToBounds — дочерних картинок у края нет (шеврон
        // с отступом 6 pt внутри скругления), фон и рамка скругляются сами.
        layer.cornerCurve = .continuous

        label.font = UIFont.systemFont(ofSize: 10.5, weight: .semibold)
        label.textColor = .secondaryLabel
        label.lineBreakMode = .byTruncatingTail
        label.textAlignment = .left
        label.baselineAdjustment = .alignCenters
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentHuggingPriority(.defaultHigh, for: .horizontal)

        chevron.image = UIImage(systemName: "chevron.right",
                                withConfiguration: UIImage.SymbolConfiguration(pointSize: 6.5, weight: .bold))
        chevron.tintColor = .secondaryLabel
        chevron.contentMode = .scaleAspectFit
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        chevron.setContentCompressionResistancePriority(.required, for: .horizontal)

        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 2
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        [label, chevron].forEach { stack.addArrangedSubview($0) }
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 7),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
            heightAnchor.constraint(equalToConstant: 20),
        ])

        addTarget(self, action: #selector(tapped), for: .touchUpInside)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var lastRadiusHeight: CGFloat = -1

    override func layoutSubviews() {
        super.layoutSubviews()
        let h = bounds.height
        guard h != lastRadiusHeight else { return }
        lastRadiusHeight = h
        layer.cornerRadius = h / 2
    }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.55 : 1 }
    }

    @objc private func tapped() {
        onTap?()
    }
}

// MARK: - v6.25: капсула метки маршрута (флаг отдельным UILabel)

/// Капсула метки маршрута: флаг-эмодзи (🇸🇪/🇫🇮/🇷🇺…) — отдельным компактным
/// UILabel рядом с текстом в UIStackView (`.center`), а не одной строкой:
/// эмодзи имеет другую высоту и baseline и ломал вертикальное центрирование
/// обычного текста («DIRECT», «SE #1»).
@MainActor
final class V5LogRouteBadgePill: UIView {
    private let stack = UIStackView()
    private let flagLabel = UILabel()
    private let textLabel = V5LogOpticalLabel()
    private let insetX: CGFloat = 7
    static let height: CGFloat = 20

    override init(frame: CGRect) {
        super.init(frame: frame)
        // v6.27: без masksToBounds — внутри только UILabel-ы без картинок,
        // фон и рамка скругляются по cornerRadius без offscreen-композита.
        layer.cornerCurve = .continuous
        isUserInteractionEnabled = false

        flagLabel.font = UIFont.systemFont(ofSize: 10, weight: .semibold)
        flagLabel.textColor = .secondaryLabel
        flagLabel.textAlignment = .center
        flagLabel.setContentHuggingPriority(.required, for: .horizontal)
        flagLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        flagLabel.isHidden = true

        textLabel.font = UIFont.systemFont(ofSize: 10.5, weight: .semibold)
        textLabel.textColor = .secondaryLabel
        textLabel.lineBreakMode = .byTruncatingTail
        textLabel.baselineAdjustment = .alignCenters
        textLabel.setContentHuggingPriority(.required, for: .horizontal)
        textLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 3
        stack.translatesAutoresizingMaskIntoConstraints = false
        [flagLabel, textLabel].forEach { stack.addArrangedSubview($0) }
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insetX),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -insetX),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 0),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: 0),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var lastRadiusHeight: CGFloat = -1

    override func layoutSubviews() {
        super.layoutSubviews()
        let h = bounds.height
        guard h != lastRadiusHeight else { return }
        lastRadiusHeight = h
        layer.cornerRadius = h / 2
    }

    /// v6.27: без вложенного Auto Layout (`systemLayoutSizeFitting`) —
    /// прямая арифметика O(1): флаг (если виден) + отступ стека + текст + поля.
    override var intrinsicContentSize: CGSize {
        let flagHidden = flagLabel.isHidden
        let flagWidth = flagHidden ? 0 : ceil(flagLabel.intrinsicContentSize.width)
        let textWidth = ceil(textLabel.intrinsicContentSize.width)
        let spacing = flagHidden ? 0 : stack.spacing
        return CGSize(width: ceil(flagWidth + spacing + textWidth) + insetX * 2,
                      height: Self.height)
    }

    /// Отделяет ведущий флаг-эмодзи (два regional indicator) от текста.
    /// v6.35: и ведущий обычный эмодзи-значок (`🏠 LOCAL`, `🔒 TS`) — тоже
    /// в отдельный `flagLabel`, чтобы текст рядом стоял ровно по оптическому
    /// центру капсулы, как с флагом страны.
    static func splitFlag(_ raw: String) -> (flag: String?, rest: String) {
        let scalars = raw.unicodeScalars
        var idx = scalars.startIndex
        var count = 0
        while idx < scalars.endIndex, count < 2 {
            let v = scalars[idx].value
            guard (0x1F1E6...0x1F1FF).contains(v) else { break }
            idx = scalars.index(after: idx)
            count += 1
        }
        if count == 2, idx < scalars.endIndex {
            let flag = String(raw[..<idx])
            let rest = String(raw[idx...]).trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty { return (flag, rest) }
        }
        // v6.35: 🏠 / 🔒 и подобные значки (без regional indicator).
        if let first = raw.first {
            let after = raw.index(after: raw.startIndex)
            let rest = String(raw[after...]).trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty, isLeadingGlyph(String(first)) {
                return (String(first), rest)
            }
        }
        return (nil, raw)
    }

    /// Эмодзи-пиктограмма (🏠, 🔒, 🕸️…), а не буква/цифра.
    private static func isLeadingGlyph(_ s: String) -> Bool {
        for u in s.unicodeScalars {
            let v = u.value
            if v == 0xFE0F || v == 0x200D { continue }
            if (0x1F000...0x1FAFF).contains(v) { return true }
            if (0x2600...0x27BF).contains(v) { return true }
        }
        return false
    }

    func apply(text: String?, tint: UIColor, palette: V5LogResolvedPalette,
               fillGroup: V5LogRGB? = nil) {
        guard let text, !text.isEmpty else {
            v5SetHidden(self, true)
            v5SetHidden(flagLabel, true)
            if flagLabel.text != nil { flagLabel.text = nil }
            if textLabel.text != nil { textLabel.text = nil }
            return
        }
        v5SetHidden(self, false)
        let parts = Self.splitFlag(text)
        let font = palette.capsuleFont
        if textLabel.font != font { textLabel.font = font }
        let flagFont = UIFont.systemFont(ofSize: max(9, font.pointSize - 0.5), weight: .semibold)
        if flagLabel.font != flagFont { flagLabel.font = flagFont }
        if flagLabel.text != parts.flag { flagLabel.text = parts.flag }
        v5SetHidden(flagLabel, parts.flag == nil)
        if textLabel.text != parts.rest { textLabel.text = parts.rest }
        if flagLabel.textColor != tint { flagLabel.textColor = tint }
        if textLabel.textColor != tint { textLabel.textColor = tint }
        // v6.26: свой фон капсулы маршрута (если задан), иначе обычная заливка.
        // v6.28: заливка и рамка — из готовой палитры (без v5LogMix на ячейку).
        let fill = palette.capsuleFill(tint: tint, group: fillGroup)
        if backgroundColor != fill { backgroundColor = fill }
        if let border = palette.capsuleBorder(tint: tint) {
            // v6.27: рамка — целый пиксель экрана (1 px), без субпикселя.
            let w = V5LogStyle.pixelBorderWidth(scale: traitCollection.displayScale)
            if layer.borderWidth != w { layer.borderWidth = w }
            if layer.borderColor != border.cgColor { layer.borderColor = border.cgColor }
        } else if layer.borderWidth != 0 {
            layer.borderWidth = 0
            layer.borderColor = nil
        }
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }
}

// MARK: - Ячейка строки

/// Одна строка ленты: иконка домена, имя, капсулы источника / устройства /
/// маршрута, правило/статус блокировки, время с датой, тип/пинг, шеврон `›`
/// и неполный hairline-разделитель снизу (скрыт у последней строки дня).
@MainActor
final class V5LogEntryCell: UICollectionViewListCell {
    private let rowFillView = UIView()
    private let iconBackground = UIView()
    private let iconFill = UIView()
    private let iconView = UIImageView()
    private let globeView = UIImageView()
    private let domainLabel = UILabel()
    private let sourceLabel = V5LogPillLabel()
    private let devicePill = V5LogDevicePill()
    private let badgePill = V5LogRouteBadgePill()
    private let metaRow = UIStackView()
    private let ruleIcon = UIImageView()
    private let ruleLabel = UILabel()
    private let ruleRow = UIStackView()
    private let textStack = UIStackView()
    private let timeLabel = UILabel()
    private let detailLabel = UILabel()
    private let dotLabel = UILabel()
    private let pingLabel = UILabel()
    /// v6.26: «· :443» — порт TCP-соединения, склеенного с DNS-строкой.
    private let portDotLabel = UILabel()
    private let portLabel = UILabel()
    private let detailRow = UIStackView()
    private let trailingStack = UIStackView()
    private let chevronView = UIImageView()
    private let spacer = UIView()
    private let wideSpacer = UIView()
    private let mainRow = UIStackView()
    private let wideTrailingRow = UIStackView()
    private let outerStack = UIStackView()
    private let separator = UIView()

    private var iconWidth: NSLayoutConstraint!
    private var iconHeight: NSLayoutConstraint!
    private var iconLeading: NSLayoutConstraint!
    private var iconTrailing: NSLayoutConstraint!
    private var iconTop: NSLayoutConstraint!
    private var iconBottom: NSLayoutConstraint!
    private var outerTop: NSLayoutConstraint!
    private var outerBottom: NSLayoutConstraint!
    private var separatorLeading: NSLayoutConstraint!

    private var iconTask: Task<Void, Never>?
    private var iconRoot = ""
    private var isWideLayout = false
    /// v6.27: вид и подпись формы последнего `apply` — ключ кэша высот
    /// (`preferredLayoutAttributesFitting`): быстрый скролл переиспользует
    /// готовую высоту без полного Auto Layout расчёта.
    private var currentAppearance: V5LogAppearance?
    private var layoutSignature = ""
    /// v6.28: подпись геометрии последнего `applyGeometry` — при реюзе с той же
    /// геометрией ~10 `NSLayoutConstraint.constant` не переписываются заново.
    private var lastGeometrySignature = ""
    /// Тап по имени устройства — открыть карточку устройства.
    var onDevice: (() -> Void)?

    // Базовая сетка v6.22 (размеры шрифтов/иконки — из `V5LogAppearance`).
    static let pillHeight: CGFloat = 20
    static let horizontalInset: CGFloat = 14
    static let verticalInset: CGFloat = 12
    static let iconTextGap: CGFloat = 10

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

        // Заливка заблокированной строки / подсветка новых строк (0 — скрыта).
        rowFillView.translatesAutoresizingMaskIntoConstraints = false
        rowFillView.isUserInteractionEnabled = false
        rowFillView.backgroundColor = .clear
        rowFillView.isHidden = true

        iconBackground.translatesAutoresizingMaskIntoConstraints = false
        iconBackground.layer.cornerCurve = .continuous
        iconBackground.clipsToBounds = true
        iconBackground.layer.masksToBounds = true

        iconFill.translatesAutoresizingMaskIntoConstraints = false
        iconFill.isUserInteractionEnabled = false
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
        // v6.31: глобус никогда не скрывается через isHidden — только alpha
        // (GPU-свойство, 0 пересчётов Auto Layout). Размер задан констрейнтами
        // 15×15 и от видимости не зависит.
        globeView.isHidden = false
        globeView.alpha = 1
        iconFill.addSubview(globeView)

        iconWidth = iconBackground.widthAnchor.constraint(equalToConstant: 30)
        iconHeight = iconBackground.heightAnchor.constraint(equalToConstant: 30)
        iconLeading = iconView.leadingAnchor.constraint(equalTo: iconFill.leadingAnchor, constant: 4)
        iconTrailing = iconView.trailingAnchor.constraint(equalTo: iconFill.trailingAnchor, constant: -4)
        iconTop = iconView.topAnchor.constraint(equalTo: iconFill.topAnchor, constant: 4)
        iconBottom = iconView.bottomAnchor.constraint(equalTo: iconFill.bottomAnchor, constant: -4)

        NSLayoutConstraint.activate([
            iconWidth, iconHeight,
            iconFill.leadingAnchor.constraint(equalTo: iconBackground.leadingAnchor, constant: 0.5),
            iconFill.trailingAnchor.constraint(equalTo: iconBackground.trailingAnchor, constant: -0.5),
            iconFill.topAnchor.constraint(equalTo: iconBackground.topAnchor, constant: 0.5),
            iconFill.bottomAnchor.constraint(equalTo: iconBackground.bottomAnchor, constant: -0.5),
            iconLeading, iconTrailing, iconTop, iconBottom,
            globeView.centerXAnchor.constraint(equalTo: iconFill.centerXAnchor),
            globeView.centerYAnchor.constraint(equalTo: iconFill.centerYAnchor),
            globeView.widthAnchor.constraint(equalToConstant: 15),
            globeView.heightAnchor.constraint(equalToConstant: 15),
        ])

        domainLabel.font = UIFont.systemFont(ofSize: 15.5, weight: .semibold)
        domainLabel.textColor = .label
        domainLabel.lineBreakMode = .byTruncatingTail
        domainLabel.numberOfLines = 1
        domainLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        sourceLabel.font = UIFont.systemFont(ofSize: 10.5, weight: .semibold)
        sourceLabel.insets = UIEdgeInsets(top: 0, left: 7, bottom: 0, right: 7)
        sourceLabel.setContentHuggingPriority(.required, for: .horizontal)
        sourceLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        badgePill.setContentHuggingPriority(.required, for: .horizontal)
        badgePill.setContentCompressionResistancePriority(.required, for: .horizontal)

        devicePill.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        devicePill.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        devicePill.onTap = { [weak self] in self?.deviceTapped() }

        metaRow.axis = .horizontal
        metaRow.alignment = .center
        metaRow.spacing = 5
        [sourceLabel, devicePill, badgePill].forEach { metaRow.addArrangedSubview($0) }
        NSLayoutConstraint.activate([
            sourceLabel.heightAnchor.constraint(equalToConstant: Self.pillHeight),
            badgePill.heightAnchor.constraint(equalToConstant: Self.pillHeight),
        ])

        ruleIcon.image = UIImage(systemName: "hand.raised.fill",
                                 withConfiguration: UIImage.SymbolConfiguration(pointSize: 9, weight: .bold))
        ruleIcon.tintColor = .systemRed
        ruleIcon.contentMode = .scaleAspectFit
        ruleIcon.setContentHuggingPriority(.required, for: .horizontal)
        ruleLabel.font = UIFont.systemFont(ofSize: 11.5, weight: .medium)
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

        timeLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        timeLabel.textColor = .secondaryLabel
        timeLabel.textAlignment = .right
        timeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        timeLabel.setContentHuggingPriority(.required, for: .horizontal)

        detailLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        detailLabel.textColor = .tertiaryLabel
        detailLabel.textAlignment = .right
        detailLabel.lineBreakMode = .byTruncatingTail
        // v6.27: длинная подпись «A · AAAA · HTTPS» уступает место домену.
        detailLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        dotLabel.font = UIFont.systemFont(ofSize: 11.5, weight: .semibold)
        dotLabel.textColor = .quaternaryLabel
        dotLabel.text = "·"
        pingLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        pingLabel.textAlignment = .right
        pingLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        portDotLabel.font = UIFont.systemFont(ofSize: 11.5, weight: .semibold)
        portDotLabel.textColor = .quaternaryLabel
        portDotLabel.text = "·"
        portDotLabel.isHidden = true
        portLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        portLabel.textColor = .tertiaryLabel
        portLabel.textAlignment = .right
        portLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        portLabel.isHidden = true
        detailRow.axis = .horizontal
        detailRow.alignment = .center
        detailRow.spacing = 3
        detailRow.setContentHuggingPriority(.required, for: .horizontal)
        detailRow.setContentCompressionResistancePriority(.required, for: .horizontal)
        [detailLabel, dotLabel, pingLabel, portDotLabel, portLabel].forEach { detailRow.addArrangedSubview($0) }

        trailingStack.axis = .vertical
        trailingStack.alignment = .trailing
        trailingStack.spacing = 1.5
        trailingStack.setContentHuggingPriority(.required, for: .horizontal)
        trailingStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        [timeLabel, detailRow].forEach { trailingStack.addArrangedSubview($0) }

        chevronView.image = UIImage(systemName: "chevron.right",
                                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold))
        chevronView.tintColor = .tertiaryLabel
        chevronView.contentMode = .scaleAspectFit
        chevronView.setContentHuggingPriority(.required, for: .horizontal)
        chevronView.setContentCompressionResistancePriority(.required, for: .horizontal)
        chevronView.isHidden = true

        spacer.setContentHuggingPriority(UILayoutPriority(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(UILayoutPriority(1), for: .horizontal)
        wideSpacer.setContentHuggingPriority(UILayoutPriority(1), for: .horizontal)
        wideSpacer.setContentCompressionResistancePriority(UILayoutPriority(1), for: .horizontal)

        mainRow.axis = .horizontal
        mainRow.alignment = .center
        mainRow.spacing = Self.iconTextGap
        [iconBackground, textStack, spacer, trailingStack, chevronView].forEach { mainRow.addArrangedSubview($0) }

        // v6.24: «Широкий домен» — время/пинг уезжают полосой под строку.
        wideTrailingRow.axis = .horizontal
        wideTrailingRow.alignment = .center
        wideTrailingRow.spacing = 4
        wideTrailingRow.addArrangedSubview(wideSpacer)
        wideTrailingRow.isHidden = true

        outerStack.axis = .vertical
        outerStack.alignment = .fill
        outerStack.spacing = 4
        [mainRow, wideTrailingRow].forEach { outerStack.addArrangedSubview($0) }
        outerStack.translatesAutoresizingMaskIntoConstraints = false

        separator.translatesAutoresizingMaskIntoConstraints = false
        separator.backgroundColor = UIColor.label.withAlphaComponent(0.09)

        contentView.addSubview(rowFillView)
        contentView.addSubview(outerStack)
        contentView.addSubview(separator)

        outerTop = outerStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Self.verticalInset)
        outerBottom = outerStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Self.verticalInset)
        separatorLeading = separator.leadingAnchor.constraint(equalTo: contentView.leadingAnchor,
                                                              constant: Self.horizontalInset + 30 + Self.iconTextGap)

        NSLayoutConstraint.activate([
            rowFillView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            rowFillView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            rowFillView.topAnchor.constraint(equalTo: contentView.topAnchor),
            rowFillView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            outerStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Self.horizontalInset),
            outerStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -Self.horizontalInset),
            outerTop, outerBottom,
            mainRow.heightAnchor.constraint(greaterThanOrEqualToConstant: 34),

            separatorLeading,
            separator.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -Self.horizontalInset),
            separator.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            separator.heightAnchor.constraint(equalToConstant: V5LogStyle.hairlineHeight),
        ])
    }

    // MARK: Применение модели

    func apply(row: V5MergedRow, badgeText: String?, badgeTint: UIColor?, accent: UIColor,
               showsSeparator: Bool, palette: V5LogResolvedPalette, isHighlighted: Bool) {
        applyGeometry(palette)
        let appearance = palette.appearance
        currentAppearance = appearance

        let blockedColor = palette.blocked
        let favorite = palette.favorite(for: row.domain)

        // Домен: шрифт / цвет / 1–2 строки / избранный ★.
        if domainLabel.numberOfLines != appearance.domainLines.lines {
            domainLabel.numberOfLines = appearance.domainLines.lines
        }
        let domainFont = row.blocked ? palette.domainBlockedFont : palette.domainFont
        let domainColor: UIColor
        if row.blocked {
            domainColor = blockedColor
        } else if let favorite {
            domainColor = favorite.uiColor
        } else {
            domainColor = palette.allowedText
        }
        if let favorite {
            // v6.27: NSAttributedString с общей paragraph — только для ★-доменов.
            let paragraph = Self.tailParagraph
            let attributes: [NSAttributedString.Key: Any] = [
                .font: domainFont,
                .foregroundColor: domainColor,
                .kern: -0.2,
                .paragraphStyle: paragraph,
            ]
            let text = NSMutableAttributedString(string: "★ ", attributes: [
                .font: palette.starFont,
                .foregroundColor: favorite.uiColor,
                .paragraphStyle: paragraph,
            ])
            text.append(NSAttributedString(string: row.domain, attributes: attributes))
            domainLabel.attributedText = text
        } else {
            // v6.27: обычный домен — без создания NSMutableParagraphStyle и
            // NSAttributedString на каждой ячейке при каждом реюзе.
            if domainLabel.attributedText != nil { domainLabel.attributedText = nil }
            if domainLabel.text != row.domain { domainLabel.text = row.domain }
            if domainLabel.font != domainFont { domainLabel.font = domainFont }
            if domainLabel.textColor != domainColor { domainLabel.textColor = domainColor }
            if domainLabel.lineBreakMode != .byTruncatingTail {
                domainLabel.lineBreakMode = .byTruncatingTail
            }
        }

        // Капсулы: источник, устройство, метка маршрута.
        // v6.28: заливка/рамка/цвета — из готовой палитры (без UITraitCollection
        // и v5LogMix на каждую ячейку).
        let sourceTint: UIColor
        if row.source == "С улицы", let custom = palette.routeColorRGB(for: row.source) {
            sourceTint = custom.uiColor
        } else {
            sourceTint = Self.sourceTint(row.source, accent: accent)
        }
        // v6.26: три отдельных тумблера показа капсул и свой фон каждой группы.
        v5SetHidden(sourceLabel, !appearance.showSourceCapsule)
        style(pill: sourceLabel, text: row.source, tint: sourceTint, palette: palette,
              group: appearance.sourceCapsuleColor)

        v5SetHidden(devicePill, !appearance.showDeviceCapsule)
        if devicePill.label.font != palette.capsuleFont { devicePill.label.font = palette.capsuleFont }
        if devicePill.label.text != row.device { devicePill.label.text = row.device }
        if devicePill.label.textColor != UIColor.secondaryLabel { devicePill.label.textColor = .secondaryLabel }
        if devicePill.chevron.tintColor != UIColor.secondaryLabel { devicePill.chevron.tintColor = .secondaryLabel }
        let deviceFill = palette.capsuleFill(tint: palette.neutralTint,
                                             group: appearance.deviceCapsuleColor)
        if devicePill.backgroundColor != deviceFill { devicePill.backgroundColor = deviceFill }
        if let border = palette.capsuleBorder(tint: appearance.deviceCapsuleColor?.uiColor ?? palette.neutralTint) {
            // v6.27: рамка — целый пиксель экрана.
            let w = V5LogStyle.pixelBorderWidth(scale: traitCollection.displayScale)
            if devicePill.layer.borderWidth != w { devicePill.layer.borderWidth = w }
            if devicePill.layer.borderColor != border.cgColor { devicePill.layer.borderColor = border.cgColor }
        } else if devicePill.layer.borderWidth != 0 {
            devicePill.layer.borderWidth = 0
            devicePill.layer.borderColor = nil
        }
        let deviceAX = "Устройство \(row.device), открыть карточку"
        if devicePill.accessibilityLabel != deviceAX { devicePill.accessibilityLabel = deviceAX }

        // v6.25: флаг-эмодзи и текст метки маршрута — отдельными UILabel в капсуле.
        // v6.29: выключенная капсула маршрута передаётся как nil — без лишнего
        // переключения isHidden у UIStackView.
        let shownBadgeText = appearance.showRouteCapsule ? badgeText : nil
        badgePill.apply(text: shownBadgeText, tint: badgeTint ?? accent, palette: palette,
                        fillGroup: appearance.routeCapsuleColor)

        // Правило блокировки.
        ruleIcon.tintColor = blockedColor
        ruleLabel.textColor = blockedColor
        ruleLabel.font = palette.ruleFont
        if let rule = row.rule, !rule.isEmpty {
            v5SetHidden(ruleRow, false)
            if ruleLabel.text != rule { ruleLabel.text = rule }
        } else {
            v5SetHidden(ruleRow, true)
            if ruleLabel.text != nil { ruleLabel.text = nil }
        }

        // Время, тип/пинг.
        if timeLabel.font != palette.captionFont { timeLabel.font = palette.captionFont }
        if timeLabel.text != row.timeWithDate { timeLabel.text = row.timeWithDate }
        if detailLabel.font != palette.captionStrongFont { detailLabel.font = palette.captionStrongFont }
        if pingLabel.font != palette.captionStrongFont { pingLabel.font = palette.captionStrongFont }
        if dotLabel.font != palette.captionStrongFont { dotLabel.font = palette.captionStrongFont }

        let detail = row.detailText
        if detailLabel.text != detail { detailLabel.text = detail }
        v5SetHidden(detailLabel, detail == nil)
        // v6.28: готовая подпись пинга из строки (без String(format:) на ячейку).
        let ping = row.elapsedText ?? row.elapsedLabel
        if pingLabel.text != ping { pingLabel.text = ping }
        v5SetHidden(pingLabel, ping == nil)
        let pingColor = appearance.pingColor(for: row.elapsedValue)
        if pingLabel.textColor != pingColor { pingLabel.textColor = pingColor }
        v5SetHidden(dotLabel, detail == nil || ping == nil)
        // v6.26: «A · 0.8 мс · :443» — склеенная с DNS-строкой TCP-подпись.
        if portDotLabel.font != palette.captionStrongFont { portDotLabel.font = palette.captionStrongFont }
        if portLabel.font != palette.captionStrongFont { portLabel.font = palette.captionStrongFont }
        if let port = row.mergedPort, appearance.mergeDnsAndTcp {
            if portLabel.text != port { portLabel.text = port }
            v5SetHidden(portLabel, false)
            v5SetHidden(portDotLabel, detail == nil && ping == nil)
        } else {
            if portLabel.text != nil { portLabel.text = nil }
            v5SetHidden(portLabel, true)
            v5SetHidden(portDotLabel, true)
        }

        // Разделитель.
        if separator.backgroundColor != palette.hairline { separator.backgroundColor = palette.hairline }
        v5SetHidden(separator, !showsSeparator || appearance.lineOpacity <= 0.002)

        // Заливка строки: подсветка новой строки важнее заливки блокировки.
        if isHighlighted && appearance.highlightNewRows {
            v5SetHidden(rowFillView, false)
            let fill = accent.withAlphaComponent(0.16)
            if rowFillView.backgroundColor != fill { rowFillView.backgroundColor = fill }
        } else if row.blocked && appearance.blockedRowFill > 0.001 {
            v5SetHidden(rowFillView, false)
            let fill = blockedColor.withAlphaComponent(CGFloat(appearance.blockedRowFill))
            if rowFillView.backgroundColor != fill { rowFillView.backgroundColor = fill }
        } else {
            v5SetHidden(rowFillView, true)
            if rowFillView.backgroundColor != UIColor.clear { rowFillView.backgroundColor = .clear }
        }

        applyIcon(root: row.iconRoot)
        // v6.27: подпись формы строки для кэша высот — меняется только когда
        // высота действительно может измениться.
        let trailingDetail = !(detailLabel.isHidden && pingLabel.isHidden
            && portLabel.isHidden && dotLabel.isHidden)
        layoutSignature = Self.makeLayoutSignature(appearance: appearance,
                                               ruleHidden: ruleRow.isHidden,
                                               sourceHidden: sourceLabel.isHidden,
                                               deviceHidden: devicePill.isHidden,
                                               badgeHidden: badgePill.isHidden,
                                               trailingDetail: trailingDetail)
    }

    /// v6.27: одна общая paragraph-стиль для ★-доменов — не создаётся на ячейку.
    private static let tailParagraph: NSParagraphStyle = {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        p.alignment = .natural
        return p
    }()

    private static func makeLayoutSignature(appearance: V5LogAppearance,
                                        ruleHidden: Bool,
                                        sourceHidden: Bool,
                                        deviceHidden: Bool,
                                        badgeHidden: Bool,
                                        trailingDetail: Bool) -> String {
        "\(appearance.fontDesign.rawValue)|\(appearance.domainFontSize)|\(appearance.captionFontSize)|\(appearance.domainLines.rawValue)|\(appearance.wideDomainLayout ? 1 : 0)|\(appearance.rowSpacing)|\(appearance.iconSize)|\(appearance.iconShape.rawValue)|\(appearance.showSourceCapsule ? 1 : 0)|\(appearance.showDeviceCapsule ? 1 : 0)|\(appearance.showRouteCapsule ? 1 : 0)|\(appearance.showLocalCapsule ? 1 : 0)|\(appearance.showTsCapsule ? 1 : 0)|\(appearance.showChevron ? 1 : 0)|\(ruleHidden ? 0 : 1)|\(sourceHidden ? 0 : 1)|\(deviceHidden ? 0 : 1)|\(badgeHidden ? 0 : 1)|\(trailingDetail ? 1 : 0)"
    }

    private func style(pill: V5LogPillLabel, text: String, tint: UIColor, palette: V5LogResolvedPalette,
                       group: V5LogRGB? = nil) {
        if pill.font != palette.capsuleFont { pill.font = palette.capsuleFont }
        if pill.text != text { pill.text = text }
        if pill.textColor != tint { pill.textColor = tint }
        let fill = palette.capsuleFill(tint: tint, group: group)
        if pill.backgroundColor != fill { pill.backgroundColor = fill }
        if let border = palette.capsuleBorder(tint: group?.uiColor ?? tint) {
            // v6.27: рамка — целый пиксель экрана.
            let w = V5LogStyle.pixelBorderWidth(scale: traitCollection.displayScale)
            if pill.layer.borderWidth != w { pill.layer.borderWidth = w }
            if pill.layer.borderColor != border.cgColor { pill.layer.borderColor = border.cgColor }
        } else if pill.layer.borderWidth != 0 {
            pill.layer.borderWidth = 0
            pill.layer.borderColor = nil
        }
    }

    // MARK: Геометрия из настроек вида

    private func applyGeometry(_ palette: V5LogResolvedPalette) {
        // v6.28: при реюзе ячейки с той же геометрией не переписываем ~10
        // NSLayoutConstraint.constant и не дёргаем лишний ре-лейаут.
        guard lastGeometrySignature != palette.geometrySignature else { return }
        lastGeometrySignature = palette.geometrySignature
        let appearance = palette.appearance
        let size = CGFloat(appearance.iconSize)
        iconWidth.constant = size
        iconHeight.constant = size

        let shape = appearance.iconShape
        let hidden = shape == .hidden
        v5SetHidden(iconBackground, hidden)
        let inner: CGFloat = shape == .plain ? 0 : 4
        iconLeading.constant = inner
        iconTrailing.constant = -inner
        iconTop.constant = inner
        iconBottom.constant = -inner

        let radius: CGFloat
        switch shape {
        case .squircle: radius = size * 0.32
        case .circle: radius = size / 2
        case .plain, .hidden: radius = 0
        }
        iconBackground.layer.cornerRadius = radius
        iconFill.layer.cornerRadius = shape == .squircle ? max(0, radius - 0.5) : radius
        if shape == .plain || hidden {
            iconBackground.backgroundColor = .clear
            iconFill.backgroundColor = .clear
        } else {
            iconBackground.backgroundColor = palette.iconStroke
            iconFill.backgroundColor = palette.iconFill
        }

        outerTop.constant = CGFloat(appearance.rowSpacing)
        outerBottom.constant = -CGFloat(appearance.rowSpacing)
        separatorLeading.constant = appearance.separatorInset
        v5SetHidden(chevronView, !appearance.showChevron)

        applyWideLayout(appearance.wideDomainLayout)
    }

    /// «Широкий домен»: `trailingStack` (время + тип/пинг) переезжает под строку.
    private func applyWideLayout(_ wide: Bool) {
        guard wide != isWideLayout else { return }
        isWideLayout = wide
        if wide {
            trailingStack.removeFromSuperview()
            wideTrailingRow.addArrangedSubview(trailingStack)
            v5SetHidden(wideTrailingRow, false)
        } else {
            trailingStack.removeFromSuperview()
            v5SetHidden(wideTrailingRow, true)
            let insertAt = max(0, mainRow.arrangedSubviews.count - 1)
            mainRow.insertArrangedSubview(trailingStack, at: insertAt)
        }
    }

    // MARK: Иконка домена

    /// v6.31: показать/скрыть глобус-заглушку через `alpha` (GPU), а не
    /// `isHidden` (переключал бы layout вложенного `iconFill` на каждом кадре
    /// докачки иконок во время прокрутки).
    @inline(__always)
    private func setGlobeVisible(_ visible: Bool) {
        let target: CGFloat = visible ? 1 : 0
        if globeView.alpha != target { globeView.alpha = target }
    }

    private func applyIcon(root: String) {
        if root == iconRoot { return }
        // v6.29: замер поиска иконки (RAM-кэш O(1), без TrackerLookup/диска на main).
        let span = V5LogHitchMonitor.beginSpan("iconLookup")
        defer { V5LogHitchMonitor.endSpan("iconLookup", start: span) }
        iconTask?.cancel()
        iconTask = nil
        iconRoot = root
        if root.isEmpty {
            if iconView.image != nil { iconView.image = nil }
            setGlobeVisible(true)
            return
        }
        if let cached = DomainIconStore.shared.cachedImage(for: root) {
            if iconView.image !== cached { iconView.image = cached }
            setGlobeVisible(false)
            return
        }
        if iconView.image != nil { iconView.image = nil }
        setGlobeVisible(true)
        iconTask = Task { [weak self] in
            let image = await DomainIconStore.shared.image(for: root)
            guard !Task.isCancelled else { return }
            guard let self, self.iconRoot == root else { return }
            if let image {
                V5LogHitchMonitor.shared.mark("icon")
                self.iconView.image = image
                self.setGlobeVisible(false)
            }
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        iconTask?.cancel()
        iconTask = nil
        iconRoot = ""
        iconView.image = nil
        setGlobeVisible(true)
        onDevice = nil
        v5SetHidden(separator, false)
        v5SetHidden(rowFillView, true)
    }

    private func deviceTapped() {
        onDevice?()
    }

    // MARK: v6.27: кэш высоты строки

    private static var heightCache: [String: CGFloat] = [:]

    override func preferredLayoutAttributesFitting(_ layoutAttributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        // Кэш только для стандартной однострочной (не wide) раскладки:
        // 2 строки домена и «Широкий домен» зависят от переноса — штатный расчёт.
        guard let appearance = currentAppearance,
              appearance.domainLines == .one,
              !appearance.wideDomainLayout,
              !layoutSignature.isEmpty else {
            // v6.31: спан только вокруг реального вызова super (2 строки/
            // wide/без вида), а не на каждом попадании в кэш.
            let span = V5LogHitchMonitor.beginSpan("preferredLayout")
            defer { V5LogHitchMonitor.endSpan("preferredLayout", start: span) }
            return super.preferredLayoutAttributesFitting(layoutAttributes)
        }
        let width = layoutAttributes.size.width
        let key = "\(layoutSignature)|\(Int((width * 100).rounded()))"
        if let cached = Self.heightCache[key] {
            let attrs = layoutAttributes.copy() as! UICollectionViewLayoutAttributes
            attrs.frame.size.height = cached
            return attrs
        }
        // v6.31: промах кэша — единственный тяжёлый Auto Layout расчёт здесь.
        let span = V5LogHitchMonitor.beginSpan("preferredLayout")
        let attrs = super.preferredLayoutAttributesFitting(layoutAttributes)
        V5LogHitchMonitor.endSpan("preferredLayout", start: span)
        if Self.heightCache.count > 512 { Self.heightCache.removeAll(keepingCapacity: true) }
        Self.heightCache[key] = attrs.frame.size.height
        return attrs
    }

    // MARK: Цвета

    static func sourceTint(_ source: String, accent: UIColor) -> UIColor {
        switch source {
        case "NextDNS": return .systemBlue
        case "С улицы": return .systemTeal
        default: return accent
        }
    }
}

/// Общие дешёвые константы ленты (без динамических цветов на ячейках).
enum V5LogStyle {
    /// 1 / displayScale: 0.5 pt на 2x, 0.33 pt на 3x.
    static let hairlineHeight: CGFloat = {
        let scale = UITraitCollection.current.displayScale
        return 1.0 / max(2.0, scale > 0 ? scale : 3.0)
    }()

    /// v6.27: толщина рамки капсул — целое число пикселей экрана
    /// (1 px: 0.5 pt на 2x, 0.33 pt на 3x) без субпиксельного сглаживания.
    static func pixelBorderWidth(scale: CGFloat) -> CGFloat {
        let s = scale > 0 ? scale : 3.0
        return 1.0 / max(2.0, s)
    }
}

// MARK: - Карточка дня (decoration-вью секции)

/// Мягкая скруглённая карточка дня: одна на секцию, рисуется за ячейками
/// (cornerCurve = .continuous, радиус/подложка/контур — из `V5LogCardStyle`,
/// который обновляет координатор). Без blur и теней — 120 Гц не страдают.
@MainActor
final class V5LogDayCardView: UICollectionReusableView {
    static let elementKind = "V5LogDayCardView"

    private var lastStyle: V5LogCardStyle?

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerCurve = .continuous
        // v6.32: у decoration-фона целого дня нет дочерних subviews —
        // masksToBounds = true вместе с cornerRadius + borderWidth вызывал
        // offscreen render pass на каждом кадре 120 Гц. Без маски фон и
        // контур по-прежнему рисуются скруглёнными (cornerRadius применяется
        // и к backgroundColor/border, маска клипует только sublayers).
        layer.masksToBounds = false
        backgroundColor = .clear
        apply(style: V5LogStyleRuntime.cardStyle)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func apply(style: V5LogCardStyle) {
        guard style != lastStyle else { return }
        lastStyle = style
        layer.cornerRadius = style.cornerRadius
        backgroundColor = style.fillColor
        layer.borderWidth = style.strokeWidth
        layer.borderColor = style.strokeWidth > 0 ? style.strokeColor.cgColor : nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        apply(style: V5LogStyleRuntime.cardStyle)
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
    /// v6.26: страница ok, но новых строк устройства в ней не было — честная
    /// кнопка «Загрузить ещё» (не ошибка).
    case more
    /// v6.28: статуса нет (низ ленты — только невидимый маячок автодогрузки) —
    /// ячейка схлопывается в 0 высоты, чтобы футер мог жить в снимке постоянно
    /// и менять режим через `reconfigureItems` без структурной перестройки.
    case idle
}

@MainActor
final class V5LogFooterCell: UICollectionViewListCell {
    private let iconView = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let titleLabel = UILabel()
    private let captionLabel = UILabel()
    private let spacer = UIView()
    private let row = UIStackView()
    private var rowTop: NSLayoutConstraint!
    private var rowBottom: NSLayoutConstraint!
    /// v6.28: режим `.idle` — ячейка футера схлопывается в 1 pt.
    private var isIdleMode = false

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
        rowTop = row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6)
        rowBottom = row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 22),
            row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -22),
            rowTop, rowBottom,
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func apply(mode: V5LogFooterMode, loadMore: V5LogLoadMoreModel, accent: UIColor) {
        if mode == .idle {
            isIdleMode = true
            spinner.stopAnimating()
            spinner.isHidden = true
            iconView.isHidden = true
            iconView.image = nil
            titleLabel.isHidden = true
            titleLabel.text = nil
            captionLabel.isHidden = true
            captionLabel.text = nil
            rowTop.constant = 0
            rowBottom.constant = 0
            return
        }
        isIdleMode = false
        titleLabel.isHidden = false
        rowTop.constant = 6
        rowBottom.constant = -10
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
        case .more:
            spinner.stopAnimating()
            spinner.isHidden = true
            iconView.isHidden = false
            iconView.image = UIImage(systemName: "arrow.down.circle",
                                     withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
            iconView.tintColor = accent
            titleLabel.text = "Загрузить ещё"
            titleLabel.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
            titleLabel.textColor = accent
        case .idle:
            break
        }
        captionLabel.text = loadMore.caption
        captionLabel.isHidden = loadMore.caption == nil
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        spinner.stopAnimating()
    }

    override func preferredLayoutAttributesFitting(_ layoutAttributes: UICollectionViewLayoutAttributes) -> UICollectionViewLayoutAttributes {
        let attrs = super.preferredLayoutAttributesFitting(layoutAttributes)
        if isIdleMode {
            var frame = attrs.frame
            frame.size.height = 1
            attrs.frame = frame
        }
        return attrs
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

/// «Сегодня · 23 декабря 2026» / «Вчера · 21 декабря 2026» / «20 декабря 2026»
/// (v6.26: с счётчиком «· 25 запр. · 2 блок.», если включён тумблер в редакторе
/// вида). По умолчанию — по центру, жирнее (`semibold`) и ярче (основной `.label`),
/// с тонкими линиями по бокам (`─── 14 декабря 2026 ───`). Полная настройка
/// (выравнивание, размер 12–17 pt, жирность, цвет, линии) — из `V5LogAppearance`.
@MainActor
final class V5LogDayHeaderView: UICollectionReusableView {
    static let topPadding: CGFloat = 16
    static let bottomPadding: CGFloat = 7
    static let sideInset: CGFloat = 6
    static let lineHeight: CGFloat = 0.7

    /// Высота шапки под данный вид — её же получает верхний отступ decoration-карточки.
    static func height(for appearance: V5LogAppearance) -> CGFloat {
        topPadding + ceil(appearance.dayHeaderFont.lineHeight) + bottomPadding
    }

    /// Высота по умолчанию (13 pt semibold — как в 6.24).
    static let preferredHeight: CGFloat = height(for: .defaultAppearance(forDark: false))

    private let titleLabel = UILabel()
    private let leftLine = UIView()
    private let rightLine = UIView()
    private let row = UIStackView()
    private var heightConstraint: NSLayoutConstraint!
    /// v6.24: id секции дня — чтобы координатор мог обновить счётчик в шапке
    /// без пересоздания вью.
    var sectionID: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        titleLabel.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .label
        titleLabel.textAlignment = .center
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.numberOfLines = 1
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        [leftLine, rightLine].forEach { line in
            line.translatesAutoresizingMaskIntoConstraints = false
            line.backgroundColor = UIColor.label.withAlphaComponent(0.14)
            line.layer.cornerRadius = Self.lineHeight / 2
            line.setContentHuggingPriority(UILayoutPriority(1), for: .horizontal)
            line.setContentCompressionResistancePriority(UILayoutPriority(1), for: .horizontal)
        }
        leftLine.isHidden = true
        rightLine.isHidden = true

        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 8
        row.distribution = .fill
        row.translatesAutoresizingMaskIntoConstraints = false
        [leftLine, titleLabel, rightLine].forEach { row.addArrangedSubview($0) }
        addSubview(row)

        heightConstraint = heightAnchor.constraint(equalToConstant: Self.preferredHeight)
        let leftHeight = leftLine.heightAnchor.constraint(equalToConstant: Self.lineHeight)
        let rightHeight = rightLine.heightAnchor.constraint(equalToConstant: Self.lineHeight)
        // Приоритет ниже required — иначе конфликт с UISV-hiding (высота 0)
        // у скрытой линии в UIStackView.
        leftHeight.priority = UILayoutPriority(750)
        rightHeight.priority = UILayoutPriority(750)
        NSLayoutConstraint.activate([
            heightConstraint,
            leftHeight,
            rightHeight,
            leftLine.widthAnchor.constraint(equalTo: rightLine.widthAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.sideInset),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.sideInset),
            row.topAnchor.constraint(equalTo: topAnchor, constant: Self.topPadding),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.bottomPadding),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func apply(title: String, appearance: V5LogAppearance) {
        titleLabel.text = title
        titleLabel.font = appearance.dayHeaderFont
        titleLabel.textColor = appearance.dayHeaderTextUIColor
        let centered = appearance.dayHeaderAlignment == .center
        titleLabel.textAlignment = centered ? .center : .left
        let showLines = centered && appearance.dayHeaderSideLines
        leftLine.isHidden = !showLines
        rightLine.isHidden = !showLines
        leftLine.backgroundColor = appearance.dayHeaderLineUIColor
        rightLine.backgroundColor = appearance.dayHeaderLineUIColor
        row.spacing = showLines ? 8 : 0
        heightConstraint.constant = Self.height(for: appearance)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        titleLabel.text = nil
        sectionID = nil
    }
}

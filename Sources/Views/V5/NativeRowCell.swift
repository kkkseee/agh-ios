import SwiftUI
import UIKit

// MARK: - v6.40: чистые UIKit-ячейки для самых плотных списков (0% UIHostingConfiguration)
//
// «Журнал» держит 120 Гц потому, что это настоящий UIKit: ячейки переиспользуются,
// внутри нет SwiftUI. В 6.39 остальные вкладки получили `UITableView`, но строки
// всё ещё были SwiftUI-вью в `UIHostingConfiguration` — на каждый чих `@Published`
// SwiftUI пересобирал и сравнивал десятки вью. Здесь для плотных списков
// («Другое» ~43 пункта, «Устройства», «Фильтры и правила») — обычный
// `UITableViewCell`:
//
//  * ноль SwiftUI внутри ячейки, ноль `UIHostingConfiguration`;
//  * непрозрачная подложка-карточка (`isOpaque`), ноль `shadow`, ноль `blur`;
//  * иконка 29×29 в скруглённом квадрате, заголовок + подзаголовок, значение,
//    шеврон, переключатель или кнопки (карандаш/корзина/«Вернуть») — всё
//    готовыми `UILabel`/`UIImageView`/`UIButton`/`UISwitch`;
//  * `layer.shouldRasterize = false`, фон ячейки прозрачный — сквозь внешние поля
//    виден один растрированный `Aurora`.

/// SwiftUI-цвет → UIKit-цвет (тот же оттенок и та же семантика, что в строках SwiftUI).
@inline(__always) func nativeColor(_ color: Color) -> UIColor { UIColor(color) }

/// Непрозрачная палитра «стекла» и карточек — те же числа, что в `GlassFill` (SwiftUI).
enum NativePalette {
    /// Базовый цвет карточки (смесь прежней полупрозрачной заливки с фоном Aurora).
    static func cardBase(_ scheme: ColorScheme) -> (CGFloat, CGFloat, CGFloat) {
        scheme == .dark ? (0.102, 0.114, 0.152) : (0.972, 0.978, 0.989)
    }

    /// Базовый цвет капсулы.
    static func pillBase(_ scheme: ColorScheme) -> (CGFloat, CGFloat, CGFloat) {
        scheme == .dark ? (0.118, 0.130, 0.170) : (0.984, 0.988, 0.995)
    }

    /// Непрозрачная карточка (с прежним 10%-ным оттенком `tint`, вписанным в цвет).
    static func card(_ scheme: ColorScheme, tint: UIColor?) -> UIColor {
        let base = cardBase(scheme)
        guard let tint else {
            return UIColor(red: base.0, green: base.1, blue: base.2, alpha: 1)
        }
        return tint.resolved(for: scheme).over(base: base, fraction: 0.10)
    }

    /// Тонкий «стеклянный» контур карточки (вместо градиентной обводки SwiftUI).
    static func border(_ scheme: ColorScheme) -> UIColor {
        scheme == .dark
            ? UIColor.white.withAlphaComponent(0.20)
            : UIColor.black.withAlphaComponent(0.08)
    }

    /// Подсветка карточки при нажатии (вместо серого фона ячейки).
    static func highlightedCard(_ scheme: ColorScheme, normal: UIColor) -> UIColor {
        let base = cardBase(scheme)
        return scheme == .dark
            ? UIColor.white.over(base: base, fraction: 0.10)
            : UIColor.black.over(base: base, fraction: 0.06)
    }
}

extension UIColor {
    /// Разрешить динамический системный цвет под конкретную тему.
    func resolved(for scheme: ColorScheme) -> UIColor {
        resolvedColor(with: UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light))
    }

    /// Цвет с долей `fraction` (с учётом его альфы) поверх непрозрачной базы — результат непрозрачный.
    func over(base: (CGFloat, CGFloat, CGFloat), fraction: CGFloat) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        let f = max(0, min(1, fraction * a))
        return UIColor(red: base.0 * (1 - f) + r * f,
                       green: base.1 * (1 - f) + g * f,
                       blue: base.2 * (1 - f) + b * f,
                       alpha: 1)
    }
}

extension UIFont {
    /// Округлый шрифт (как `design: .rounded` в SwiftUI) — для значений и счётчиков.
    func rounded() -> UIFont {
        guard let descriptor = fontDescriptor.withDesign(.rounded) else { return self }
        return UIFont(descriptor: descriptor, size: pointSize)
    }
}

// MARK: - Описание строки

/// Кнопка в правой части строки: иконка (карандаш, корзина) или капсула с текстом («Вернуть»).
struct NativeRowButton {
    enum Style { case icon, capsule }

    var icon: String? = nil
    var title: String? = nil
    var tint: UIColor
    var style: Style = .icon
    /// Размер SF-символа (style == .icon).
    var pointSize: CGFloat = 10.5
    /// Размер шрифта капсулы (style == .capsule).
    var fontSize: CGFloat = 9.5
    var width: CGFloat = 24
    var height: CGFloat = 22
    var hInset: CGFloat = 7
    var vInset: CGFloat = 3
    var action: () -> Void
    var accessibility: String? = nil
}

/// Маленькая капсула-пометка рядом с подзаголовком («активен»).
struct NativeRowBadge {
    var text: String
    var tint: UIColor
}

/// Переключатель строки.
struct NativeRowToggle {
    var isOn: Bool
    var tint: UIColor
    var onChange: (Bool) -> Void
}

/// Вся строка целиком. Дешёвая структура: заполняется в момент сборки `SmoothGroup`.
struct NativeRowConfig {
    // Слева: иконка SF Symbol в скруглённом квадрате 29×29.
    var icon: String? = nil
    var iconTint: UIColor = .secondaryLabel
    var iconSize: CGFloat = 13

    // Заголовок и подзаголовок.
    var title: String
    var titleColor: UIColor = .label
    var titleSize: CGFloat = 13.5
    var titleWeight: UIFont.Weight = .semibold
    var titleMono: Bool = false
    var titleLines: Int = 1

    var subtitle: String? = nil
    var subtitleSize: CGFloat = 10
    var subtitleColor: UIColor = .secondaryLabel
    var subtitleMonoDigits: Bool = false
    var subtitleMonospaced: Bool = false
    var badge: NativeRowBadge? = nil
    var trail: String? = nil

    // Справа.
    var value: String? = nil
    var valueTint: UIColor? = nil
    var valueSize: CGFloat = 11
    var chevron: Bool = false
    var accessoryIcon: String? = nil
    var accessoryIconTint: UIColor = .tertiaryLabel
    var accessorySize: CGFloat = 13
    var toggle: NativeRowToggle? = nil
    var buttons: [NativeRowButton] = []

    // Тап по строке (для кнопочных строк; nil — строка не нажимается).
    var onTap: (() -> Void)? = nil
    var enabled: Bool = true

    // Отступы внутри карточки (сверх `SmoothCardStyle.padding`).
    var hPad: CGFloat = 11
    var vPad: CGFloat = 9
    var iconSpacing: CGFloat = 11
    var trailingSpacing: CGFloat = 8

    init(icon: String? = nil,
         iconTint: UIColor = .secondaryLabel,
         title: String) {
        self.icon = icon
        self.iconTint = iconTint
        self.title = title
    }
}

// MARK: - Ячейка

final class NativeRowCell: UITableViewCell {
    static let reuseID = "v640.native.row"

    private let cardView = UIView()
    private let dividerView = UIView()

    private let iconBox = UIView()
    private let iconView = UIImageView()

    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let badgeBox = UIView()
    private let badgeLabel = UILabel()
    private let trailLabel = UILabel()
    private let subtitleRow = UIStackView()
    private let textStack = UIStackView()

    private let spacer = UIView()
    private let valueLabel = UILabel()
    private let accessoryIconView = UIImageView()
    private let toggle = UISwitch()
    private let buttonsStack = UIStackView()
    private let trailingStack = UIStackView()
    private let contentStack = UIStackView()

    private var cardTop: NSLayoutConstraint!
    private var cardBottom: NSLayoutConstraint!
    private var cardLeading: NSLayoutConstraint!
    private var cardTrailing: NSLayoutConstraint!
    private var contentTop: NSLayoutConstraint!
    private var contentTopDivider: NSLayoutConstraint!
    private var contentLeading: NSLayoutConstraint!
    private var contentTrailing: NSLayoutConstraint!
    private var contentBottom: NSLayoutConstraint!
    private var dividerViewLeading: NSLayoutConstraint!
    private var dividerViewTrailing: NSLayoutConstraint!

    private var config: NativeRowConfig?
    private var toggleHandler: ((Bool) -> Void)?
    private var normalCardColor: UIColor = .clear
    private var highlightColor: UIColor = .clear

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        build()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: Сборка иерархии (один раз на ячейку)

    private func build() {
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        selectionStyle = .default
        let selected = UIView()
        selected.backgroundColor = .clear
        selectedBackgroundView = selected
        layer.shouldRasterize = false
        contentView.layer.shouldRasterize = false

        cardView.translatesAutoresizingMaskIntoConstraints = false
        cardView.isOpaque = true
        cardView.layer.masksToBounds = true
        cardView.layer.cornerCurve = .continuous
        cardView.layer.borderWidth = 1
        contentView.addSubview(cardView)

        cardTop = cardView.topAnchor.constraint(equalTo: contentView.topAnchor)
        cardBottom = cardView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        cardLeading = cardView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor)
        cardTrailing = cardView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor)
        NSLayoutConstraint.activate([cardTop, cardBottom, cardLeading, cardTrailing])

        dividerView.translatesAutoresizingMaskIntoConstraints = false
        dividerView.backgroundColor = UIColor.separator.withAlphaComponent(0.28)
        cardView.addSubview(dividerView)
        dividerViewLeading = dividerView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 44)
        dividerViewTrailing = cardView.trailingAnchor.constraint(equalTo: dividerView.trailingAnchor, constant: -4)
        NSLayoutConstraint.activate([
            dividerView.topAnchor.constraint(equalTo: cardView.topAnchor),
            dividerViewLeading, dividerViewTrailing,
            dividerView.heightAnchor.constraint(equalToConstant: max(0.5, 1.0 / UIScreen.main.scale))
        ])

        contentStack.axis = .horizontal
        contentStack.alignment = .center
        contentStack.spacing = 11
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(contentStack)

        contentTop = contentStack.topAnchor.constraint(equalTo: cardView.topAnchor)
        contentTopDivider = contentStack.topAnchor.constraint(equalTo: dividerView.bottomAnchor)
        contentLeading = contentStack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor)
        contentTrailing = cardView.trailingAnchor.constraint(equalTo: contentStack.trailingAnchor)
        contentBottom = cardView.bottomAnchor.constraint(equalTo: contentStack.bottomAnchor)
        contentTop.constant = 0
        NSLayoutConstraint.activate([contentTop, contentLeading, contentTrailing, contentBottom])

        // Иконка
        iconBox.translatesAutoresizingMaskIntoConstraints = false
        iconBox.layer.cornerRadius = 9
        iconBox.layer.cornerCurve = .continuous
        iconBox.isOpaque = false
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentMode = .center
        iconBox.addSubview(iconView)
        NSLayoutConstraint.activate([
            iconBox.widthAnchor.constraint(equalToConstant: 29),
            iconBox.heightAnchor.constraint(equalToConstant: 29),
            iconView.centerXAnchor.constraint(equalTo: iconBox.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconBox.centerYAnchor)
        ])

        // Тексты
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(UILayoutPriority(749), for: .horizontal)

        subtitleLabel.numberOfLines = 1
        subtitleLabel.lineBreakMode = .byTruncatingTail

        badgeLabel.numberOfLines = 1
        badgeLabel.font = .systemFont(ofSize: 8.5, weight: .bold)
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeBox.layer.masksToBounds = true
        badgeBox.translatesAutoresizingMaskIntoConstraints = false
        badgeBox.addSubview(badgeLabel)
        NSLayoutConstraint.activate([
            badgeLabel.leadingAnchor.constraint(equalTo: badgeBox.leadingAnchor, constant: 4),
            badgeBox.trailingAnchor.constraint(equalTo: badgeLabel.trailingAnchor, constant: 4),
            badgeLabel.topAnchor.constraint(equalTo: badgeBox.topAnchor, constant: 1),
            badgeBox.bottomAnchor.constraint(equalTo: badgeLabel.bottomAnchor, constant: 1)
        ])

        trailLabel.numberOfLines = 1
        trailLabel.lineBreakMode = .byTruncatingTail
        trailLabel.font = .monospacedDigitSystemFont(ofSize: 9, weight: .regular)

        subtitleRow.axis = .horizontal
        subtitleRow.alignment = .center
        subtitleRow.spacing = 5
        subtitleRow.addArrangedSubview(subtitleLabel)
        subtitleRow.addArrangedSubview(badgeBox)
        subtitleRow.addArrangedSubview(trailLabel)

        textStack.axis = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1
        textStack.addArrangedSubview(titleLabel)
        textStack.addArrangedSubview(subtitleRow)
        textStack.setContentHuggingPriority(UILayoutPriority(250), for: .horizontal)

        // Распорка: толкает правую часть к краю.
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.setContentHuggingPriority(UILayoutPriority(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(UILayoutPriority(1), for: .horizontal)

        // Правая часть
        valueLabel.numberOfLines = 1
        valueLabel.textAlignment = .right
        valueLabel.adjustsFontSizeToFitWidth = true
        valueLabel.minimumScaleFactor = 0.8
        valueLabel.setContentHuggingPriority(UILayoutPriority(751), for: .horizontal)
        valueLabel.setContentCompressionResistancePriority(UILayoutPriority(752), for: .horizontal)

        accessoryIconView.contentMode = .center
        accessoryIconView.setContentHuggingPriority(UILayoutPriority(751), for: .horizontal)

        toggle.transform = CGAffineTransform(scaleX: 0.78, y: 0.78)
        toggle.addTarget(self, action: #selector(toggleChanged), for: .valueChanged)
        toggle.setContentHuggingPriority(UILayoutPriority(751), for: .horizontal)

        buttonsStack.axis = .horizontal
        buttonsStack.alignment = .center
        buttonsStack.spacing = 2
        buttonsStack.setContentHuggingPriority(UILayoutPriority(751), for: .horizontal)

        let chevronView = UIImageView(image: UIImage(systemName: "chevron.right",
                                                     withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold)))
        chevronView.tintColor = UIColor.tertiaryLabel
        chevronView.contentMode = .center
        chevronView.setContentHuggingPriority(UILayoutPriority(751), for: .horizontal)
        chevronView.setContentCompressionResistancePriority(UILayoutPriority(751), for: .horizontal)
        self.chevronView = chevronView

        trailingStack.axis = .horizontal
        trailingStack.alignment = .center
        trailingStack.spacing = 8
        trailingStack.addArrangedSubview(valueLabel)
        trailingStack.addArrangedSubview(accessoryIconView)
        trailingStack.addArrangedSubview(buttonsStack)
        trailingStack.addArrangedSubview(toggle)
        trailingStack.addArrangedSubview(chevronView)
        trailingStack.setContentHuggingPriority(UILayoutPriority(751), for: .horizontal)

        contentStack.addArrangedSubview(iconBox)
        contentStack.addArrangedSubview(textStack)
        contentStack.addArrangedSubview(spacer)
        contentStack.addArrangedSubview(trailingStack)
    }

    private var chevronView: UIImageView!

    // MARK: Настройка строки

    func configure(_ config: NativeRowConfig,
                   card: SmoothCardStyle?,
                   first: Bool,
                   last: Bool,
                   divider: Bool,
                   scheme: ColorScheme) {
        self.config = config
        let isCard = card != nil
        let pad = card?.padding ?? 0
        let hInset = card?.horizontalInset ?? 14

        cardTop.constant = first ? (card?.topSpacing ?? 0) : 0
        cardBottom.constant = -(last ? (card?.bottomSpacing ?? 0) : 0)
        cardLeading.constant = hInset
        cardTrailing.constant = -hInset

        // Непрозрачная подложка-карточка: альфа-слоёв и блендинга внутри карточки нет.
        let tintUI = card?.tint.map { nativeColor($0).resolved(for: scheme) }
        if isCard {
            let bg = NativePalette.card(scheme, tint: tintUI)
            normalCardColor = bg
            highlightColor = NativePalette.highlightedCard(scheme, normal: bg)
            cardView.backgroundColor = bg
            cardView.isOpaque = true
            cardView.layer.cornerRadius = card?.corner ?? 18
            var masked: CACornerMask = []
            if first { masked.formUnion([.layerMinXMinYCorner, .layerMaxXMinYCorner]) }
            if last { masked.formUnion([.layerMinXMaxYCorner, .layerMaxXMaxYCorner]) }
            if first && last { masked = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner] }
            cardView.layer.maskedCorners = masked
            cardView.layer.borderWidth = 1
            cardView.layer.borderColor = NativePalette.border(scheme).cgColor
        } else {
            normalCardColor = .clear
            highlightColor = .clear
            cardView.backgroundColor = .clear
            cardView.isOpaque = false
            cardView.layer.cornerRadius = 0
            cardView.layer.maskedCorners = []
            cardView.layer.borderWidth = 0
            cardView.layer.borderColor = nil
        }

        let showsDivider = divider && (card?.showsDividers ?? false)
        dividerView.isHidden = !showsDivider
        if showsDivider {
            // Координаты внутри cardView: отступы только `padding` карточки.
            dividerViewLeading.constant = pad + (card?.dividerLeading ?? 40)
            dividerViewTrailing.constant = -pad
            contentTop.isActive = false
            contentTopDivider.constant = first ? 0 : (card?.rowSpacing ?? 0)
            contentTopDivider.isActive = true
            contentBottom.constant = config.vPad
        } else {
            contentTopDivider.isActive = false
            contentTop.constant = config.vPad + (first ? 0 : (card?.rowSpacing ?? 0))
            contentTop.isActive = true
            contentBottom.constant = config.vPad
        }
        contentLeading.constant = pad + config.hPad
        contentTrailing.constant = -(pad + config.hPad)
        contentStack.spacing = config.iconSpacing
        trailingStack.spacing = config.trailingSpacing

        // Иконка
        if let icon = config.icon {
            iconBox.isHidden = false
            let tint = config.iconTint.resolved(for: scheme)
            iconBox.backgroundColor = tint.withAlphaComponent(0.14)
            iconView.image = UIImage(systemName: icon,
                                     withConfiguration: UIImage.SymbolConfiguration(pointSize: config.iconSize, weight: .semibold))
            iconView.tintColor = tint
        } else {
            iconBox.isHidden = true
        }

        // Заголовок
        titleLabel.text = config.title
        titleLabel.textColor = config.titleColor.resolved(for: scheme)
        if config.titleMono {
            titleLabel.font = UIFont.monospacedSystemFont(ofSize: config.titleSize, weight: config.titleWeight)
        } else {
            titleLabel.font = UIFont.systemFont(ofSize: config.titleSize, weight: config.titleWeight)
        }
        titleLabel.numberOfLines = config.titleLines

        // Подзаголовок + капсула + дата
        let sub = config.subtitle ?? ""
        subtitleLabel.isHidden = sub.isEmpty
        subtitleLabel.text = sub
        if config.subtitleMonospaced {
            subtitleLabel.font = .monospacedSystemFont(ofSize: config.subtitleSize, weight: .regular)
        } else if config.subtitleMonoDigits {
            subtitleLabel.font = .monospacedDigitSystemFont(ofSize: config.subtitleSize, weight: .regular)
        } else {
            subtitleLabel.font = .systemFont(ofSize: config.subtitleSize)
        }
        subtitleLabel.textColor = config.subtitleColor.resolved(for: scheme)

        if let badge = config.badge {
            badgeBox.isHidden = false
            let tint = badge.tint.resolved(for: scheme)
            badgeLabel.text = badge.text
            badgeLabel.textColor = tint
            badgeBox.backgroundColor = tint.withAlphaComponent(0.14)
        } else {
            badgeBox.isHidden = true
        }
        let trail = config.trail ?? ""
        trailLabel.isHidden = trail.isEmpty
        trailLabel.text = trail
        trailLabel.textColor = UIColor.tertiaryLabel.resolved(for: scheme)
        subtitleRow.isHidden = sub.isEmpty && config.badge == nil && trail.isEmpty

        // Правая часть
        if let value = config.value, !value.isEmpty {
            valueLabel.isHidden = false
            valueLabel.text = value
            valueLabel.font = UIFont.systemFont(ofSize: config.valueSize, weight: .semibold).rounded()
            valueLabel.textColor = (config.valueTint ?? .secondaryLabel).resolved(for: scheme)
        } else {
            valueLabel.isHidden = true
        }

        if let acc = config.accessoryIcon {
            accessoryIconView.isHidden = false
            accessoryIconView.image = UIImage(systemName: acc,
                                              withConfiguration: UIImage.SymbolConfiguration(pointSize: config.accessorySize, weight: .semibold))
            accessoryIconView.tintColor = config.accessoryIconTint.resolved(for: scheme)
        } else {
            accessoryIconView.isHidden = true
        }

        chevronView.isHidden = !config.chevron

        if let t = config.toggle {
            toggle.isHidden = false
            toggle.isOn = t.isOn
            toggle.onTintColor = t.tint.resolved(for: scheme)
            toggleHandler = t.onChange
        } else {
            toggle.isHidden = true
            toggleHandler = nil
        }

        buttonsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        buttonsStack.isHidden = config.buttons.isEmpty
        if !config.buttons.isEmpty {
            for button in config.buttons {
                buttonsStack.addArrangedSubview(makeButton(button, scheme: scheme))
            }
        }

        contentStack.alpha = config.enabled ? 1 : 0.45
        selectionStyle = config.onTap == nil ? .none : .default

        if isCard {
            cardView.backgroundColor = normalCardColor
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        badgeBox.layer.cornerRadius = badgeBox.bounds.height / 2
    }

    // MARK: Кнопки и переключатель

    private func makeButton(_ b: NativeRowButton, scheme: ColorScheme) -> UIButton {
        let button = UIButton(type: .system)
        let tint = b.tint.resolved(for: scheme)
        switch b.style {
        case .icon:
            let image = UIImage(systemName: b.icon ?? "",
                                withConfiguration: UIImage.SymbolConfiguration(pointSize: b.pointSize, weight: .semibold))
            button.setImage(image, for: .normal)
            button.tintColor = tint
            button.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: b.width),
                button.heightAnchor.constraint(equalToConstant: b.height)
            ])
            button.accessibilityLabel = b.accessibility
        case .capsule:
            var cfg = UIButton.Configuration.filled()
            cfg.title = b.title
            cfg.baseForegroundColor = tint
            cfg.baseBackgroundColor = tint.withAlphaComponent(0.14)
            cfg.cornerStyle = .capsule
            cfg.contentInsets = NSDirectionalEdgeInsets(top: b.vInset, leading: b.hInset, bottom: b.vInset, trailing: b.hInset)
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = UIFont.systemFont(ofSize: b.fontSize, weight: .bold)
                return out
            }
            button.configuration = cfg
            button.accessibilityLabel = b.accessibility ?? b.title
        }
        button.addAction(UIAction { _ in b.action() }, for: .touchUpInside)
        return button
    }

    @objc private func toggleChanged() {
        toggleHandler?(toggle.isOn)
    }

    // MARK: Нажатие

    override func setHighlighted(_ highlighted: Bool, animated: Bool) {
        super.setHighlighted(highlighted, animated: animated)
        guard config?.onTap != nil else { return }
        let apply = { self.cardView.backgroundColor = highlighted ? self.highlightColor : self.normalCardColor }
        if animated {
            UIView.animate(withDuration: 0.12, animations: apply)
        } else {
            apply()
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        config = nil
        toggleHandler = nil
        buttonsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        cardView.backgroundColor = normalCardColor
    }
}

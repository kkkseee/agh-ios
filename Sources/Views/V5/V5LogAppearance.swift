import SwiftUI
import UIKit

// MARK: - v6.24 (build 81): живой редактор вида Журнала
//
// Одна `Codable`-структура `V5LogAppearance` хранит ВСЕ настройки вида ленты
// Журнала и лежит в `UserDefaults` ОТДЕЛЬНО для светлой и тёмной темы.
// `V5LogAppearanceStore` — общий стор (singleton): лист редактора
// (`V5LogStyleSheet`) меняет значения, а `LogV5View` сразу отдаёт новую
// `V5LogAppearance` в `V5LogCollectionView`, который перекрашивает только
// видимые ячейки через `reconfigureItems` (без `reloadData`) и обновляет
// decoration-карточки дней. Никаких blur и shadowPath внутри ячеек — 120 Гц
// сохранены.

// MARK: - Цвет (Codable)

/// Цвет в sRGB — хранится в `UserDefaults` как числа, чтобы настройки вида
/// переживали перезапуск и не зависели от `UIColor`/`Color`-кодирования.
struct V5LogRGB: Codable, Equatable, Hashable {
    var r: Double
    var g: Double
    var b: Double
    var a: Double

    init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    init(uiColor: UIColor) {
        var rr: CGFloat = 0, gg: CGFloat = 0, bb: CGFloat = 0, aa: CGFloat = 0
        if uiColor.getRed(&rr, green: &gg, blue: &bb, alpha: &aa) {
            r = Double(rr); g = Double(gg); b = Double(bb); a = Double(aa)
        } else if let comps = uiColor.cgColor.components, !comps.isEmpty {
            if comps.count == 2 {
                r = Double(comps[0]); g = Double(comps[0]); b = Double(comps[0]); a = Double(comps[1])
            } else {
                r = Double(comps[0])
                g = Double(comps[min(1, comps.count - 1)])
                b = Double(comps[min(2, comps.count - 1)])
                a = comps.count > 3 ? Double(comps[3]) : 1
            }
        } else {
            r = 0.5; g = 0.5; b = 0.5; a = 1
        }
    }

    init(color: Color) {
        self.init(uiColor: UIColor(color))
    }

    var uiColor: UIColor {
        UIColor(red: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: CGFloat(a))
    }

    var color: Color {
        Color(.sRGB, red: r, green: g, blue: b, opacity: a)
    }

    func withAlpha(_ alpha: Double) -> V5LogRGB {
        V5LogRGB(r: r, g: g, b: b, a: alpha)
    }

    func clamped() -> V5LogRGB {
        V5LogRGB(r: min(max(r, 0), 1), g: min(max(g, 0), 1),
                 b: min(max(b, 0), 1), a: min(max(a, 0), 1))
    }
}

// MARK: - Перечисления настроек

enum V5LogThemeTarget: String, Codable, CaseIterable, Identifiable {
    case light
    case dark

    var id: String { rawValue }
    var title: String { self == .light ? "Светлая" : "Тёмная" }
}

enum V5LogFontDesign: String, Codable, CaseIterable, Identifiable {
    case sfPro
    case rounded
    case monospaced

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sfPro: return "SF Pro"
        case .rounded: return "Rounded"
        case .monospaced: return "Monospaced"
        }
    }

    var uiDesign: UIFontDescriptor.SystemDesign {
        switch self {
        case .sfPro: return .default
        case .rounded: return .rounded
        case .monospaced: return .monospaced
        }
    }
}

enum V5LogDomainLines: String, Codable, CaseIterable, Identifiable {
    case one
    case two

    var id: String { rawValue }
    var title: String { self == .one ? "1 строка" : "2 строки" }
    var lines: Int { self == .one ? 1 : 2 }
}

enum V5LogIconShape: String, Codable, CaseIterable, Identifiable {
    case squircle
    case circle
    case plain
    case hidden

    var id: String { rawValue }

    var title: String {
        switch self {
        case .squircle: return "Squircle"
        case .circle: return "Круг"
        case .plain: return "Без подложки"
        case .hidden: return "Скрыть"
        }
    }
}

enum V5LogCapsuleStyle: String, Codable, CaseIterable, Identifiable {
    case soft
    case outlined
    case vivid

    var id: String { rawValue }

    var title: String {
        switch self {
        case .soft: return "Мягкий"
        case .outlined: return "Контурный"
        case .vivid: return "Яркий"
        }
    }
}

enum V5LogScreenBackground: String, Codable, CaseIterable, Identifiable {
    case standard
    case warm
    case cold
    case oled
    case custom

    var id: String { rawValue }

    /// Короткая подпись для чипа выбора.
    var title: String {
        switch self {
        case .standard: return "Стандарт"
        case .warm: return "Тёплый"
        case .cold: return "Холодный"
        case .oled: return "OLED"
        case .custom: return "Свой"
        }
    }

    var fullTitle: String {
        switch self {
        case .standard: return "Стандарт (Aurora)"
        case .warm: return "Тёплый"
        case .cold: return "Холодный"
        case .oled: return "OLED-чёрный"
        case .custom: return "Свой цвет"
        }
    }
}

enum V5LogBlockedAccent: String, Codable, CaseIterable, Identifiable {
    case red
    case coral
    case orange
    case purple
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .red: return "Красный"
        case .coral: return "Коралловый"
        case .orange: return "Оранжевый"
        case .purple: return "Фиолетовый"
        case .custom: return "Свой"
        }
    }

    /// Готовый цвет палитры (`nil` — «Свой» — берётся `blockedAccentCustom`).
    var preset: V5LogRGB? {
        switch self {
        case .red: return V5LogRGB(r: 1.0, g: 0.231, b: 0.188)
        case .coral: return V5LogRGB(r: 1.0, g: 0.451, b: 0.353)
        case .orange: return V5LogRGB(r: 1.0, g: 0.584, b: 0.0)
        case .purple: return V5LogRGB(r: 0.686, g: 0.322, b: 0.871)
        case .custom: return nil
        }
    }
}

enum V5LogAnimationStyle: String, Codable, CaseIterable, Identifiable {
    case smooth
    case instant

    var id: String { rawValue }
    var title: String { self == .smooth ? "Плавная (iOS)" : "Мгновенная" }
}

// MARK: - v6.26: шапка дня и тема Журнала

/// Выравнивание заголовка дня (`14 декабря 2026`): по центру (по умолчанию) или слева.
enum V5LogDayHeaderAlignment: String, Codable, CaseIterable, Identifiable {
    case left
    case center

    var id: String { rawValue }
    var title: String { self == .left ? "Слева" : "По центру" }
}

/// Жирность заголовка дня.
enum V5LogDayHeaderWeight: String, Codable, CaseIterable, Identifiable {
    case regular
    case semibold
    case bold

    var id: String { rawValue }

    var title: String {
        switch self {
        case .regular: return "Обычный"
        case .semibold: return "Полужирный"
        case .bold: return "Жирный"
        }
    }

    var uiWeight: UIFont.Weight {
        switch self {
        case .regular: return .regular
        case .semibold: return .semibold
        case .bold: return .bold
        }
    }
}

/// v6.26: режим темы Журнала — следовать iPhone или всегда светлая / тёмная.
enum V5LogThemeMode: String, Codable, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "Как в iPhone"
        case .light: return "Всегда светлая"
        case .dark: return "Всегда тёмная"
        }
    }

    var preferredColorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// Избранный домен: всегда выделяется в ленте звёздочкой и своим цветом.
struct V5LogFavorite: Codable, Equatable, Identifiable {
    var domain: String
    var color: V5LogRGB

    var id: String { domain.lowercased() }
}

// MARK: - Флаги стран для капсул маршрутов

enum V5LogRouteFlags {
    /// Флаг страны для короткой метки маршрута: `SE #1` → 🇸🇪,
    /// `Monaco-Chain` → 🇲🇨, `DIRECT` → 🇷🇺.
    /// v6.35: у локальных капсул свои значки: `LOCAL` → 🏠, `TS` → 🔒.
    static func flag(for label: String) -> String? {
        let s = label.trimmingCharacters(in: .whitespaces).uppercased()
        guard !s.isEmpty else { return nil }
        if s == "LOCAL" { return "🏠" }
        if s == "TS" { return "🔒" }
        if s == "DIRECT" || s.contains("RUSSIA") || s.contains("MOSCOW") { return "🇷🇺" }
        let table: [(String, String)] = [
            ("ALBANIA", "🇦🇱"), ("ANDORRA", "🇦🇩"), ("LATVIA", "🇱🇻"),
            ("MONACO", "🇲🇨"), ("FINLAND", "🇫🇮"), ("SWEDEN", "🇸🇪"),
            ("ESTONIA", "🇪🇪"), ("GERMANY", "🇩🇪"), ("NETHERLANDS", "🇳🇱"),
            ("TURKEY", "🇹🇷"), ("SINGAPORE", "🇸🇬"), ("JAPAN", "🇯🇵"),
            ("FRANCE", "🇫🇷"), ("POLAND", "🇵🇱"), ("LITHUANIA", "🇱🇹"),
            ("USA", "🇺🇸"), ("AMERICA", "🇺🇸"), ("BRITAIN", "🇬🇧"), ("UK", "🇬🇧")
        ]
        for (needle, flag) in table where s.contains(needle) { return flag }
        if s.hasPrefix("SE") || s.contains(" SE") || s.contains("-SE") { return "🇸🇪" }
        if s.hasPrefix("FI") || s.contains(" FI") { return "🇫🇮" }
        if s.hasPrefix("LV") || s.contains(" LV") { return "🇱🇻" }
        if s.hasPrefix("AL") || s.contains(" AL") { return "🇦🇱" }
        if s.hasPrefix("AD") || s.contains(" AD") { return "🇦🇩" }
        return nil
    }
}

// MARK: - v6.35: локальные капсулы Журнала — LOCAL и TS

/// Локальная классификация служебных доменов Журнала — своих капсул
/// `TS` (Tailscale, `*.ts.net`) и `LOCAL` (локальная сеть и reverse-DNS:
/// `*.local`, `*.in-addr.arpa`, `*.ip6.arpa`, тип `PTR`).
/// Считаются прямо на телефоне: в `route_map` такие имена не отправляются
/// (`routeMapSkipsKey`), серверная часть не меняется.
/// v6.35: настройки капсул — как у маршрутов: `showRouteCapsule` + свой
/// тумблер (`showLocalCapsule` / `showTsCapsule`), `routeColors[метка]`,
/// `showRouteFlags` (🏠 LOCAL / 🔒 TS), `capsuleStyle`, `capsuleFill`,
/// `routeCapsuleColor`.
enum V5LogLocalRoute: String, CaseIterable {
    case ts = "TS"
    case local = "LOCAL"

    /// Текст капсулы (он же ключ в `routeColors` и `routeLabels`).
    var label: String { rawValue }

    /// Цвет по умолчанию: TS — синий (Tailscale), LOCAL — серо-синий (slate).
    /// Не совпадает с DIRECT (зелёный), SE #1 (фиолетовый) и «С улицы» (бирюза).
    var defaultRGB: V5LogRGB {
        switch self {
        case .ts: return V5LogRGB(r: 0.20, g: 0.55, b: 0.98)
        case .local: return V5LogRGB(r: 0.45, g: 0.52, b: 0.62)
        }
    }

    var defaultColor: Color { defaultRGB.color }

    /// Классификация по нормализованному хосту (`routeKey`) и типу записи.
    /// `TS` — `*.ts.net` (или сам `ts.net`); `LOCAL` — тип `PTR` или
    /// `*.local`, `*.in-addr.arpa`, `*.ip6.arpa` (или сами эти зоны).
    static func classify(key rawKey: String, qtype: String?) -> V5LogLocalRoute? {
        let key = rawKey.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
        if !key.isEmpty, key == "ts.net" || key.hasSuffix(".ts.net") { return .ts }
        let type = qtype?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
        if type == "PTR" { return .local }
        guard !key.isEmpty else { return nil }
        if key == "local" || key.hasSuffix(".local") { return .local }
        if key == "in-addr.arpa" || key.hasSuffix(".in-addr.arpa") { return .local }
        if key == "ip6.arpa" || key.hasSuffix(".ip6.arpa") { return .local }
        return nil
    }

    /// Показывать ли капсулу: общий тумблер маршрутов + свой тумблер.
    static func isShown(_ kind: V5LogLocalRoute, in appearance: V5LogAppearance) -> Bool {
        guard appearance.showRouteCapsule else { return false }
        switch kind {
        case .ts: return appearance.showTsCapsule
        case .local: return appearance.showLocalCapsule
        }
    }
}

// MARK: - Общие цвета и шрифты (кэш)

enum V5LogFonts {
    private static let cache = NSCache<NSString, UIFont>()

    /// Шрифт с выбранной гарнитурой (`SF Pro` / `Rounded` / `Monospaced`).
    /// Кэшируется: ячейки при прокрутке не создают дескрипторы заново.
    static func font(size: CGFloat, weight: UIFont.Weight,
                     design: V5LogFontDesign, monospacedDigits: Bool = false) -> UIFont {
        let key = "\(size)|\(weight.rawValue)|\(design.rawValue)|\(monospacedDigits ? 1 : 0)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        var base = monospacedDigits
            ? UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
            : UIFont.systemFont(ofSize: size, weight: weight)
        if design != .sfPro, let descriptor = base.fontDescriptor.withDesign(design.uiDesign) {
            base = UIFont(descriptor: descriptor, size: size)
        }
        cache.setObject(base, forKey: key)
        return base
    }
}

/// Смешивание двух явных цветов (как в 6.22: плотная заливка капсулы без
/// альфа-слоёв на GPU).
private func v5LogMix(_ base: UIColor, _ tint: UIColor, fraction: CGFloat) -> UIColor {
    var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
    var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
    guard tint.getRed(&r1, green: &g1, blue: &b1, alpha: &a1),
          base.getRed(&r2, green: &g2, blue: &b2, alpha: &a2) else { return base }
    let f = min(max(fraction, 0), 1)
    return UIColor(red: r1 * f + r2 * (1 - f),
                   green: g1 * f + g2 * (1 - f),
                   blue: b1 * f + b2 * (1 - f),
                   alpha: 1)
}

// MARK: - Модель вида (светлая / тёмная отдельно)

struct V5LogAppearance: Codable, Equatable {
    /// Служебный признак темы (выставляется стором при загрузке).
    var isDarkTheme: Bool = false

    // — Шрифты и раскладка —
    var fontDesign: V5LogFontDesign = .sfPro
    /// Размер шрифта доменов, 12–20 pt (по умолчанию 15.5).
    var domainFontSize: Double = 15.5
    /// Размер нижних подписей / времени / пинга / капсул, 9–14 pt (11.5).
    var captionFontSize: Double = 11.5
    var domainLines: V5LogDomainLines = .one
    /// «Широкий домен»: время и пинг переносятся под строку.
    var wideDomainLayout: Bool = false
    /// Шеврон `›` справа у строк.
    var showChevron: Bool = false

    // — Фон и карточки дней —
    var screenBackground: V5LogScreenBackground = .standard
    var customBackground: V5LogRGB = V5LogRGB(r: 0.05, g: 0.06, b: 0.09)
    /// Непрозрачность карточки дня: 0.35 (лёгкое стекло) … 1.0 (плотная).
    var cardOpacity: Double = 0.90
    /// Боковые поля карточек, 8–24 pt.
    var cardSideMargin: Double = 16
    /// Радиус углов карточек, 12–28 pt.
    var cardCornerRadius: Double = 21
    /// Отступ между карточками дней, 0–20 pt.
    var cardSpacing: Double = 6
    /// Вертикальные отступы строк, 6–18 pt.
    var rowSpacing: Double = 12
    /// Яркость/прозрачность рамок и разделителей, 0…0.35 (0 — без линий).
    var lineOpacity: Double = 0.09

    // — Иконки, цвета, акценты —
    /// Размер иконок доменов, 24–38 pt.
    var iconSize: Double = 30
    var iconShape: V5LogIconShape = .squircle
    /// Цвет подложки иконок (`nil` — стандартный).
    var iconFillColor: V5LogRGB? = nil
    /// Цвет текста разрешённых запросов (`nil` — системный `.label`).
    var allowedTextColor: V5LogRGB? = nil
    var blockedAccent: V5LogBlockedAccent = .red
    var blockedAccentCustom: V5LogRGB = V5LogRGB(r: 1.0, g: 0.231, b: 0.188)
    /// Заливка всей заблокированной строки, 0…0.12 (0–12 %).
    var blockedRowFill: Double = 0.0
    /// Избранные домены: звёздочка + цвет в ленте.
    var favorites: [V5LogFavorite] = []
    /// Цвет пинга по скорости: <50 мс зелёный / 50–200 оранжевый / >200 красный.
    var pingColorBySpeed: Bool = true
    /// Мягкая подсветка свежих строк ~1.5 с после тапа по «↑ N новых».
    var highlightNewRows: Bool = true

    // — Капсулы и маршруты —
    var capsuleStyle: V5LogCapsuleStyle = .soft
    /// Заливка капсул, 0.08…0.30 (8–30 %).
    var capsuleFill: Double = 0.12
    /// Свой цвет для каждого маршрута: ключ — метка («DIRECT», «SE #1», «С улицы»…).
    var routeColors: [String: V5LogRGB] = [:]
    /// Флаги стран в капсулах маршрутов (🇸🇪 SE #1, 🇷🇺 DIRECT…).
    var showRouteFlags: Bool = false
    /// v6.35: два отдельных тумблера локальных капсул Журнала (в дополнение
    /// к общему `showRouteCapsule`): `LOCAL` (*.local, PTR, *.in-addr.arpa,
    /// *.ip6.arpa) и `TS` (*.ts.net — Tailscale). По умолчанию включены.
    var showLocalCapsule: Bool = true
    var showTsCapsule: Bool = true
    /// v6.26: три отдельных тумблера показа капсул (по умолчанию включены).
    var showSourceCapsule: Bool = true
    var showDeviceCapsule: Bool = true
    var showRouteCapsule: Bool = true
    /// v6.26: свой цвет фона капсул каждой группы (`nil` — стандартная заливка).
    var sourceCapsuleColor: V5LogRGB? = nil
    var deviceCapsuleColor: V5LogRGB? = nil
    var routeCapsuleColor: V5LogRGB? = nil

    // — Шапка дня и поведение —
    var showDayCounts: Bool = true
    /// v6.26: полная настройка заголовка дня — по центру, жирнее, ярче.
    var dayHeaderAlignment: V5LogDayHeaderAlignment = .center
    /// Размер шрифта заголовка дня, 12–17 pt.
    var dayHeaderFontSize: Double = 13
    var dayHeaderWeight: V5LogDayHeaderWeight = .semibold
    /// Цвет текста заголовка дня (`nil` — системный `.label` — яркий основной).
    var dayHeaderColor: V5LogRGB? = nil
    /// Тонкие линии по бокам: `─── 14 декабря 2026 ───`.
    var dayHeaderSideLines: Bool = true
    /// v6.26: склейка DNS-записи (`A`/`AAAA`/`HTTPS`) и `TCP :443` одного
    /// домена и устройства рядом по времени (0–3 с) в одну строку.
    var mergeDnsAndTcp: Bool = false
    /// v6.27: склейка пары DNS-записей `A` + `HTTPS` (+ `AAAA`) одного
    /// домена, устройства, источника, статуса и маршрута в окне 0–3 с
    /// в одну строку «A · HTTPS · 3 мс» (пинг — максимальный).
    var mergeDnsTypes: Bool = false
    /// v6.26: прятать правый плавающий стек кнопок во время прокрутки.
    var hideFloatingStackOnScroll: Bool = true
    /// v6.28: лёгкий монитор фризов (CADisplayLink, бюджет 120 Гц = 8.33 мс) —
    /// компактный чип в левом нижнем углу Журнала со счётчиком фризов и
    /// максимальным кадром; по тапу — список последних фризов с причиной.
    /// По умолчанию выключен — нулевая нагрузка.
    var showHitchLogger: Bool = false
    /// v6.24: устаревшее — автоскрытие шапки при скролле убрано в 6.25
    /// (шапка сворачивается только кнопкой «Свернуть / Показать»). Поле
    /// оставлено для обратной совместимости старых JSON.
    var collapseHeaderOnScroll: Bool = false
    /// v6.25 (идея 7.1): компактный кружок «•••» в правом плавающем стеке —
    /// сворачивает три кнопки («↑ N новых», «Свернуть / Показать», «Дата»)
    /// в маленький кружок с бейджем новых запросов.
    var showFloatingStackToggle: Bool = true
    var hapticsEnabled: Bool = true
    var animationStyle: V5LogAnimationStyle = .smooth

    // MARK: Значения по умолчанию

    static func defaultAppearance(forDark dark: Bool) -> V5LogAppearance {
        var a = V5LogAppearance()
        a.isDarkTheme = dark
        a.cardOpacity = dark ? 0.94 : 0.90
        a.customBackground = dark
            ? V5LogRGB(r: 0.05, g: 0.06, b: 0.09)
            : V5LogRGB(r: 0.95, g: 0.96, b: 0.98)
        return a
    }

    /// Страховка от битых/устаревших значений из `UserDefaults`.
    func clamped() -> V5LogAppearance {
        var c = self
        c.domainFontSize = min(max(domainFontSize, 12), 20)
        c.captionFontSize = min(max(captionFontSize, 9), 14)
        c.cardOpacity = min(max(cardOpacity, 0.35), 1.0)
        c.cardSideMargin = min(max(cardSideMargin, 8), 24)
        c.cardCornerRadius = min(max(cardCornerRadius, 12), 28)
        c.cardSpacing = min(max(cardSpacing, 0), 20)
        c.rowSpacing = min(max(rowSpacing, 6), 18)
        c.lineOpacity = min(max(lineOpacity, 0), 0.35)
        c.iconSize = min(max(iconSize, 24), 38)
        c.blockedRowFill = min(max(blockedRowFill, 0), 0.12)
        c.capsuleFill = min(max(capsuleFill, 0.08), 0.30)
        c.dayHeaderFontSize = min(max(dayHeaderFontSize, 12), 17)
        c.customBackground = customBackground.clamped()
        c.blockedAccentCustom = blockedAccentCustom.clamped()
        if let iconFillColor { c.iconFillColor = iconFillColor.clamped() }
        if let allowedTextColor { c.allowedTextColor = allowedTextColor.clamped() }
        if let dayHeaderColor { c.dayHeaderColor = dayHeaderColor.clamped() }
        if let sourceCapsuleColor { c.sourceCapsuleColor = sourceCapsuleColor.clamped() }
        if let deviceCapsuleColor { c.deviceCapsuleColor = deviceCapsuleColor.clamped() }
        if let routeCapsuleColor { c.routeCapsuleColor = routeCapsuleColor.clamped() }
        c.favorites = favorites.map {
            V5LogFavorite(domain: $0.domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                          color: $0.color.clamped())
        }.filter { !$0.domain.isEmpty }
        c.routeColors = routeColors.mapValues { $0.clamped() }
        return c
    }

    // MARK: Производные значения

    private var themeTrait: UITraitCollection {
        UITraitCollection(userInterfaceStyle: isDarkTheme ? .dark : .light)
    }

    private func resolved(_ color: UIColor) -> UIColor {
        color.resolvedColor(with: themeTrait)
    }

    /// Гарнитура домена (semibold / bold для блокировки).
    var domainFont: UIFont {
        V5LogFonts.font(size: CGFloat(domainFontSize), weight: .semibold, design: fontDesign)
    }

    var domainBlockedFont: UIFont {
        V5LogFonts.font(size: CGFloat(domainFontSize), weight: .bold, design: fontDesign)
    }

    /// Время / пинг / тип.
    var captionFont: UIFont {
        V5LogFonts.font(size: CGFloat(captionFontSize), weight: .regular,
                        design: fontDesign, monospacedDigits: true)
    }

    var captionStrongFont: UIFont {
        V5LogFonts.font(size: CGFloat(captionFontSize), weight: .semibold,
                        design: fontDesign, monospacedDigits: true)
    }

    /// Капсулы: чуть меньше нижних подписей (как 10.5 при 11.5).
    var capsuleFont: UIFont {
        let size = max(9, CGFloat(captionFontSize) - 1)
        return V5LogFonts.font(size: size, weight: .semibold, design: fontDesign)
    }

    var ruleFont: UIFont {
        V5LogFonts.font(size: CGFloat(captionFontSize), weight: .medium, design: fontDesign)
    }

    /// v6.26: шрифт заголовка дня (размер 12–17 pt, жирность из настроек).
    var dayHeaderFont: UIFont {
        V5LogFonts.font(size: CGFloat(dayHeaderFontSize), weight: dayHeaderWeight.uiWeight,
                        design: fontDesign)
    }

    /// v6.26: цвет заголовка дня — свой RGB или яркий основной `.label`.
    var dayHeaderTextUIColor: UIColor {
        dayHeaderColor?.uiColor ?? resolved(.label)
    }

    /// v6.26: жирность заголовка дня для SwiftUI-ленты (отката).
    var dayHeaderFontWeight: Font.Weight {
        switch dayHeaderWeight {
        case .regular: return .regular
        case .semibold: return .semibold
        case .bold: return .bold
        }
    }

    /// v6.26: цвет заголовка дня для SwiftUI-ленты (отката).
    var dayHeaderTextColor: Color {
        Color(uiColor: dayHeaderTextUIColor)
    }

    /// v6.26: цвет тонких линий по бокам заголовка дня.
    var dayHeaderLineUIColor: UIColor {
        resolved(.label).withAlphaComponent(0.14)
    }

    /// Цвет заблокированных строк (текст домена, правило, иконка).
    var blockedAccentRGB: V5LogRGB {
        blockedAccent.preset ?? blockedAccentCustom
    }

    var blockedAccentUIColor: UIColor { blockedAccentRGB.uiColor }
    var blockedAccentColor: Color { blockedAccentRGB.color }

    /// Цвет текста разрешённых запросов.
    var allowedTextUIColor: UIColor {
        allowedTextColor?.uiColor ?? .label
    }

    /// Плотная подложка карточки (белая / графит) с выбранной непрозрачностью.
    var cardBaseColor: UIColor {
        isDarkTheme
            ? UIColor(red: 0.118, green: 0.125, blue: 0.157, alpha: 1)
            : UIColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1)
    }

    var cardFillColor: UIColor {
        cardBaseColor.withAlphaComponent(CGFloat(cardOpacity))
    }

    /// Контур карточки: 0 — «совсем без линий».
    var cardStrokeColor: UIColor {
        guard lineOpacity > 0.002 else { return .clear }
        let alpha: CGFloat = isDarkTheme
            ? CGFloat(lineOpacity) + 0.01
            : CGFloat(lineOpacity) * 0.65
        return isDarkTheme
            ? UIColor.white.withAlphaComponent(min(alpha, 0.6))
            : UIColor.black.withAlphaComponent(min(alpha, 0.5))
    }

    var hairlineColor: UIColor {
        guard lineOpacity > 0.002 else { return .clear }
        return resolved(.label).withAlphaComponent(CGFloat(lineOpacity))
    }

    var iconStrokeColor: UIColor {
        isDarkTheme
            ? UIColor.white.withAlphaComponent(0.12)
            : UIColor.black.withAlphaComponent(0.07)
    }

    var iconFillUIColor: UIColor {
        if let iconFillColor { return iconFillColor.uiColor }
        return isDarkTheme
            ? UIColor.white.withAlphaComponent(0.075)
            : UIColor.black.withAlphaComponent(0.045)
    }

    var neutralPillTint: UIColor {
        isDarkTheme ? UIColor.white : UIColor.black
    }

    /// Цвет задержки: по скорости (<50 мс зелёный, 50–200 оранжевый, >200 красный)
    /// или нейтральный, если тумблер выключен.
    func pingColor(for value: Double?) -> UIColor {
        guard pingColorBySpeed, let value, value >= 1 else { return .tertiaryLabel }
        if value < 50 { return .systemGreen }
        if value <= 200 { return .systemOrange }
        return .systemRed
    }

    /// Заливка капсулы по выбранному стилю.
    func capsuleFillColor(tint: UIColor, base: UIColor? = nil) -> UIColor {
        let baseColor = resolved(base ?? cardBaseColor)
        let tintColor = resolved(tint)
        let fraction: CGFloat
        switch capsuleStyle {
        case .soft: fraction = CGFloat(capsuleFill)
        case .outlined: fraction = CGFloat(capsuleFill) * 0.35
        case .vivid: fraction = min(0.60, CGFloat(capsuleFill) + 0.15)
        }
        return v5LogMix(baseColor, tintColor, fraction: fraction)
    }

    /// v6.26: заливка капсулы с учётом своего фона группы (источник / устройство /
    /// маршрут). Если цвет группы не задан — обычная заливка от `tint`.
    func capsuleFillColor(tint: UIColor, group: V5LogRGB?, base: UIColor? = nil) -> UIColor {
        if let group {
            return capsuleFillColor(tint: group.uiColor, base: base)
        }
        return capsuleFillColor(tint: tint, base: base)
    }

    /// Рамка капсулы — только у «Контурного» стиля.
    func capsuleBorderColor(tint: UIColor) -> UIColor? {
        guard capsuleStyle == .outlined else { return nil }
        return resolved(tint).withAlphaComponent(0.55)
    }

    func routeColorRGB(for label: String) -> V5LogRGB? {
        if let direct = routeColors[label] { return direct }
        let key = label.trimmingCharacters(in: .whitespaces).uppercased()
        for (k, v) in routeColors
        where k.trimmingCharacters(in: .whitespaces).uppercased() == key {
            return v
        }
        return nil
    }

    func routeColor(for label: String) -> Color? {
        routeColorRGB(for: label)?.color
    }

    func favoriteColorRGB(for domain: String) -> V5LogRGB? {
        let key = domain.trimmingCharacters(in: .whitespaces).lowercased()
        return favorites.first { $0.domain.lowercased() == key }?.color
    }

    /// Отступ разделителя от левого края строки (зависит от иконки):
    /// 14 pt поля ячейки + иконка + 10 pt зазора до текста.
    var separatorInset: CGFloat {
        if iconShape == .hidden { return 14 }
        return 14 + CGFloat(iconSize) + 10
    }

    /// Анимация экрана Журнала: `.smooth` — как в iOS, `.instant` — без анимаций.
    var uiAnimation: Animation? {
        animationStyle == .smooth ? .easeInOut(duration: 0.22) : nil
    }
}

// MARK: - v6.25: Codable с терпимостью к старым JSON

/// Ручное кодирование/декодирование `V5LogAppearance` в расширении (memberwise/
/// default init структуры при этом сохраняется). Каждое поле читается через
/// `decodeIfPresent` — старые JSON из 6.24 (без `showFloatingStackToggle`)
/// и будущие JSON с новыми полями декодируются без ошибок: отсутствующие поля
/// берут значения по умолчанию.
extension V5LogAppearance {
    enum CodingKeys: String, CodingKey {
        case isDarkTheme, fontDesign, domainFontSize, captionFontSize, domainLines
        case wideDomainLayout, showChevron
        case screenBackground, customBackground, cardOpacity, cardSideMargin
        case cardCornerRadius, cardSpacing, rowSpacing, lineOpacity
        case iconSize, iconShape, iconFillColor, allowedTextColor
        case blockedAccent, blockedAccentCustom, blockedRowFill, favorites
        case pingColorBySpeed, highlightNewRows
        case capsuleStyle, capsuleFill, routeColors, showRouteFlags
        case showDayCounts, collapseHeaderOnScroll, showFloatingStackToggle
        case hapticsEnabled, animationStyle
        // v6.26
        case dayHeaderAlignment, dayHeaderFontSize, dayHeaderWeight, dayHeaderColor, dayHeaderSideLines
        case showSourceCapsule, showDeviceCapsule, showRouteCapsule
        case sourceCapsuleColor, deviceCapsuleColor, routeCapsuleColor
        case mergeDnsAndTcp, hideFloatingStackOnScroll
        // v6.27
        case mergeDnsTypes
        // v6.28
        case showHitchLogger
        // v6.35
        case showLocalCapsule, showTsCapsule
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = V5LogAppearance.defaultAppearance(forDark: false)
        isDarkTheme = try c.decodeIfPresent(Bool.self, forKey: .isDarkTheme) ?? d.isDarkTheme
        fontDesign = try c.decodeIfPresent(V5LogFontDesign.self, forKey: .fontDesign) ?? d.fontDesign
        domainFontSize = try c.decodeIfPresent(Double.self, forKey: .domainFontSize) ?? d.domainFontSize
        captionFontSize = try c.decodeIfPresent(Double.self, forKey: .captionFontSize) ?? d.captionFontSize
        domainLines = try c.decodeIfPresent(V5LogDomainLines.self, forKey: .domainLines) ?? d.domainLines
        wideDomainLayout = try c.decodeIfPresent(Bool.self, forKey: .wideDomainLayout) ?? d.wideDomainLayout
        showChevron = try c.decodeIfPresent(Bool.self, forKey: .showChevron) ?? d.showChevron
        screenBackground = try c.decodeIfPresent(V5LogScreenBackground.self, forKey: .screenBackground) ?? d.screenBackground
        customBackground = try c.decodeIfPresent(V5LogRGB.self, forKey: .customBackground) ?? d.customBackground
        cardOpacity = try c.decodeIfPresent(Double.self, forKey: .cardOpacity) ?? d.cardOpacity
        cardSideMargin = try c.decodeIfPresent(Double.self, forKey: .cardSideMargin) ?? d.cardSideMargin
        cardCornerRadius = try c.decodeIfPresent(Double.self, forKey: .cardCornerRadius) ?? d.cardCornerRadius
        cardSpacing = try c.decodeIfPresent(Double.self, forKey: .cardSpacing) ?? d.cardSpacing
        rowSpacing = try c.decodeIfPresent(Double.self, forKey: .rowSpacing) ?? d.rowSpacing
        lineOpacity = try c.decodeIfPresent(Double.self, forKey: .lineOpacity) ?? d.lineOpacity
        iconSize = try c.decodeIfPresent(Double.self, forKey: .iconSize) ?? d.iconSize
        iconShape = try c.decodeIfPresent(V5LogIconShape.self, forKey: .iconShape) ?? d.iconShape
        iconFillColor = try c.decodeIfPresent(V5LogRGB.self, forKey: .iconFillColor)
        allowedTextColor = try c.decodeIfPresent(V5LogRGB.self, forKey: .allowedTextColor)
        blockedAccent = try c.decodeIfPresent(V5LogBlockedAccent.self, forKey: .blockedAccent) ?? d.blockedAccent
        blockedAccentCustom = try c.decodeIfPresent(V5LogRGB.self, forKey: .blockedAccentCustom) ?? d.blockedAccentCustom
        blockedRowFill = try c.decodeIfPresent(Double.self, forKey: .blockedRowFill) ?? d.blockedRowFill
        favorites = try c.decodeIfPresent([V5LogFavorite].self, forKey: .favorites) ?? d.favorites
        pingColorBySpeed = try c.decodeIfPresent(Bool.self, forKey: .pingColorBySpeed) ?? d.pingColorBySpeed
        highlightNewRows = try c.decodeIfPresent(Bool.self, forKey: .highlightNewRows) ?? d.highlightNewRows
        capsuleStyle = try c.decodeIfPresent(V5LogCapsuleStyle.self, forKey: .capsuleStyle) ?? d.capsuleStyle
        capsuleFill = try c.decodeIfPresent(Double.self, forKey: .capsuleFill) ?? d.capsuleFill
        routeColors = try c.decodeIfPresent([String: V5LogRGB].self, forKey: .routeColors) ?? d.routeColors
        showRouteFlags = try c.decodeIfPresent(Bool.self, forKey: .showRouteFlags) ?? d.showRouteFlags
        showDayCounts = try c.decodeIfPresent(Bool.self, forKey: .showDayCounts) ?? d.showDayCounts
        collapseHeaderOnScroll = try c.decodeIfPresent(Bool.self, forKey: .collapseHeaderOnScroll) ?? d.collapseHeaderOnScroll
        showFloatingStackToggle = try c.decodeIfPresent(Bool.self, forKey: .showFloatingStackToggle) ?? d.showFloatingStackToggle
        hapticsEnabled = try c.decodeIfPresent(Bool.self, forKey: .hapticsEnabled) ?? d.hapticsEnabled
        animationStyle = try c.decodeIfPresent(V5LogAnimationStyle.self, forKey: .animationStyle) ?? d.animationStyle
        // v6.26: старые JSON (6.24 / 6.25) без этих полей читаются с дефолтами.
        dayHeaderAlignment = try c.decodeIfPresent(V5LogDayHeaderAlignment.self, forKey: .dayHeaderAlignment) ?? d.dayHeaderAlignment
        dayHeaderFontSize = try c.decodeIfPresent(Double.self, forKey: .dayHeaderFontSize) ?? d.dayHeaderFontSize
        dayHeaderWeight = try c.decodeIfPresent(V5LogDayHeaderWeight.self, forKey: .dayHeaderWeight) ?? d.dayHeaderWeight
        dayHeaderColor = try c.decodeIfPresent(V5LogRGB.self, forKey: .dayHeaderColor)
        dayHeaderSideLines = try c.decodeIfPresent(Bool.self, forKey: .dayHeaderSideLines) ?? d.dayHeaderSideLines
        showSourceCapsule = try c.decodeIfPresent(Bool.self, forKey: .showSourceCapsule) ?? d.showSourceCapsule
        showDeviceCapsule = try c.decodeIfPresent(Bool.self, forKey: .showDeviceCapsule) ?? d.showDeviceCapsule
        showRouteCapsule = try c.decodeIfPresent(Bool.self, forKey: .showRouteCapsule) ?? d.showRouteCapsule
        sourceCapsuleColor = try c.decodeIfPresent(V5LogRGB.self, forKey: .sourceCapsuleColor)
        deviceCapsuleColor = try c.decodeIfPresent(V5LogRGB.self, forKey: .deviceCapsuleColor)
        routeCapsuleColor = try c.decodeIfPresent(V5LogRGB.self, forKey: .routeCapsuleColor)
        mergeDnsAndTcp = try c.decodeIfPresent(Bool.self, forKey: .mergeDnsAndTcp) ?? d.mergeDnsAndTcp
        hideFloatingStackOnScroll = try c.decodeIfPresent(Bool.self, forKey: .hideFloatingStackOnScroll) ?? d.hideFloatingStackOnScroll
        // v6.27: стили 6.24–6.26 без этого поля читаются с дефолтом false.
        mergeDnsTypes = try c.decodeIfPresent(Bool.self, forKey: .mergeDnsTypes) ?? d.mergeDnsTypes
        // v6.28: старые JSON (1.json на SSD и стили 6.24–6.27) без этого поля
        // читаются с дефолтом false — монитор фризов выключен.
        showHitchLogger = try c.decodeIfPresent(Bool.self, forKey: .showHitchLogger) ?? d.showHitchLogger
        // v6.35: старые JSON (1.json на SSD и стили до 6.35) без этих полей
        // читаются с дефолтом true — локальные капсулы LOCAL и TS видны.
        showLocalCapsule = try c.decodeIfPresent(Bool.self, forKey: .showLocalCapsule) ?? true
        showTsCapsule = try c.decodeIfPresent(Bool.self, forKey: .showTsCapsule) ?? true
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(isDarkTheme, forKey: .isDarkTheme)
        try c.encode(fontDesign, forKey: .fontDesign)
        try c.encode(domainFontSize, forKey: .domainFontSize)
        try c.encode(captionFontSize, forKey: .captionFontSize)
        try c.encode(domainLines, forKey: .domainLines)
        try c.encode(wideDomainLayout, forKey: .wideDomainLayout)
        try c.encode(showChevron, forKey: .showChevron)
        try c.encode(screenBackground, forKey: .screenBackground)
        try c.encode(customBackground, forKey: .customBackground)
        try c.encode(cardOpacity, forKey: .cardOpacity)
        try c.encode(cardSideMargin, forKey: .cardSideMargin)
        try c.encode(cardCornerRadius, forKey: .cardCornerRadius)
        try c.encode(cardSpacing, forKey: .cardSpacing)
        try c.encode(rowSpacing, forKey: .rowSpacing)
        try c.encode(lineOpacity, forKey: .lineOpacity)
        try c.encode(iconSize, forKey: .iconSize)
        try c.encode(iconShape, forKey: .iconShape)
        try c.encodeIfPresent(iconFillColor, forKey: .iconFillColor)
        try c.encodeIfPresent(allowedTextColor, forKey: .allowedTextColor)
        try c.encode(blockedAccent, forKey: .blockedAccent)
        try c.encode(blockedAccentCustom, forKey: .blockedAccentCustom)
        try c.encode(blockedRowFill, forKey: .blockedRowFill)
        try c.encode(favorites, forKey: .favorites)
        try c.encode(pingColorBySpeed, forKey: .pingColorBySpeed)
        try c.encode(highlightNewRows, forKey: .highlightNewRows)
        try c.encode(capsuleStyle, forKey: .capsuleStyle)
        try c.encode(capsuleFill, forKey: .capsuleFill)
        try c.encode(routeColors, forKey: .routeColors)
        try c.encode(showRouteFlags, forKey: .showRouteFlags)
        try c.encode(showDayCounts, forKey: .showDayCounts)
        try c.encode(collapseHeaderOnScroll, forKey: .collapseHeaderOnScroll)
        try c.encode(showFloatingStackToggle, forKey: .showFloatingStackToggle)
        try c.encode(hapticsEnabled, forKey: .hapticsEnabled)
        try c.encode(animationStyle, forKey: .animationStyle)
        try c.encode(dayHeaderAlignment, forKey: .dayHeaderAlignment)
        try c.encode(dayHeaderFontSize, forKey: .dayHeaderFontSize)
        try c.encode(dayHeaderWeight, forKey: .dayHeaderWeight)
        try c.encodeIfPresent(dayHeaderColor, forKey: .dayHeaderColor)
        try c.encode(dayHeaderSideLines, forKey: .dayHeaderSideLines)
        try c.encode(showSourceCapsule, forKey: .showSourceCapsule)
        try c.encode(showDeviceCapsule, forKey: .showDeviceCapsule)
        try c.encode(showRouteCapsule, forKey: .showRouteCapsule)
        try c.encodeIfPresent(sourceCapsuleColor, forKey: .sourceCapsuleColor)
        try c.encodeIfPresent(deviceCapsuleColor, forKey: .deviceCapsuleColor)
        try c.encodeIfPresent(routeCapsuleColor, forKey: .routeCapsuleColor)
        try c.encode(mergeDnsAndTcp, forKey: .mergeDnsAndTcp)
        try c.encode(hideFloatingStackOnScroll, forKey: .hideFloatingStackOnScroll)
        try c.encode(mergeDnsTypes, forKey: .mergeDnsTypes)
        try c.encode(showHitchLogger, forKey: .showHitchLogger)
        try c.encode(showLocalCapsule, forKey: .showLocalCapsule)
        try c.encode(showTsCapsule, forKey: .showTsCapsule)
    }
}

// MARK: - Стиль карточки дня (runtime для decoration-вью)

struct V5LogCardStyle: Equatable {
    var cornerRadius: CGFloat
    var strokeWidth: CGFloat
    var strokeColor: UIColor
    var fillColor: UIColor

    init(appearance: V5LogAppearance) {
        cornerRadius = CGFloat(appearance.cardCornerRadius)
        let hasLine = appearance.lineOpacity > 0.002
        strokeWidth = hasLine ? 0.5 : 0
        strokeColor = appearance.cardStrokeColor
        fillColor = appearance.cardFillColor
    }

    static let standard = V5LogCardStyle(appearance: .defaultAppearance(forDark: false))
}

/// Текущий стиль карточки — читает `V5LogDayCardView` (decoration-вью
/// секции), а координатор обновляет перед `invalidateLayout()`.
@MainActor
enum V5LogStyleRuntime {
    static var cardStyle: V5LogCardStyle = .standard
}

/// Метрики compositional layout, меняющиеся из редактора вида.
struct V5LogLayoutMetrics: Equatable {
    var side: CGFloat = 16
    var cardSpacing: CGFloat = 6

    init() {}

    init(appearance: V5LogAppearance) {
        side = CGFloat(appearance.cardSideMargin)
        cardSpacing = CGFloat(appearance.cardSpacing)
    }
}

// MARK: - v6.28: готовая палитра UIKit-ячеек Журнала

/// Предвычисленные цвета, шрифты и словарь избранных доменов для UIKit-ячейки.
/// Собирается ОДИН раз при смене вида/темы (`V5LogAppearance`) и передаётся в
/// `cell.apply` — при реюзе ячейки больше не создаются
/// `UITraitCollection(userInterfaceStyle:)` и не смешиваются цвета (`v5LogMix`)
/// на каждый домен и каждую капсулу.
@MainActor
final class V5LogResolvedPalette {
    let appearance: V5LogAppearance
    let isDark: Bool
    let trait: UITraitCollection

    // Цвета строки
    let blocked: UIColor
    let allowedText: UIColor
    let hairline: UIColor
    let iconStroke: UIColor
    let iconFill: UIColor
    let neutralTint: UIColor
    let cardBase: UIColor

    // Шрифты
    let domainFont: UIFont
    let domainBlockedFont: UIFont
    let starFont: UIFont
    let captionFont: UIFont
    let captionStrongFont: UIFont
    let capsuleFont: UIFont
    let ruleFont: UIFont

    /// Избранные домены по lowercase → цвет (вместо линейного поиска по массиву).
    let favorites: [String: V5LogRGB]
    /// Цвета маршрутов по верхнему регистру метки.
    private let routeColorsByUpper: [String: V5LogRGB]

    /// Ключ геометрии строки: одинаковые значения → ячейке не нужно заново
    /// переписывать ~10 `NSLayoutConstraint.constant` в `applyGeometry`.
    let geometrySignature: String

    // Кэши заливки/рамки капсул для произвольных tint (акцент, цвета маршрутов).
    private var fillCache: [String: UIColor] = [:]
    private var borderCache: [String: UIColor] = [:]

    init(appearance a: V5LogAppearance) {
        appearance = a
        isDark = a.isDarkTheme
        trait = UITraitCollection(userInterfaceStyle: a.isDarkTheme ? .dark : .light)

        blocked = a.blockedAccentUIColor
        allowedText = a.allowedTextUIColor
        hairline = a.hairlineColor
        iconStroke = a.iconStrokeColor
        iconFill = a.iconFillUIColor
        neutralTint = a.neutralPillTint
        cardBase = a.cardBaseColor

        domainFont = a.domainFont
        domainBlockedFont = a.domainBlockedFont
        starFont = V5LogFonts.font(size: CGFloat(a.domainFontSize) * 0.86,
                                   weight: .bold, design: a.fontDesign)
        captionFont = a.captionFont
        captionStrongFont = a.captionStrongFont
        capsuleFont = a.capsuleFont
        ruleFont = a.ruleFont

        var fav: [String: V5LogRGB] = [:]
        fav.reserveCapacity(a.favorites.count)
        for f in a.favorites {
            let k = f.domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !k.isEmpty, fav[k] == nil { fav[k] = f.color }
        }
        favorites = fav

        var upper: [String: V5LogRGB] = [:]
        upper.reserveCapacity(a.routeColors.count)
        for (k, v) in a.routeColors {
            upper[k.trimmingCharacters(in: .whitespaces).uppercased()] = v
        }
        routeColorsByUpper = upper

        let fillKey = a.iconFillColor.map { "\($0.r),\($0.g),\($0.b),\($0.a)" } ?? "-"
        geometrySignature = "\(a.iconSize)|\(a.iconShape.rawValue)|\(a.rowSpacing)|\(a.showChevron ? 1 : 0)|\(a.wideDomainLayout ? 1 : 0)|\(a.isDarkTheme ? 1 : 0)|\(fillKey)"
    }

    /// Ключ цвета: RGBA в 0…255 после разрешения под тему палитры.
    private func key(for color: UIColor) -> String {
        let c = color.resolvedColor(with: trait)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, al: CGFloat = 0
        if c.getRed(&r, green: &g, blue: &b, alpha: &al) {
            return "\(Int((r * 255).rounded()))|\(Int((g * 255).rounded()))|\(Int((b * 255).rounded()))|\(Int((al * 255).rounded()))"
        }
        return c.description
    }

    /// Заливка капсулы (кэш по итоговому цвету: группа или tint).
    func capsuleFill(tint: UIColor, group: V5LogRGB?) -> UIColor {
        let effective = group?.uiColor ?? tint
        let k = key(for: effective)
        if let cached = fillCache[k] { return cached }
        let color = appearance.capsuleFillColor(tint: effective, base: cardBase)
        fillCache[k] = color
        return color
    }

    /// Рамка капсулы (только у «Контурного» стиля; кэш по tint).
    func capsuleBorder(tint: UIColor) -> UIColor? {
        guard appearance.capsuleStyle == .outlined else { return nil }
        let k = key(for: tint)
        if let cached = borderCache[k] { return cached }
        guard let color = appearance.capsuleBorderColor(tint: tint) else { return nil }
        borderCache[k] = color
        return color
    }

    /// Цвет избранного домена — словарь по lowercase, без линейного поиска.
    /// v6.29: пустой список — сразу nil без обрезки/нижнего регистра.
    func favorite(for domain: String) -> V5LogRGB? {
        guard !favorites.isEmpty else { return nil }
        if let exact = favorites[domain] { return exact }
        return favorites[domain.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()]
    }

    /// Цвет маршрута по метке («DIRECT», «С улицы»…): точное совпадение,
    /// затем без учёта регистра — без обхода словаря на каждую ячейку.
    func routeColorRGB(for label: String) -> V5LogRGB? {
        if let direct = appearance.routeColors[label] { return direct }
        return routeColorsByUpper[label.trimmingCharacters(in: .whitespaces).uppercased()]
    }
}

// MARK: - Стор настроек (UserDefaults, отдельно светлая / тёмная)

@MainActor
final class V5LogAppearanceStore: ObservableObject {
    static let shared = V5LogAppearanceStore()

    private enum Key {
        static let light = "v5_log_appearance_light_v1"
        static let dark = "v5_log_appearance_dark_v1"
        static let savedLight = "v5_log_appearance_saved_light_v1"
        static let savedDark = "v5_log_appearance_saved_dark_v1"
        static let editDark = "v5_log_appearance_edit_dark"
        static let themeMode = "v5_log_theme_mode_v1"
    }

    @Published var light: V5LogAppearance
    @Published var dark: V5LogAppearance
    /// Какую тему сейчас правит лист редактора («Светлая / Тёмная»).
    @Published var editDark: Bool {
        didSet { defaults.set(editDark, forKey: Key.editDark) }
    }
    /// v6.26: режим темы Журнала — как в iPhone / всегда светлая / всегда тёмная.
    @Published var themeMode: V5LogThemeMode {
        didSet { defaults.set(themeMode.rawValue, forKey: Key.themeMode) }
    }
    /// Лёгкий токен изменений: по нему экран понимает, что пора перекрасить ленту.
    @Published private(set) var revision: Int = 0
    @Published private(set) var canUndo: Bool = false
    @Published private(set) var savedLight: V5LogAppearance?
    @Published private(set) var savedDark: V5LogAppearance?

    private let defaults = UserDefaults.standard
    private var undoStack: [(light: V5LogAppearance, dark: V5LogAppearance)] = []
    private let maxUndo = 40

    private init() {
        let decoder = JSONDecoder()
        func load(_ key: String, dark isDark: Bool) -> V5LogAppearance {
            if let data = UserDefaults.standard.data(forKey: key),
               let decoded = try? decoder.decode(V5LogAppearance.self, from: data) {
                var a = decoded.clamped()
                a.isDarkTheme = isDark
                return a
            }
            return .defaultAppearance(forDark: isDark)
        }
        light = load(Key.light, dark: false)
        dark = load(Key.dark, dark: true)
        if let data = UserDefaults.standard.data(forKey: Key.savedLight),
           let decoded = try? decoder.decode(V5LogAppearance.self, from: data) {
            var a = decoded.clamped()
            a.isDarkTheme = false
            savedLight = a
        }
        if let data = UserDefaults.standard.data(forKey: Key.savedDark),
           let decoded = try? decoder.decode(V5LogAppearance.self, from: data) {
            var a = decoded.clamped()
            a.isDarkTheme = true
            savedDark = a
        }
        editDark = UserDefaults.standard.bool(forKey: Key.editDark)
        themeMode = V5LogThemeMode(rawValue: UserDefaults.standard.string(forKey: Key.themeMode) ?? "") ?? .system
    }

    /// v6.26: тёмная ли тема Журнала сейчас: режим из настроек или системная.
    func resolvedIsDark(systemIsDark: Bool) -> Bool {
        switch themeMode {
        case .system: return systemIsDark
        case .light: return false
        case .dark: return true
        }
    }

    // MARK: Чтение

    func appearance(for target: V5LogThemeTarget) -> V5LogAppearance {
        target == .dark ? dark : light
    }

    func appearance(forDark darkScheme: Bool) -> V5LogAppearance {
        darkScheme ? dark : light
    }

    func hasSavedStyle(_ target: V5LogThemeTarget) -> Bool {
        target == .dark ? savedDark != nil : savedLight != nil
    }

    // MARK: Запись

    /// Закоммитить изменения в выбранную тему. `recordUndo` — положить
    /// предыдущее состояние в стек `Отмена` (для слайдеров — один раз на
    /// начало перетаскивания, через `beginEdit`).
    func mutate(_ target: V5LogThemeTarget, recordUndo: Bool = true,
                _ change: (inout V5LogAppearance) -> Void) {
        let current = appearance(for: target)
        var copy = current
        change(&copy)
        copy.isDarkTheme = target == .dark
        let next = copy.clamped()
        guard next != current else { return }
        if recordUndo { pushUndo() }
        assign(next, to: target)
        revision += 1
        persist()
    }

    /// Запомнить состояние для одного шага `Отмена` (начало движения слайдера).
    func beginEdit(_ target: V5LogThemeTarget) {
        _ = target
        pushUndo()
    }

    func undo() {
        guard let last = undoStack.popLast() else { return }
        light = last.light
        dark = last.dark
        canUndo = !undoStack.isEmpty
        revision += 1
        persist()
    }

    /// «Сохранить как мой стиль» — слот пользователя для этой темы.
    func saveMyStyle(_ target: V5LogThemeTarget) {
        let value = appearance(for: target)
        if target == .dark { savedDark = value } else { savedLight = value }
        persistSaved()
    }

    /// «Загрузить мой стиль» — вернуть сохранённый слот (с шагом `Отмена`).
    func loadMyStyle(_ target: V5LogThemeTarget) {
        guard let saved = (target == .dark ? savedDark : savedLight) else { return }
        pushUndo()
        var copy = saved
        copy.isDarkTheme = target == .dark
        assign(copy.clamped(), to: target)
        revision += 1
        persist()
    }

    /// v6.25: применить именованный стиль с SSD (обе темы сразу: светлая и
    /// тёмная) с шагом `Отмена` — лист «Вид Журнала» обновляется на месте.
    func applyRemoteStyle(light remoteLight: V5LogAppearance, dark remoteDark: V5LogAppearance) {
        pushUndo()
        var l = remoteLight
        l.isDarkTheme = false
        var d = remoteDark
        d.isDarkTheme = true
        light = l.clamped()
        dark = d.clamped()
        revision += 1
        persist()
    }

    /// «Сбросить» — настройки этой темы по умолчанию (с шагом `Отмена`).
    func reset(_ target: V5LogThemeTarget) {
        pushUndo()
        assign(.defaultAppearance(forDark: target == .dark), to: target)
        revision += 1
        persist()
    }

    // MARK: Внутреннее

    private func assign(_ value: V5LogAppearance, to target: V5LogThemeTarget) {
        if target == .dark { dark = value } else { light = value }
    }

    private func pushUndo() {
        let snapshot = (light: light, dark: dark)
        if let last = undoStack.last, last.light == snapshot.light, last.dark == snapshot.dark {
            return
        }
        undoStack.append(snapshot)
        if undoStack.count > maxUndo { undoStack.removeFirst(undoStack.count - maxUndo) }
        canUndo = !undoStack.isEmpty
    }

    private func persist() {
        let encoder = JSONEncoder()
        if let data = try? encoder.encode(light) {
            defaults.set(data, forKey: Key.light)
        }
        if let data = try? encoder.encode(dark) {
            defaults.set(data, forKey: Key.dark)
        }
    }

    private func persistSaved() {
        let encoder = JSONEncoder()
        if let savedLight, let data = try? encoder.encode(savedLight) {
            defaults.set(data, forKey: Key.savedLight)
        }
        if let savedDark, let data = try? encoder.encode(savedDark) {
            defaults.set(data, forKey: Key.savedDark)
        }
    }
}

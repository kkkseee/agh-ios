import SwiftUI
import UIKit

// MARK: - Режим темы

enum AppThemeMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "Системная"
        case .light: return "Светлая"
        case .dark: return "Тёмная"
        }
    }

    var icon: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.fill"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

// MARK: - Цвета, которые помнит пользователь

/// Режим темы и настраиваемые цвета приложения. Всё лежит в UserDefaults,
/// поэтому переживает перезапуск; пустая строка = «цвет по умолчанию».
@MainActor
final class ThemeSettings: ObservableObject {
    private enum Key {
        static let mode = "theme_mode"
        static let accent = "theme_accent_hex"
        static let button = "theme_button_hex"
        static let text = "theme_text_hex"
    }

    @Published var mode: AppThemeMode {
        didSet { defaults.set(mode.rawValue, forKey: Key.mode) }
    }
    @Published var accentHex: String {
        didSet { defaults.set(accentHex, forKey: Key.accent) }
    }
    @Published var buttonHex: String {
        didSet { defaults.set(buttonHex, forKey: Key.button) }
    }
    @Published var textHex: String {
        didSet { defaults.set(textHex, forKey: Key.text) }
    }

    private let defaults = UserDefaults.standard

    init() {
        mode = AppThemeMode(rawValue: defaults.string(forKey: Key.mode) ?? "") ?? .system
        accentHex = defaults.string(forKey: Key.accent) ?? ""
        buttonHex = defaults.string(forKey: Key.button) ?? ""
        textHex = defaults.string(forKey: Key.text) ?? ""
    }

    var colorScheme: ColorScheme? { mode.colorScheme }

    var accent: Color? { Color(hexString: accentHex) }
    var button: Color? { Color(hexString: buttonHex) }
    var text: Color? { Color(hexString: textHex) }

    var hasCustomColors: Bool {
        !(accentHex.isEmpty && buttonHex.isEmpty && textHex.isEmpty)
    }

    func resetColors() {
        accentHex = ""
        buttonHex = ""
        textHex = ""
    }
}

// MARK: - HEX ⇄ Color

extension Color {
    /// "#RRGGBB" или "#RRGGBBAA"; nil — пустая/битая строка.
    init?(hexString: String) {
        var s = hexString.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6 || s.count == 8, let value = UInt64(s, radix: 16) else { return nil }
        let r, g, b, a: Double
        if s.count == 8 {
            r = Double((value >> 24) & 0xFF) / 255
            g = Double((value >> 16) & 0xFF) / 255
            b = Double((value >> 8) & 0xFF) / 255
            a = Double(value & 0xFF) / 255
        } else {
            r = Double((value >> 16) & 0xFF) / 255
            g = Double((value >> 8) & 0xFF) / 255
            b = Double(value & 0xFF) / 255
            a = 1
        }
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }

    var hexString: String {
        let ui = UIColor(self)
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        guard ui.getRed(&r, green: &g, blue: &b, alpha: &a) else { return "" }
        return String(format: "#%02X%02X%02X",
                      Int(round(r * 255)), Int(round(g * 255)), Int(round(b * 255)))
    }
}

import Foundation

// MARK: - v5.3.0: быстрый запуск в нужную вкладку
//
// `aghmanager://log`, `aghmanager://home`, `aghmanager://media`, `aghmanager://more`
// открывают приложение сразу на нужной вкладке, `aghmanager://events` — вкладку
// «Другое» с уже открытым экраном «События дома».
//
// Из «Команд», Пункта управления и LiveContainer одна ссылка заменяет три тапа:
// `livecontainer://livecontainer-launch?bundle-name=com.fibeo.aghmanager&open-url=<base64>`
// (в `open-url` — base64 от нашей ссылки, иначе LiveContainer её не передаст).

enum AGHDeepLink {
    static let scheme = "aghmanager"
    /// Вкладка (`V5Tab.rawValue`), выбранная ссылкой.
    static let tabKey = "v5_tab"
    /// Экран (`V5Sheet.rawValue`), который надо открыть после перехода.
    static let sheetKey = "v5_pending_sheet"
    /// Пакет приложения для ссылок LiveContainer.
    static let bundleID = "com.fibeo.aghmanager"

    /// Разбирает `aghmanager://…`. `false` — чужая ссылка или неизвестный адрес,
    /// тогда приложение ведёт себя как обычно.
    @discardableResult
    static func handle(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == scheme else { return false }
        let host = (url.host ?? "").lowercased()
        let path = url.path
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .lowercased()
        switch host.isEmpty ? path : host {
        case "log", "журнал":
            select(tab: .log)
        case "home", "дом":
            select(tab: .home)
        case "media", "медиа":
            select(tab: .media)
        case "more", "ещё", "еще":
            select(tab: .more)
        case "events", "события":
            select(tab: .more)
            UserDefaults.standard.set(V5Sheet.events.rawValue, forKey: sheetKey)
        default:
            return false
        }
        return true
    }

    private static func select(tab: V5Tab) {
        UserDefaults.standard.set(tab.rawValue, forKey: tabKey)
    }

    /// Готовая ссылка для LiveContainer: `open-url` — base64 от `aghmanager://…`.
    /// `+`, `/` и `=` кодируются, чтобы ссылка не развалилась в «Командах».
    static func liveContainerLink(to target: String) -> String {
        let deep = "\(scheme)://\(target)"
        let base64 = Data(deep.utf8).base64EncodedString()
        let encoded = base64
            .replacingOccurrences(of: "+", with: "%2B")
            .replacingOccurrences(of: "/", with: "%2F")
            .replacingOccurrences(of: "=", with: "%3D")
        return "livecontainer://livecontainer-launch?bundle-name=\(bundleID)&open-url=\(encoded)"
    }
}

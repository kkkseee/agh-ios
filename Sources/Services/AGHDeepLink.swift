import Foundation

// MARK: - v5.3.0: быстрый запуск в нужную вкладку
//
// `aghmanager://log`, `aghmanager://home`, `aghmanager://media`, `aghmanager://more`
// открывают приложение сразу на нужной вкладке, `aghmanager://events` — вкладку
// «Другое» с уже открытым экраном «События дома».
//
// Из «Команд», Пункта управления и LiveContainer одна ссылка заменяет три тапа:
// `livecontainer://livecontainer-launch?bundle-name=com.fibeo.aghmanager.app
// &container-folder-name=<UUID>&open-url=<base64>`
// (в `open-url` — base64 от нашей ссылки, иначе LiveContainer её не передаст).

enum AGHDeepLink {
    static let scheme = "aghmanager"
    /// Вкладка (`V5Tab.rawValue`), выбранная ссылкой.
    static let tabKey = "v5_tab"
    /// Экран (`V5Sheet.rawValue`), который надо открыть после перехода.
    static let sheetKey = "v5_pending_sheet"
    /// v6.8: `aghmanager://cid?iid=…` — IID, который надо подставить в поле.
    static let iidKey = "v5_pkey_pending_iid"
    /// v6.8: вкладка экрана «Ключи и CID» (`cid` / `check` / `feeds` / `saved` / `history`).
    static let pkeyTabKey = "v5_pkey_tab"
    /// Пакет приложения для ссылок LiveContainer.
    static let bundleID = "com.fibeo.aghmanager"

    /// Имя `.app`-папки, которое ждёт LiveContainer.
    ///
    /// v5.3.1: LiveContainer ищет установленное приложение по папке
    /// `com.fibeo.aghmanager.app`, а не по голому Bundle ID — со
    /// `bundle-name=com.fibeo.aghmanager` ссылка не запускала ничего.
    /// Внутри LiveContainer бандл лежит именно в такой папке, поэтому берём
    /// имя из пути; при обычной установке (SideStore) папка называется
    /// `AdGuardHomeManager.app` — этого имени LiveContainer не знает,
    /// и тогда подставляем проверенный вариант.
    static var liveContainerBundleName: String {
        let folder = Bundle.main.bundleURL.lastPathComponent
        if folder.hasSuffix(".app"), folder.lowercased().hasPrefix(bundleID.lowercased()) {
            return folder
        }
        return "\(bundleID).app"
    }

    /// Папка контейнера текущей копии приложения.
    ///
    /// v5.3.1: в LiveContainer у каждого экземпляра свой контейнер с именем
    /// UUID (восемь-четыре-четыре-четыре-двенадцать шестнадцатеричных знаков).
    /// Без `container-folder-name` LiveContainer не знает, какой экземпляр
    /// запускать. Обычная установка тоже живёт в UUID-папке, поэтому ссылку
    /// стоит копировать из той копии приложения, которая стоит в LiveContainer.
    static var containerFolderName: String? {
        let folder = URL(fileURLWithPath: NSHomeDirectory()).lastPathComponent
        return isUUID(folder) ? folder : nil
    }

    /// `8-4-4-4-12` из шестнадцатеричных цифр.
    static func isUUID(_ value: String) -> Bool {
        let parts = value.split(separator: "-", omittingEmptySubsequences: false)
        let lengths = [8, 4, 4, 4, 12]
        guard parts.count == lengths.count else { return false }
        for (part, length) in zip(parts, lengths) where part.count != length { return false }
        return value.allSatisfy { $0.isHexDigit || $0 == "-" }
    }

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
        case "cid", "pkey", "keys", "ключи":
            // v6.8: сразу «Ключи и CID» на вкладке ввода IID.
            select(tab: .more)
            UserDefaults.standard.set(V5Sheet.pkey.rawValue, forKey: sheetKey)
            UserDefaults.standard.set("cid", forKey: pkeyTabKey)
            if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
               let iid = comps.queryItems?.first(where: { $0.name.lowercased() == "iid" })?.value,
               !iid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                UserDefaults.standard.set(iid, forKey: iidKey)
            }
        case "clipboard", "paste", "буфер":
            // v6.8: текст из буфера → файл в LocalFiles и сразу просмотр
            // (команда iOS Shortcuts внутри LiveContainer).
            MainActor.assumeIsolated {
                LocalFilesStore.shared.importClipboard()
            }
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
        var link = "livecontainer://livecontainer-launch?bundle-name=\(liveContainerBundleName)"
        if let container = containerFolderName {
            link += "&container-folder-name=\(container)"
        }
        return link + "&open-url=\(encoded)"
    }
}

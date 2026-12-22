import SwiftUI

@main
struct AdGuardHomeManagerApp: App {
    @StateObject private var client = AGHClient()
    @StateObject private var nextdns = NextDNSClient()
    @StateObject private var router = RouterClient()
    @StateObject private var theme = ThemeSettings()
    @StateObject private var tools = ToolsClient()
    @StateObject private var route = RouteManager.shared

    init() {
        // v6.17: trackers.json (686 КБ) декодируется в фоне с самого старта.
        TrackerLookup.warmUp()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(client)
                .environmentObject(nextdns)
                .environmentObject(router)
                .environmentObject(theme)
                .environmentObject(tools)
                .environmentObject(route)
                .preferredColorScheme(theme.colorScheme)
                // v5.3.0: aghmanager://log|home|media|more|events — сразу нужная
                // вкладка; из «Команд» и LiveContainer это одна ссылка.
                // v6.0 (build 57): файл из Telegram, Safari или «Файлов»
                // (`file://…`) копируется в Documents/LocalFiles и открывается
                // во встроенном просмотрщике — .conf и любые расширения.
                .onOpenURL { url in
                    if url.isFileURL {
                        LocalFilesStore.shared.openExternal(url)
                        return
                    }
                    _ = AGHDeepLink.handle(url)
                }
        }
    }
}

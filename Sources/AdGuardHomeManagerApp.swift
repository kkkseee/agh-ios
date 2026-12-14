import SwiftUI

@main
struct AdGuardHomeManagerApp: App {
    @StateObject private var client = AGHClient()
    @StateObject private var nextdns = NextDNSClient()
    @StateObject private var router = RouterClient()
    @StateObject private var theme = ThemeSettings()
    @StateObject private var tools = ToolsClient()
    @StateObject private var route = RouteManager.shared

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
                .onOpenURL { url in
                    _ = AGHDeepLink.handle(url)
                }
        }
    }
}

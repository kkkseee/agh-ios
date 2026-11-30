import SwiftUI

@main
struct AdGuardHomeManagerApp: App {
    @StateObject private var client = AGHClient()
    @StateObject private var nextdns = NextDNSClient()
    @StateObject private var router = RouterClient()
    @StateObject private var theme = ThemeSettings()
    @StateObject private var tools = ToolsClient()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(client)
                .environmentObject(nextdns)
                .environmentObject(router)
                .environmentObject(theme)
                .environmentObject(tools)
                .preferredColorScheme(theme.colorScheme)
        }
    }
}

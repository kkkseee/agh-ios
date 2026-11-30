import SwiftUI

@main
struct AdGuardHomeManagerApp: App {
    @StateObject private var client = AGHClient()
    @StateObject private var nextdns = NextDNSClient()
    @StateObject private var router = RouterClient()
    @StateObject private var theme = ThemeSettings()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(client)
                .environmentObject(nextdns)
                .environmentObject(router)
                .environmentObject(theme)
                .preferredColorScheme(theme.colorScheme)
        }
    }
}

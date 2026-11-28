import SwiftUI

@main
struct AdGuardHomeManagerApp: App {
    @StateObject private var client = AGHClient()
    @StateObject private var nextdns = NextDNSClient()
    @StateObject private var router = RouterClient()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(client)
                .environmentObject(nextdns)
                .environmentObject(router)
                .preferredColorScheme(.dark)
        }
    }
}

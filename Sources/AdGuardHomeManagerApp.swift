import SwiftUI

@main
struct AdGuardHomeManagerApp: App {
    @StateObject private var client = AGHClient()
    @StateObject private var nextdns = NextDNSClient()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(client)
                .environmentObject(nextdns)
                .preferredColorScheme(.dark)
        }
    }
}

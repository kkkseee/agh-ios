import SwiftUI

@main
struct AdGuardHomeManagerApp: App {
    @StateObject private var client = AGHClient()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(client)
                .preferredColorScheme(.dark)
        }
    }
}

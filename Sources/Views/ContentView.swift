import SwiftUI

struct ContentView: View {
    @EnvironmentObject var client: AGHClient

    var body: some View {
        Group {
            if client.config == nil {
                LoginView()
            } else {
                TabView(selection: $client.selectedTab) {
                    DashboardView()
                        .tabItem {
                            Label("Обзор", systemImage: "shield.checkered")
                        }
                        .tag(0)
                    QueryLogView()
                        .tabItem {
                            Label("Журнал", systemImage: "list.bullet.rectangle")
                        }
                        .tag(1)
                    ClientsView()
                        .tabItem {
                            Label("Устройства", systemImage: "desktopcomputer")
                        }
                        .tag(2)
                    FiltersAndSettingsView()
                        .tabItem {
                            Label("Управление", systemImage: "slider.horizontal.3")
                        }
                        .tag(3)
                }
                .tint(Color(red: 0.41, green: 0.76, blue: 0.49))
                .task {
                    if client.status == nil {
                        await client.refreshAll()
                    }
                }
            }
        }
    }
}

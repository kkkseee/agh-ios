import SwiftUI

struct ContentView: View {
    @EnvironmentObject var client: AGHClient

    var body: some View {
        Group {
            if client.config == nil {
                LoginView()
            } else {
                TabView {
                    DashboardView()
                        .tabItem {
                            Label("Обзор", systemImage: "shield.checkered")
                        }
                    QueryLogView()
                        .tabItem {
                            Label("Журнал", systemImage: "list.bullet.rectangle")
                        }
                    ClientsView()
                        .tabItem {
                            Label("Устройства", systemImage: "desktopcomputer")
                        }
                    FiltersAndSettingsView()
                        .tabItem {
                            Label("Управление", systemImage: "slider.horizontal.3")
                        }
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

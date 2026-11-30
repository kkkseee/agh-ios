import SwiftUI

enum AGHDataSource: String, CaseIterable, Identifiable {
    case agh
    case nextdns
    case router

    var id: String { rawValue }

    var title: String {
        switch self {
        case .agh: return "Flint 4"
        case .nextdns: return "NextDNS"
        case .router: return "Роутер"
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var nextdns: NextDNSClient
    @EnvironmentObject var theme: ThemeSettings
    @AppStorage("agh_data_source") private var sourceRaw: String = AGHDataSource.agh.rawValue

    private var source: AGHDataSource {
        AGHDataSource(rawValue: sourceRaw) ?? .agh
    }

    /// Тинт кнопок и переключателей внутри экранов: свой цвет, иначе акцент, иначе цвет источника.
    private var buttonTint: Color {
        theme.button ?? theme.accent ?? sourceColor
    }

    /// Цвет источника по умолчанию: если пользователь не выбрал свой — как раньше.
    private var sourceColor: Color {
        switch source {
        case .agh: return Color(red: 0.41, green: 0.76, blue: 0.49)
        case .nextdns: return Color(red: 0.20, green: 0.60, blue: 0.98)
        case .router: return Color(red: 0.62, green: 0.44, blue: 0.98)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Источник", selection: Binding(
                get: { source },
                set: { sourceRaw = $0.rawValue }
            )) {
                ForEach(AGHDataSource.allCases) { s in
                    Text(s.title).tag(s)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 8)

            Group {
                if source == .agh {
                    aghContent
                } else if source == .router {
                    RouterView()
                        .tint(buttonTint)
                } else {
                    nextDNSContent
                }
            }
        }
        .tint(theme.accent ?? sourceColor)
        .foregroundStyle(theme.text ?? Color.primary)
    }

    @ViewBuilder
    private var aghContent: some View {
        if client.config == nil {
            LoginView()
        } else {
            TabView(selection: $client.selectedTab) {
                DashboardView()
                    .tint(buttonTint)
                    .tabItem {
                        Label("Обзор", systemImage: "shield.checkered")
                    }
                    .tag(0)
                QueryLogView()
                    .tint(buttonTint)
                    .tabItem {
                        Label("Журнал", systemImage: "list.bullet.rectangle")
                    }
                    .tag(1)
                ClientsView()
                    .tint(buttonTint)
                    .tabItem {
                        Label("Устройства", systemImage: "desktopcomputer")
                    }
                    .tag(2)
                FiltersAndSettingsView()
                    .tint(buttonTint)
                    .tabItem {
                        Label("Управление", systemImage: "slider.horizontal.3")
                    }
                    .tag(3)
            }
            .task {
                if client.status == nil {
                    await client.refreshAll()
                }
            }
        }
    }

    @ViewBuilder
    private var nextDNSContent: some View {
        TabView(selection: $nextdns.selectedTab) {
            NextDNSDashboardView()
                .tint(buttonTint)
                .tabItem {
                    Label("Обзор", systemImage: "chart.bar.fill")
                }
                .tag(0)
            NextDNSLogView()
                .tint(buttonTint)
                .tabItem {
                    Label("Журнал", systemImage: "list.bullet.rectangle")
                }
                .tag(1)
            NextDNSListsView()
                .tint(buttonTint)
                .tabItem {
                    Label("Списки", systemImage: "hand.raised")
                }
                .tag(2)
            NextDNSSettingsView()
                .tint(buttonTint)
                .tabItem {
                    Label("Настройки", systemImage: "gearshape")
                }
                .tag(3)
        }
        .task {
            if nextdns.profiles.isEmpty {
                await nextdns.loadProfiles()
            }
        }
    }
}

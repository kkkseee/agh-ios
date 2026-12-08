import SwiftUI

// MARK: - v5.0: корневой каркас на пять вкладок

/// Пять мест приложения. Вкладка — это не источник данных, а смысл:
/// что я хочу сделать (посмотреть, разобраться, настроить).
enum V5Tab: String, CaseIterable, Identifiable {
    case home
    case log
    case network
    case media
    case more

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Дом"
        case .log: return "Журнал"
        case .network: return "Сеть"
        case .media: return "Медиа"
        case .more: return "Ещё"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .log: return "list.bullet.rectangle"
        case .network: return "network"
        case .media: return "play.circle"
        case .more: return "ellipsis.circle"
        }
    }
}

/// Новый корень v5.0. Включается флагом `ui_v5` (по умолчанию включён в beta),
/// выключается в «Ещё → Приложение → Классический интерфейс»; тогда показывается
/// прежний `ContentView` со всеми старыми вкладками.
///
/// Лицо, маршрут «дом ↔ Tailscale», опрос сети и мини-плеер остаются в `ContentView`:
/// каркас только меняет то, что видно внутри, и ничего не выключает.
struct RootV5View: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var theme: ThemeSettings
    @AppStorage("v5_tab") private var tabRaw = V5Tab.home.rawValue

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    private var tab: Binding<V5Tab> {
        Binding(
            get: { V5Tab(rawValue: tabRaw) ?? .home },
            set: { tabRaw = $0.rawValue }
        )
    }

    var body: some View {
        TabView(selection: tab) {
            HomeV5View()
                .tabItem { Label(V5Tab.home.title, systemImage: V5Tab.home.icon) }
                .tag(V5Tab.home)

            LogV5View()
                .tabItem { Label(V5Tab.log.title, systemImage: V5Tab.log.icon) }
                .tag(V5Tab.log)

            NetworkV5View()
                .tabItem { Label(V5Tab.network.title, systemImage: V5Tab.network.icon) }
                .tag(V5Tab.network)

            MediaV5View()
                .tabItem { Label(V5Tab.media.title, systemImage: V5Tab.media.icon) }
                .tag(V5Tab.media)

            MoreV5View()
                .tabItem { Label(V5Tab.more.title, systemImage: V5Tab.more.icon) }
                .tag(V5Tab.more)
        }
        .tint(accent)
    }
}

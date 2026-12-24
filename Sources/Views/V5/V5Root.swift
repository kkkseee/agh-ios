import SwiftUI

// MARK: - v5.2.1: корневой каркас на четыре вкладки
//
// Четыре места приложения. Вкладка — это не источник данных, а смысл:
// что я хочу сделать (посмотреть, разобраться, посмотреть медиа, настроить).
//
// v5.2.1: «Сеть» и «Ещё» объединены в одну вкладку «Другое» — пятой вкладки
// больше нет, а все пункты обеих живут в `MoreV5View` пятью секциями.

/// 6.1: повторный тап по вкладке «Журнал» просит ленту прокрутиться
/// в самое начало. Уведомление шлёт `RootV5View`, слушает `LogV5View`.
extension Notification.Name {
    static let v5LogScrollToTop = Notification.Name("v5LogScrollToTop")
}

enum V5Tab: String, CaseIterable, Identifiable {
    case home
    case log
    case media
    case more

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Дом"
        case .log: return "Журнал"
        case .media: return "Медиа"
        case .more: return "Другое"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .log: return "list.bullet.rectangle"
        case .media: return "play.circle"
        case .more: return "square.grid.2x2"
        }
    }
}

/// Новый корень v5.0. Включается флагом `ui_v5` (по умолчанию включён в beta),
/// выключается в «Другое → Приложение → Классический интерфейс»; тогда
/// показывается прежний `ContentView` со всеми старыми вкладками.
///
/// Лицо, маршрут «дом ↔ Tailscale», опрос сети и мини-плеер остаются в `ContentView`:
/// каркас только меняет то, что видно внутри, и ничего не выключает.
struct RootV5View: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var theme: ThemeSettings
    @AppStorage("v5_tab") private var tabRaw = V5Tab.home.rawValue

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    /// v5.2.1: сохранённое «network» от прошлых версий ведёт на «Другое»,
    /// иначе после обновления приложение открылось бы на «Доме» и вкладка
    /// будто пропала.
    private var currentTab: V5Tab {
        if tabRaw == "network" { return .more }
        return V5Tab(rawValue: tabRaw) ?? .home
    }

    /// 6.1: `TabView` вызывает этот set даже при повторном тапе по уже
    /// выбранной вкладке (значение не меняется, но set срабатывает).
    /// Так ловим второй тап по «Журналу» и просим ленту прокрутиться наверх.
    private var tab: Binding<V5Tab> {
        Binding(
            get: { currentTab },
            set: { newValue in
                if newValue == currentTab {
                    if newValue == .log {
                        NotificationCenter.default.post(name: .v5LogScrollToTop, object: nil)
                    }
                    return
                }
                tabRaw = newValue.rawValue
            }
        )
    }

    var body: some View {
        TabView(selection: tab) {
            HomeV5View()
                .tabItem { Label(V5Tab.home.title, systemImage: V5Tab.home.icon) }
                .tag(V5Tab.home)

            // v6.33: тонкая обёртка-наблюдатель; сама LogV5View не подписана
            // на @EnvironmentObject client/nextdns (см. LogV5HostView).
            LogV5HostView()
                .tabItem { Label(V5Tab.log.title, systemImage: V5Tab.log.icon) }
                .tag(V5Tab.log)

            MediaV5View()
                .tabItem { Label(V5Tab.media.title, systemImage: V5Tab.media.icon) }
                .tag(V5Tab.media)

            MoreV5View()
                .tabItem { Label(V5Tab.more.title, systemImage: V5Tab.more.icon) }
                .tag(V5Tab.more)
        }
        .tint(accent)
        .task {
            // Один раз переписываем старое значение, чтобы миграция не
            // зависела от того, какой экран откроется первым.
            if tabRaw == "network" { tabRaw = V5Tab.more.rawValue }
        }
    }
}

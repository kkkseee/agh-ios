import SwiftUI
import Combine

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
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var route: RouteManager
    @AppStorage("agh_data_source") private var sourceRaw: String = AGHDataSource.agh.rawValue
    /// Последняя открытая вкладка внутри источника — переживает перезапуск.
    @AppStorage("agh_last_tab") private var aghTab: Int = 0
    @AppStorage("nextdns_last_tab") private var nextdnsTab: Int = 0
    @AppStorage("agh_faceid_lock") private var faceIDLock = false
    /// v5.0: новый каркас на пять вкладок. По умолчанию включён в beta;
    /// выключается в «Другое → Приложение → Классический интерфейс».
    @AppStorage("ui_v5") private var uiV5 = true
    /// Последняя вкладка нового каркаса — переживает перезапуск.
    @AppStorage("v5_tab") private var v5TabRaw = V5Tab.home.rawValue
    @Environment(\.scenePhase) private var scenePhase
    @State private var unlocked = false
    /// v6.17: не наблюдаем весь LocalFilesStore в корне (любое изменение папки
    /// перерисовывало всё приложение) — только файл, пришедший извне.
    @State private var pendingLocalFile: LocalFileItem?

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
        Group {
            if faceIDLock && !unlocked {
                AppLockScreen(unlocked: $unlocked)
                    .environmentObject(theme)
            } else {
                mainBody
            }
        }
        .onAppear {
            wireTools()
            route.start()
            // v5.2.4: очередь съёмки живёт между запусками — докачиваем при старте.
            // v6.17: load() читает диск в фоне (async), а не синхронно до первого кадра.
            Task {
                await UploadQueue.shared.load()
                UploadQueue.shared.resume(tools: tools)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // При выходе из фона сразу проверяем, где мы: домашний Wi-Fi или Tailscale.
            guard phase == .active else { return }
            Task {
                await route.resolve(force: true)
                await UploadQueue.shared.load()
                UploadQueue.shared.resume(tools: tools)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .routeChanged)) { _ in
            wireTools()
            // Сменился адрес — перечитываем данные активного экрана с нового хоста.
            Task { await refreshActive() }
        }
        // v6.0 (build 57): «Открыть в AdGuard Home» из Telegram, Safari или
        // «Файлов» — файл уже скопирован в Documents/LocalFiles, показываем его.
        .sheet(item: $pendingLocalFile, onDismiss: {
            LocalFilesStore.shared.pendingOpen = nil
        }) { file in
            LocalFilesView(initialFile: file)
                .environmentObject(theme)
        }
        .onReceive(LocalFilesStore.shared.$pendingOpen) { pendingLocalFile = $0 }
        .task(id: "\(uiV5)-\(sourceRaw)-\(client.selectedTab)-\(v5TabRaw)") {
            wireTools()
            await liveLoop()
        }
    }

    /// Связывает имя устройства из AdGuard Home и адрес роутера с ToolsClient.
    /// v4.2.0: адрес берётся из RouteManager — дом или Tailscale.
    private func wireTools() {
        let base = route.base(for: client.config?.routerURL)
        if tools.baseURL != base { tools.baseURL = base }
        // тот же адрес роутера нужен плееру для Range-потоков с SSD
        if MediaPlayer.shared.baseURL != base { MediaPlayer.shared.baseURL = base }
        tools.aghNameResolver = { ip in client.deviceName(for: ip) }
        // v6.5: ключ X-AGH-Token и токен медиасервера — один запрос к роутеру,
        // если в Keychain их ещё нет. Дальше ключ уходит в каждом запросе.
        AGHTokenStore.shared.baseURL = base
        Task { await AGHTokenStore.shared.fetch() }
    }

    /// v5.0: на новом каркасе живые данные нужны только «Дому».
    /// Журнал опрашивает себя сам (2 с), остальные вкладки — по запросу.
    private func refreshActiveV5() async {
        let tab = V5Tab(rawValue: v5TabRaw) ?? .home
        await route.resolve()
        guard tab == .home else { return }
        await client.refreshDashboardLive()
        if Date().timeIntervalSince(tools.devicesLoadedAt) > 8 {
            // v6.17: фоновый цикл — без isLoadingDevices и перерисовок тех же данных.
            await tools.loadDevices(silent: true)
        }
    }

    /// Тихий авто-поллинг активного экрана: сразу при входе (данные уже на экране)
    /// и дальше каждые 4 секунды.
    private func liveLoop() async {
        while !Task.isCancelled {
            await refreshActive()
            try? await Task.sleep(nanoseconds: 4_000_000_000)
        }
    }

    private func refreshActive() async {
        if uiV5 {
            await refreshActiveV5()
            return
        }
        switch source {
        case .agh:
            switch client.selectedTab {
            case 1:
                await client.refreshQueryLogOnly()
            case 2:
                await tools.loadDevices(silent: true)
            case 3:
                // «Управление»: динамических данных каждые 4 секунды нет.
                // Обновление @Published filtering заставляло List перестраивать
                // ячейки прямо во время прокрутки.
                break
            default:
                // «Обзор»: лёгкий статус и статистика без 500 строк журнала.
                await client.refreshDashboardLive()
            }
            // v4.2.0: раз в круг проверяем, тот ли адрес (дом ↔ Tailscale).
            await route.resolve()
            // тихая предзагрузка: к моменту перехода на «Устройства» список уже свежий
            if client.selectedTab == 0 || client.selectedTab == 1,
               Date().timeIntervalSince(tools.devicesLoadedAt) > 8 {
                await tools.loadDevices(silent: true)
            }
        case .nextdns:
            if nextdns.selectedTab == 1 {
                await nextdns.refreshLogsLive()
            }
        case .router:
            await tools.loadDevices(silent: true)
        }
    }

    private var mainBody: some View {
        VStack(spacing: 0) {
            if uiV5 {
                // v5.0: пять вкладок поверх тех же экранов.
                RootV5View()
            } else {
                // Классический интерфейс v4.2.4 — без изменений.
                legacySourcePicker
                legacyContent
            }
        }
        .background(AuroraBackground(accent: theme.accent ?? sourceColor))
        .tint(theme.accent ?? sourceColor)
        .foregroundStyle(theme.text ?? Color.primary)
        // v3.3: мини-плеер живёт поверх всех вкладок — звук не прерывается.
        // v3.3.3: на вкладках с системным TabView снизу добавляем 50 pt, чтобы
        // плашка парила над кнопками «Обзор/Журнал/Устройства/Управление», а не
        // перекрывала их. На «Роутере» TabView нет — отступ 4 pt.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            MiniPlayerBar(tabBarInset: (!uiV5 && source == .router) ? 4 : 50)
                .environmentObject(theme)
                .animation(.easeInOut(duration: 0.2), value: MediaPlayer.shared.current?.path)
        }
    }

    // MARK: - Классический интерфейс (v4.2.4)

    /// Прежний переключатель источников. Показывается, когда `ui_v5` выключен.
    private var legacySourcePicker: some View {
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
    }

    /// Прежнее содержимое: четыре вкладки AGH, экран роутера или четыре вкладки NextDNS.
    @ViewBuilder
    private var legacyContent: some View {
        if source == .agh {
            aghContent
        } else if source == .router {
            RouterView()
                .tint(buttonTint)
        } else {
            nextDNSContent
        }
    }

    @ViewBuilder
    private var aghContent: some View {
        if client.config == nil {
            LoginView()
        } else {
            TabView(selection: Binding(
                get: { client.selectedTab },
                set: { value in
                    client.selectedTab = value
                    aghTab = value
                }
            )) {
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
                // вернуть последнюю открытую вкладку (если пользователь ещё не переключил её)
                if client.selectedTab == 0, aghTab != 0 {
                    client.selectedTab = aghTab
                }
                if client.status == nil {
                    await client.refreshAll()
                }
            }
        }
    }

    @ViewBuilder
    private var nextDNSContent: some View {
        TabView(selection: Binding(
            get: { nextdns.selectedTab },
            set: { value in
                nextdns.selectedTab = value
                nextdnsTab = value
            }
        )) {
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
            if nextdns.selectedTab == 0, nextdnsTab != 0 {
                nextdns.selectedTab = nextdnsTab
            }
            if nextdns.profiles.isEmpty {
                await nextdns.loadProfiles()
            }
        }
    }
}

import SwiftUI

// MARK: - v5.0: общие элементы нового каркаса
//
// Новый корень собран из уже существующих экранов и карточек. Здесь лежит только
// «клей»: строка-хаб, заголовок группы, мини-плитка и хост шторок, чтобы вкладки
// не повторяли один и тот же код по десять раз.

/// Заголовок группы внутри вкладки: «Дом», «Снаружи», «Диагностика».
struct V5GroupHeader: View {
    let title: String
    var tint: Color = .secondary

    var body: some View {
        Text(title.uppercased())
            .font(.system(size: 10, weight: .bold))
            .kerning(0.6)
            .foregroundStyle(tint.opacity(0.85))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .padding(.top, 10)
    }
}

/// Строка-хаб: открывает готовый экран. Справа — короткое значение, если оно известно.
struct V5HubRow: View {
    let icon: String
    let title: String
    var subtitle: String? = nil
    var value: String? = nil
    var valueTint: Color? = nil
    var tint: Color = .secondary
    var action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(tint.opacity(0.14))
                    Image(systemName: icon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(tint)
                }
                .frame(width: 29, height: 29)

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 6)

                if let value, !value.isEmpty {
                    Text(value)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(valueTint ?? Color.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Мини-плитка на «Доме»: подпись, крупное значение и пояснение.
struct V5MiniTile: View {
    let icon: String
    let title: String
    let value: String
    let caption: String
    var tint: Color = .secondary
    var action: (() -> Void)? = nil

    var body: some View {
        Group {
            if let action {
                Button {
                    Haptics.tap()
                    action()
                } label: { content }
                .buttonStyle(.plain)
            } else {
                content
            }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 9, weight: .semibold))
                Text(title)
                    .font(.system(size: 9.5, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(caption)
                .font(.system(size: 8.5))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .glassCard(corner: 14, tint: tint, padding: 0)
    }
}

// MARK: - Чипы и поиск (v5.2)

/// Чип-переключатель нового каркаса: один вид для фильтров журнала, списков и
/// маршрута домена. Раньше каждый экран рисовал свою капсулу — теперь одна.
struct V5Chip: View {
    let title: String
    var icon: String? = nil
    var tint: Color = .secondary
    var active: Bool = false
    var count: Int? = nil
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 4) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 9.5, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                if let count {
                    Text("\(count)")
                        .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                        .opacity(0.75)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .foregroundStyle(active ? tint : Color.secondary)
            .glassPill(tint: tint, active: active)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// Поле поиска в стиле V5: без навбара, с кнопкой сброса.
struct V5SearchField: View {
    let placeholder: String
    @Binding var text: String
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
            TextField(placeholder, text: $text)
                .font(.system(size: 12.5))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !text.isEmpty {
                Button {
                    Haptics.tap()
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.7)
        )
    }
}

// MARK: - Какие экраны открываются из нового каркаса

/// Все пункты, которые v5 открывает шторкой. Это те же самые экраны, что жили
/// в старых вкладках, — ни один не переписан и не удалён.
enum V5Sheet: String, Identifiable {
    // Сеть
    case clients
    case routerDevices
    case guestWiFi
    case networkExtras
    case cloudflare
    case leakTest
    case services
    case tailscale
    case pc
    case ssh
    case diagnostics
    case logs
    case radar
    case speed
    case netcheck
    case ports
    case temp
    case backups
    case siteFix
    case routerClassic
    // Медиа
    case music
    case musicStats
    case files
    case downloads
    case torrentSearch
    case player
    case offlineCache
    // Ещё
    case blocklists
    case rewrites
    case filtersAndRules
    case tempAllow
    case theme
    case notifications
    case quickTiles
    case addDomain
    case nextdnsOverview
    case nextdnsLists
    case nextdnsSettings
    case nextdnsImport
    case connection
    // v5.1: экран подключения (режим и адреса) вместо пустой формы логина
    case connectionHub
    case stats
    // v5.1: «Метрики 24 ч» — RAM, SSD, °C и CPU с историей
    case metrics24
    // v5.1: карточки «Дома», которые быстрые плитки открывают одним тапом
    case travelCard
    case doctorCard
    case parityMap
    case sleep
    case events
    case safety
    // v5.2.2: журналы, которые раньше открывались чипами в шапке «Журнала».
    case wifiJournal
    case nextdnsLog
    // v5.3.3: служба Appleseum — установка .ipa с iPhone, по умолчанию выключена.
    case appleseum
    // v6.3: «Локатор» — круг семьи на карте, геозоны, чат и SOS.
    case locator
    // v6.0: локальные файлы на iPhone — любые расширения, правка и «Поделиться».
    case localFiles
    // v6.5: «Друзьям» — ссылки на файлы SSD и общий доступ по SFTPGo.
    case sharing
    // v6.5: ключ X-AGH-Token и токен медиасервера в Keychain.
    case security
    // v6.6: «Тест скорости DoH» — замер DNS-over-HTTPS и выбор серверов OpenClash.
    case dohBench
    // v6.7: «Ключи и CID» — PKeyMaster: CID по IID, проверка ключей, живые ленты.
    case pkey
    // v6.7: двойной Speedtest — «Прямой РФ» и «Зарубежный VPN».
    case speedtest
    // v6.7: почта @kiski.loc.cc (+ запасной mail.tm) — ящики, письма, коды.
    case tempMail
    // v6.8: встроенный браузер с изолированными cookies и Desktop/Mobile UA.
    case browser
    // v6.8: пульт ТВ — Apple TV 4K и LG C3 через `/cgi-bin/tv_remote`.
    case tvRemote
    // v6.8: скачивание видео по ссылке на SSD (`/cgi-bin/ytdl`).
    case videoDownload
    // v6.11: правила OpenClash в боевом порядке, списки GitHub и группы прокси.
    case clashRules
    // v6.16: «Расширения и память» — тумблеры служб роутера и свободная RAM.
    case extensions

    var id: String { rawValue }
}

/// Один хост на все шторки нового каркаса: каждый экран получает те же
/// environment-объекты, что и раньше, и непрозрачный фон (иначе iOS 27
/// просвечивает родителя после закрытия вложенного листа).
struct V5SheetHost: ViewModifier {
    @Binding var sheet: V5Sheet?
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var nextdns: NextDNSClient
    @EnvironmentObject var router: RouterClient
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @EnvironmentObject var route: RouteManager

    func body(content: Content) -> some View {
        content
            .sheet(item: $sheet) { item in
                Group {
                    switch item {
                    case .clients: V5ClientsView()
                    case .routerDevices: DeviceManagerView()
                    case .guestWiFi: GuestWiFiView()
                    case .networkExtras: NetworkExtrasView()
                    case .cloudflare: CloudflareIPView()
                    case .leakTest: LeakTestView()
                    case .services: V5NodesView()
                    case .tailscale: TailscaleView()
                    case .pc: PCControlView()
                    case .ssh: SSHTerminalView()
                    case .diagnostics: DiagnosticsView()
                    case .logs: LogsView()
                    case .radar: ConnectionsRadarView()
                    case .speed: NetworkSpeedView()
                    case .netcheck: NetCheckView()
                    case .ports: PortsAuditView()
                    case .temp: TempHistoryView()
                    case .backups: BackupsView()
                    case .siteFix: SiteFixView()
                    case .routerClassic: RouterView()
                    case .music: MusicLibraryView()
                    case .musicStats: MusicStatsView()
                    case .files: FileManagerView()
                    case .downloads: QbitBoardView()
                    case .torrentSearch: TorrentSearchView()
                    case .player: NowPlayingView()
                    case .offlineCache: OfflineCacheView()
                    case .blocklists: BlocklistsView()
                    case .rewrites: V5RewritesSheet()
                    case .filtersAndRules: V5FiltersView()
                    case .tempAllow: V5TempAllowSheet()
                    case .theme: ThemeSettingsView()
                    case .notifications:
                        NavigationStack {
                            List { NotificationsSettingsSection() }
                                .navigationTitle("Уведомления")
                                .navigationBarTitleDisplayMode(.inline)
                                .glassListBackground()
                        }
                    case .quickTiles: QuickTileSettingsView()
                    case .addDomain: V5DomainSheet()
                    case .nextdnsOverview: NextDNSDashboardView()
                    case .nextdnsLists: NextDNSListsView()
                    case .nextdnsSettings: NextDNSSettingsView()
                    case .nextdnsImport: NextDNSImportView()
                    case .connection: LoginView()
                    case .connectionHub: V5ConnectionView()
                    case .stats: StatsV5View()
                    case .metrics24: V5Metrics24View()
                    case .travelCard: V5TravelCardSheet()
                    case .doctorCard: V5DoctorCardSheet()
                    case .parityMap: ParityMapV5View()
                    case .sleep: SleepTimerSheet()
                    case .events: EventsTimelineView()
                    case .safety: SafetySnapshotsView()
                    case .wifiJournal: WiFiJournalV5View()
                    case .nextdnsLog: NextDNSLogView(showsCloseButton: true)
                    case .appleseum: V5AppleseumView()
                    case .locator: V5LocatorView()
                    case .localFiles: LocalFilesView()
                    case .sharing: V5SharingView()
                    case .security: V5SecurityView()
                    case .dohBench: V5DohBenchView()
                    case .pkey: V5PKeyView()
                    case .speedtest: V5SpeedtestView()
                    case .tempMail: V5TempMailView()
                    case .browser: V5BrowserView()
                    case .tvRemote: V5TVRemoteView()
                    case .videoDownload: V5VideoDownloadView()
                    case .clashRules: V5ClashRulesView()
                    case .extensions: V5ExtensionsView()
                    }
                }
                .environmentObject(client)
                .environmentObject(nextdns)
                .environmentObject(router)
                .environmentObject(tools)
                .environmentObject(theme)
                .environmentObject(route)
                .presentationBackground(Color(.systemGroupedBackground))
            }
    }
}

extension View {
    /// Все шторки нового каркаса одним модификатором.
    func v5Sheets(_ sheet: Binding<V5Sheet?>) -> some View {
        modifier(V5SheetHost(sheet: sheet))
    }
}

// MARK: - Заблокировать / разрешить домен одним листом

/// Плитка «Домен» на «Доме»: тот же вызов, что и «Добавить домен» в настройках.
struct V5DomainSheet: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var note: String?

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("example.com", text: $text)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                } header: {
                    Text("Домен")
                } footer: {
                    Text("Адрес можно вставить целиком — https:// и путь отброшу сам.")
                        .font(.caption2)
                }

                Section {
                    Button {
                        apply(block: true)
                    } label: {
                        Label("Заблокировать", systemImage: "hand.raised.fill")
                            .foregroundStyle(.red)
                    }
                    Button {
                        apply(block: false)
                    } label: {
                        Label("Разрешить", systemImage: "checkmark.shield.fill")
                            .foregroundStyle(.green)
                    }
                } footer: {
                    Text("Правило добавляется в пользовательские правила AdGuard Home и действует сразу на всей домашней сети.")
                        .font(.caption2)
                }

                if let note {
                    Section {
                        Text(note)
                            .font(.caption)
                            .foregroundStyle(accent)
                    }
                }
            }
            .navigationTitle("Домен")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func apply(block: Bool) {
        let domain = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .split(separator: "/").first.map(String.init) ?? ""
        guard !domain.isEmpty, domain.contains(".") else {
            Haptics.error()
            note = "Нужен домен вида example.com"
            return
        }
        Haptics.success()
        Task { await client.toggleBlockDomain(domain, block: block) }
        note = block ? "Заблокирован: \(domain)" : "Разрешён: \(domain)"
    }
}


// MARK: - Временные разрешения

/// Тот же `TempAllowListCard`, что стоял в «Управлении»: домены, открытые на время.
struct V5TempAllowSheet: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    var body: some View {
        NavigationStack {
            NativeScrollView {
                VStack(spacing: 10) {
                    TempAllowListCard()
                    Text("Разрешение снимается само: домен снова блокируется, когда время выйдет.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(14)
            }
            .auroraNavigationBackground(accent: accent)
            .navigationTitle("Временные разрешения")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

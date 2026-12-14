import SwiftUI
import UIKit

// MARK: - v5.2.1: вкладка «Другое»
//
// Бывшие «Сеть» и «Ещё» — теперь одна четвёртая вкладка. Ничего не потеряно:
// все 43 пункта обеих вкладок на месте и разложены по пяти секциям:
//
//   1. Дом                  — клиенты, устройства, Wi-Fi, порты, полный «Роутер»
//   2. Фильтры и защита     — правила, блоклисты, перезаписи, разрешения, слепки, DNS-кэш
//   3. Снаружи и ПК         — улица, утечки, узлы, Tailscale, Пульт ПК, SSH
//   4. Диагностика и NextDNS — девять инструментов, четыре экрана NextDNS, бэкапы, события
//   5. Приложение           — оформление, уведомления, плитки, сбросы, подключение, о приложении
//
// Каждый пункт открывает тот же экран, что и раньше (`V5Sheet`): ничего не
// переписано и не урезано. Значения в строках те же, что были в «Сети» и «Ещё».

struct MoreV5View: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var nextdns: NextDNSClient
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @EnvironmentObject var route: RouteManager

    @State private var sheet: V5Sheet?
    @AppStorage("ui_v5") private var uiV5 = true
    @AppStorage("agh_faceid_lock") private var faceIDLock = false
    @AppStorage("v424_quick_tiles") private var quickTileIDs = "pcScreen,vless,leak,travel,logs"

    @State private var confirmCacheReset = false
    @State private var confirmStatsReset = false
    @State private var confirmIconCache = false
    @State private var confirmLogout = false
    /// Что только что скопировали: галочка на строке «Быстрого доступа».
    @State private var copiedLink: String?
    /// Экран, который просит открыть ссылка (`aghmanager://events`).
    @AppStorage("v5_pending_sheet") private var pendingSheet = ""

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    /// «включён» / «0 МБ» — состояние службы Appleseum в строке «Дома».
    private var appleseumValue: String {
        guard let s = tools.appleseum else { return "" }
        if s.running == true { return "включён" }
        return "0 МБ"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    HStack(spacing: 8) {
                        Text("Другое")
                            .font(.system(size: 20, weight: .bold))
                        Spacer(minLength: 0)
                        RouteBadge()
                    }

                    Text("Дом, фильтры, доступ снаружи, диагностика и настройки — в одном месте.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    // MARK: 1. Дом
                    homeSection

                    // MARK: 2. Фильтры и защита
                    filtersSection

                    // MARK: 3. Снаружи и ПК
                    outsideSection

                    // MARK: 4. Диагностика и NextDNS
                    diagnosticsSection

                    // MARK: 5. Приложение
                    appSection

                    // MARK: 6. Быстрый доступ
                    quickAccessSection

                    Text("v5.2.2: «Сеть» и «Ещё» объединены в эту вкладку — все 43 пункта обеих на месте, плюс журнал Wi-Fi и журнал NextDNS из шапки «Журнала». Прежний таббар (Обзор, Журнал, Устройства, Управление) включается переключателем «Классический интерфейс».")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                        .padding(.top, 4)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 22)
            }
            .miniPlayerInset()
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Другое")
            .navigationBarTitleDisplayMode(.inline)
            .v5Sheets($sheet)
            // Ссылка `aghmanager://events` кладёт адрес экрана в UserDefaults:
            // здесь он превращается в открытую шторку.
            .onAppear { openPendingSheet() }
            .onChange(of: pendingSheet) { _, _ in openPendingSheet() }
            // Значения в строках — настоящие, без открытия экранов: тот же набор
            // тихих запросов, что был у «Сети», плюс число слепков у «Защиты».
            .task {
                if client.onlineDevices.isEmpty { await client.refreshOnlineDevices() }
                if tools.devices.isEmpty { await tools.loadDevices() }
                if tools.tailscale == nil { await tools.loadTailscale() }
                if tools.pc == nil { await tools.loadPC() }
                if tools.ssd == nil { await tools.loadSSD() }
                if tools.traffic == nil { await tools.sampleTraffic(keepHistory: false) }
                if tools.connections.isEmpty { await tools.loadConnections() }
                if tools.metrics == nil { await tools.loadMetricsHistory() }
                if tools.doctor == nil { await tools.loadDoctor() }
                if tools.safetyList == nil { await tools.loadSafety(silent: true) }
                if tools.appleseum == nil { await tools.loadAppleseum() }
                // Самое долгое — в конце: группы OpenClash читаются до 25 секунд,
                // и остальные цифры не должны ждать их.
                if tools.proxyGroups.isEmpty { await tools.loadProxyGroups() }
            }
            // Пульт ПК живёт отдельным отчётом: 30 секунд — тот же ритм,
            // что у экрана ПК, чтобы «офлайн» не застывало на полчаса.
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 30_000_000_000)
                    if Task.isCancelled { break }
                    await tools.loadPC()
                }
            }
            .alert("Сбросить DNS-кэш?", isPresented: $confirmCacheReset) {
                Button("Сбросить", role: .destructive) {
                    Haptics.success()
                    Task { await client.clearCache() }
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("AdGuard Home забудет закэшированные ответы и спросит их заново.")
            }
            .alert("Сбросить статистику?", isPresented: $confirmStatsReset) {
                Button("Сбросить", role: .destructive) {
                    Haptics.warning()
                    Task { await client.resetStatistics() }
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("AdGuard Home начнёт считать запросы и блокировки заново. Журнал запросов не удаляется.")
            }
            .alert("Сбросить кэш иконок?", isPresented: $confirmIconCache) {
                Button("Сбросить", role: .destructive) {
                    DomainIconStore.shared.clear()
                    Haptics.success()
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Иконки сайтов будут загружены заново при следующем показе журнала.")
            }
            .alert("Выйти и сбросить Keychain?", isPresented: $confirmLogout) {
                Button("Выйти", role: .destructive) {
                    Haptics.warning()
                    client.logout()
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Логин, пароль и адреса будут удалены с iPhone. Данные роутера и AdGuard Home останутся как есть.")
            }
        }
    }

    // MARK: - 1. Дом

    /// Бывшая секция «Дом» вкладки «Сеть»: всё про домашнюю сеть и роутер.
    private var homeSection: some View {
        group("Дом") {
            V5HubRow(icon: "desktopcomputer", title: "Клиенты AdGuard Home",
                     subtitle: "Кто спрашивает DNS: имена, пауза, журнал",
                     value: aghOnlineCount, valueTint: .green, tint: .blue) {
                sheet = .clients
            }
            divider
            V5HubRow(icon: "wifi.router", title: "Устройства роутера",
                     subtitle: "Кто в сети, скорость, QoS, пауза",
                     value: tools.devices.isEmpty ? nil : "\(tools.devices.count)",
                     tint: .blue) {
                sheet = .routerDevices
            }
            divider
            V5HubRow(icon: "wifi", title: "Wi-Fi и гость",
                     subtitle: "SSID, пароль, QR, таймер",
                     value: tools.guest?.enabled == true ? "включена" : nil,
                     valueTint: .teal, tint: .teal) {
                sheet = .guestWiFi
            }
            divider
            // v5.2.2: журнал Wi-Fi раньше открывался чипом в шапке «Журнала».
            // Чипы убраны — экран остался и живёт здесь.
            V5HubRow(icon: "wifi.exclamationmark", title: "Журнал Wi-Fi",
                     subtitle: "Подключения, отключения и выбросы роутером",
                     value: wifiEventsValue, tint: .teal) {
                sheet = .wifiJournal
            }
            divider
            V5HubRow(icon: "cable.connector", title: "Порты и кабель",
                     subtitle: "Внешний IP, пинг, MAC, диск SSD",
                     value: pingStatus, valueTint: .green, tint: .orange) {
                sheet = .networkExtras
            }
            divider
            // v5.3.3: служба установки .ipa с iPhone. Пока выключена — 0 МБ RAM,
            // поэтому в строке честно видно, сколько она занимает сейчас.
            V5HubRow(icon: "shippingbox", title: "Appleseum",
                     subtitle: "Установка приложений с iPhone без App Store",
                     value: appleseumValue,
                     valueTint: tools.appleseum?.running == true ? .green : .secondary,
                     tint: .indigo) {
                sheet = .appleseum
            }
            divider
            V5HubRow(icon: "wifi.router.fill", title: "Полный экран «Роутер»",
                     subtitle: "Статус, OpenClash, Xray и торренты как раньше",
                     tint: accent) {
                sheet = .routerClassic
            }
        }
    }

    // MARK: - 2. Фильтры и защита

    /// Бывшая «Защита» вкладки «Ещё» плюс «Сброс DNS-кэша»: всё, что меняет
    /// правила, списки и сохранения дома.
    private var filtersSection: some View {
        group("Фильтры и защита") {
            V5HubRow(icon: "slider.horizontal.3", title: "Фильтры и правила",
                     subtitle: "Списки, свои правила, корзина, DNS и кэш",
                     value: "\(client.enabledListRules)", tint: .green) {
                sheet = .filtersAndRules
            }
            divider
            V5HubRow(icon: "list.bullet.rectangle", title: "Каталог блоклистов",
                     subtitle: "Готовые списки в один тап",
                     tint: .green) {
                sheet = .blocklists
            }
            divider
            V5HubRow(icon: "link", title: "DNS-перезаписи",
                     subtitle: "Свои адреса для принтера, NAS и умного дома",
                     tint: .indigo) {
                sheet = .rewrites
            }
            // v5.1: пункт больше не исчезает при пустом списке —
            // «пропало» было главной жалобой на этот экран в v5.0.
            divider
            V5HubRow(icon: "clock.badge.checkmark", title: "Временные разрешения",
                     subtitle: client.tempRules.isEmpty
                         ? "Сейчас нет активных разрешений"
                         : "Домены, открытые на время",
                     value: "\(client.tempRules.count)",
                     valueTint: client.tempRules.isEmpty ? .secondary : .green,
                     tint: .green) {
                sheet = .tempAllow
            }
            divider
            V5HubRow(icon: "clock.arrow.circlepath", title: "Слепки и восстановление",
                     subtitle: "Точки сохранения конфигов и откат в пару тов",
                     value: safetyValue,
                     valueTint: .green, tint: .teal) {
                sheet = .safety
            }
            divider
            V5HubRow(icon: "arrow.triangle.2.circlepath", title: "Сброс DNS-кэша",
                     subtitle: "AdGuard Home спросит ответы заново",
                     tint: .blue) {
                confirmCacheReset = true
            }
        }
    }

    // MARK: - 3. Снаружи и ПК

    /// Бывшая секция «Снаружи» вкладки «Сеть»: туннель, узлы, Tailscale и ПК.
    private var outsideSection: some View {
        group("Снаружи и ПК") {
            V5HubRow(icon: "globe", title: "Доступ с улицы",
                     subtitle: "Три входа, Cloudflare IP, ссылки VLESS",
                     value: streetValue,
                     valueTint: streetTint,
                     tint: .green) {
                sheet = .cloudflare
            }
            divider
            V5HubRow(icon: "checkmark.shield", title: "Тест утечек",
                     subtitle: "DNS, WebRTC и адрес выхода прямо с iPhone",
                     tint: .orange) {
                sheet = .leakTest
            }
            divider
            V5HubRow(icon: "square.stack.3d.up", title: "Узлы и маршруты",
                     subtitle: "OpenClash, Xray, правила, «почему так»",
                     value: tools.proxyGroups.isEmpty ? nil : "\(tools.proxyGroups.count) групп",
                     tint: .purple) {
                sheet = .services
            }
            divider
            V5HubRow(icon: "network", title: "Tailscale",
                     subtitle: "Узлы сети и одобрение устройств",
                     value: tailscaleValue, tint: .blue) {
                sheet = .tailscale
            }
            divider
            V5HubRow(icon: "desktopcomputer", title: "Пульт ПК",
                     subtitle: "Питание, процессы, экран, буфер, агенты",
                     value: pcValue, valueTint: pcTint,
                     tint: .cyan) {
                sheet = .pc
            }
            divider
            V5HubRow(icon: "terminal", title: "SSH-терминал",
                     subtitle: "Прямой shell на роутере",
                     tint: .green) {
                sheet = .ssh
            }
        }
    }

    // MARK: - 4. Диагностика и NextDNS

    /// Бывшая секция «Диагностика» вкладки «Сеть» (девять инструментов),
    /// «Обслуживание» вкладки «Ещё» (бэкапы и события) и все четыре экрана NextDNS.
    private var diagnosticsSection: some View {
        group("Диагностика и NextDNS") {
            V5HubRow(icon: "stethoscope", title: "Диагностика",
                     subtitle: "Обновления, ошибки, события",
                     tint: .gray) {
                sheet = .diagnostics
            }
            divider
            V5HubRow(icon: "text.alignleft", title: "Живые логи",
                     subtitle: "OpenClash, Xray, торренты и система",
                     tint: .purple) {
                sheet = .logs
            }
            divider
            V5HubRow(icon: "antenna.radiowaves.left.and.right", title: "Радар соединений",
                     subtitle: "Кто куда ходит прямо сейчас",
                     value: tools.connections.isEmpty ? nil : "\(tools.connections.count)",
                     tint: .purple) {
                sheet = .radar
            }
            divider
            V5HubRow(icon: "speedometer", title: "Скорость сети",
                     subtitle: "График и замер Wi-Fi",
                     tint: .mint) {
                sheet = .speed
            }
            divider
            V5HubRow(icon: "shield.lefthalf.filled", title: "Проверка сети",
                     subtitle: "Сервисы и утечки",
                     tint: .orange) {
                sheet = .netcheck
            }
            divider
            V5HubRow(icon: "lock.open", title: "Открытые порты",
                     subtitle: "Аудит устройств в LAN",
                     tint: .red) {
                sheet = .ports
            }
            divider
            V5HubRow(icon: "chart.xyaxis.line", title: "Метрики 24 ч",
                     subtitle: "RAM, SSD, температура и CPU: мин/сред/макс",
                     value: metricsValue, tint: .pink) {
                sheet = .metrics24
            }
            divider
            V5HubRow(icon: "thermometer.medium", title: "Температура 24 ч",
                     subtitle: "Роутер и ПК по датчикам, график",
                     tint: .pink) {
                sheet = .temp
            }
            divider
            V5HubRow(icon: "wrench.and.screwdriver", title: "Починить сайт",
                     subtitle: "Проверка домена: AGH, NextDNS, маршрут",
                     tint: .indigo) {
                sheet = .siteFix
            }

            divider
            V5HubRow(icon: "globe", title: "NextDNS",
                     subtitle: "Профили, журнал, списки и импорт",
                     value: nextdns.profiles.isEmpty ? nil : "\(nextdns.profiles.count) профиля",
                     tint: .blue) {
                sheet = .nextdnsOverview
            }
            divider
            // v5.2.2: журнал NextDNS раньше открывался чипом в «Журнале».
            V5HubRow(icon: "list.bullet.rectangle", title: "NextDNS · журнал",
                     subtitle: "Запросы профиля NextDNS, фильтры и Live",
                     value: nextdns.logs.isEmpty ? nil : "\(nextdns.logs.count)",
                     tint: .blue) {
                sheet = .nextdnsLog
            }
            divider
            V5HubRow(icon: "list.bullet.rectangle", title: "NextDNS · списки",
                     subtitle: "Свои и встроенные списки профиля",
                     tint: .blue) {
                sheet = .nextdnsLists
            }
            divider
            V5HubRow(icon: "gearshape", title: "NextDNS · настройки",
                     subtitle: "Профиль, журнал, приватность",
                     tint: .blue) {
                sheet = .nextdnsSettings
            }
            divider
            V5HubRow(icon: "square.and.arrow.down", title: "NextDNS · импорт из GitHub",
                     subtitle: "Список правил одной ссылкой",
                     tint: .indigo) {
                sheet = .nextdnsImport
            }

            divider
            V5HubRow(icon: "archivebox", title: "Бэкапы конфигов",
                     subtitle: "Один тап на архив роутера",
                     tint: .brown) {
                sheet = .backups
            }
            divider
            V5HubRow(icon: "clock.arrow.circlepath", title: "События дома",
                     subtitle: "Что происходило с роутером и сетью",
                     tint: .orange) {
                sheet = .events
            }
        }
    }

    // MARK: - 5. Приложение

    /// «Приложение», «Источники» и «О приложении» вкладки «Ещё»: настройки
    /// самого приложения, подключение, сбросы и карта переноса.
    private var appSection: some View {
        group("Приложение") {
            V5HubRow(icon: "paintbrush.fill", title: "Оформление",
                     subtitle: "Тема, акцент и свои цвета",
                     tint: .purple) {
                sheet = .theme
            }
            divider
            V5HubRow(icon: "bell", title: "Уведомления",
                     subtitle: "События дома, лимиты и температура",
                     tint: .orange) {
                sheet = .notifications
            }
            divider
            faceIDRow
            divider
            V5HubRow(icon: "bolt.fill", title: "Быстрые плитки",
                     subtitle: "До шести действий на «Доме»",
                     value: quickTilesValue, tint: .green) {
                sheet = .quickTiles
            }
            divider
            // v5.1: показываем текущее подключение (режим, адреса,
            // маршрут), а не пустую форму логина с 192.168.8.1.
            // Сама форма открывается кнопкой «Сменить подключение».
            V5HubRow(icon: "checkmark.shield.fill", title: "Flint 4 · AdGuard Home",
                     subtitle: client.config?.baseURL ?? "не подключён",
                     value: client.config == nil ? "войти" : "активен",
                     valueTint: client.config == nil ? .orange : .green,
                     tint: .green) {
                if client.config == nil {
                    sheet = .connection
                } else {
                    sheet = .connectionHub
                }
            }
            if client.config != nil {
                divider
                V5HubRow(icon: "rectangle.portrait.and.arrow.right", title: "Выйти и сбросить Keychain",
                         subtitle: "Удалить сохранённые логин и адреса",
                         valueTint: .red, tint: .red) {
                    confirmLogout = true
                }
            }
            divider
            V5HubRow(icon: "chart.bar.xaxis", title: "Сбросить статистику AGH",
                     subtitle: "Счётчики запросов и блокировок с нуля",
                     tint: .orange) {
                confirmStatsReset = true
            }
            divider
            V5HubRow(icon: "photo.on.rectangle.angled", title: "Сбросить кэш иконок",
                     subtitle: "Иконки сайтов загрузятся заново",
                     tint: .purple) {
                confirmIconCache = true
            }
            divider
            classicRow

            divider
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.secondary.opacity(0.14))
                    Image(systemName: "info.circle")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .frame(width: 29, height: 29)
                VStack(alignment: .leading, spacing: 1) {
                    Text("AdGuard Home Manager")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("v\(appVersion)")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)

            divider
            V5HubRow(icon: "list.bullet.rectangle.portrait", title: "Карта переноса",
                     subtitle: "Все функции v4.2.4 и их новый адрес",
                     value: "\(ParityMapV5View.itemCount)", tint: accent) {
                sheet = .parityMap
            }
        }
    }

    // MARK: - Строки с переключателями

    private var faceIDRow: some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.blue.opacity(0.14))
                Image(systemName: "faceid")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.blue)
            }
            .frame(width: 29, height: 29)

            VStack(alignment: .leading, spacing: 1) {
                Text("Вход по Face ID")
                    .font(.system(size: 13.5, weight: .semibold))
                Text("Спрашивать лицо при запуске")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Toggle("", isOn: $faceIDLock)
                .labelsHidden()
                .tint(accent)
                .controlSize(.mini)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
    }

    private var classicRow: some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.secondary.opacity(0.14))
                Image(systemName: "rectangle.on.rectangle")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .frame(width: 29, height: 29)

            VStack(alignment: .leading, spacing: 1) {
                Text("Классический интерфейс")
                    .font(.system(size: 13.5, weight: .semibold))
                Text("Прежние вкладки: Обзор, Журнал, Устройства, Управление")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            Toggle("", isOn: Binding(
                get: { !uiV5 },
                set: { classic in
                    Haptics.tap()
                    uiV5 = !classic
                }
            ))
            .labelsHidden()
            .tint(accent)
            .controlSize(.mini)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
    }

    // MARK: - 6. Быстрый доступ

    /// Готовые ссылки для «Команд» и LiveContainer: одно нажатие копирует
    /// ссылку, которую остаётся вставить в действие «Открыть URL».
    private var quickAccessSection: some View {
        group("Быстрый доступ (Команды / LiveContainer)") {
            quickLinkRow(icon: "list.bullet.rectangle",
                         title: "Журнал",
                         subtitle: "aghmanager://log",
                         link: AGHDeepLink.liveContainerLink(to: "log"))
            divider
            quickLinkRow(icon: "play.circle",
                         title: "Медиа",
                         subtitle: "aghmanager://media",
                         link: AGHDeepLink.liveContainerLink(to: "media"))
            divider
            quickLinkRow(icon: "clock.arrow.circlepath",
                         title: "События дома",
                         subtitle: "aghmanager://events · «Другое» и события",
                         link: AGHDeepLink.liveContainerLink(to: "events"))
            divider
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "info.circle")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("В «Командах»: действие «Открыть URL» и вставь скопированную ссылку. LiveContainer запустит приложение сразу на нужной вкладке. Папка приложения и контейнер подставляются в ссылку сами — копируй её из той копии, которую ставишь через LiveContainer.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
        }
    }

    private func quickLinkRow(icon: String, title: String, subtitle: String, link: String) -> some View {
        Button {
            UIPasteboard.general.string = link
            Haptics.success()
            copiedLink = title
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
                if copiedLink == title { copiedLink = nil }
            }
        } label: {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(accent.opacity(0.14))
                    Image(systemName: icon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(accent)
                }
                .frame(width: 29, height: 29)

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: copiedLink == title ? "checkmark.circle.fill" : "doc.on.doc")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(copiedLink == title ? Color.green : Color.secondary.opacity(0.8))
                    .frame(width: 24)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Открывает экран, которого ждёт ссылка: после перехода на «Другое»
    /// даём вкладке встать и только потом показываем шторку.
    private func openPendingSheet() {
        let raw = pendingSheet
        guard !raw.isEmpty else { return }
        pendingSheet = ""
        guard let target = V5Sheet(rawValue: raw) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            sheet = target
        }
    }

    // MARK: - Мелочи

    private var divider: some View {
        Divider().opacity(0.28).padding(.leading, 40)
    }

    private func group<Content: View>(_ title: String,
                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            V5GroupHeader(title: title, tint: accent)
            VStack(spacing: 0) { content() }
                .glassCard(corner: 18, padding: 4)
        }
    }

    /// Клиенты AdGuard Home, а не устройства роутера: раньше счётчик
    /// показывал `tools.devices`, то есть чужие числа под чужой подписью.
    private var aghOnlineCount: String? {
        let online = client.onlineDevices.count
        return online > 0 ? "\(online) онлайн" : nil
    }

    /// Сколько слепков знает роутер — видно прямо в строке, без открытия экрана.
    /// Ставится после первого открытия «Слепков»; nil — ещё не спрашивали.
    private var safetyValue: String? {
        guard let count = tools.safetyList?.count else { return nil }
        return count == 0 ? "нет" : "\(count)"
    }

    /// Сколько плиток выбрано — видно прямо в строке настройки.
    private var quickTilesValue: String? {
        let count = quickTileIDs
            .split(separator: ",")
            .map(String.init)
            .compactMap { QuickTileKind(rawValue: $0) }
            .count
        return "\(count) из 6"
    }

    private var pcValue: String? {
        guard let pc = tools.pc else { return nil }
        return pc.online == true ? "онлайн" : "офлайн"
    }

    private var pcTint: Color {
        guard let pc = tools.pc else { return .secondary }
        return pc.online == true ? .green : .secondary
    }

    /// Жив ли туннель снаружи — по `proxy_doctor.cf`, а не по связи с роутером.
    private var streetValue: String? {
        if let cf = tools.doctor?.cf { return cf.ok == true ? "работает" : "не отвечает" }
        if tools.isLoadingDoctor { return "проверяю…" }
        return nil
    }

    private var streetTint: Color {
        guard let cf = tools.doctor?.cf else { return .secondary }
        return cf.ok == true ? .green : .orange
    }

    private var metricsValue: String? {
        guard let point = tools.metrics?.points?.last else { return nil }
        var parts: [String] = []
        if let ram = point.ramPct { parts.append(String(format: "RAM %.0f%%", ram)) }
        if let ssd = point.ssdFreeGb { parts.append(String(format: "%.0f ГБ", ssd)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var tailscaleValue: String? {
        guard let info = tools.tailscale else { return nil }
        return "\(info.online ?? 0)/\(info.total ?? 0)"
    }

    /// Сколько событий в журнале Wi-Fi знает роутер — до открытия экрана.
    private var wifiEventsValue: String? {
        guard let events = tools.wifiJournal?.events else { return nil }
        return events.isEmpty ? nil : "\(events.count)"
    }

    private var pingStatus: String? {
        guard !tools.pingItems.isEmpty else { return nil }
        let alive = tools.pingItems.filter { $0.alive == true }.count
        return "\(alive)/\(tools.pingItems.count)"
    }

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return "\(version) (\(build))"
    }
}

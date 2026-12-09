import SwiftUI

// MARK: - v5.0: вкладка «Ещё»
//
// Только настройки и обслуживание. Рабочие инструменты живут в своих вкладках,
// а здесь — то, что раньше лежало в «Управлении» одним списком из 18 пунктов:
// теперь по группам, без потерь.

struct MoreV5View: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var nextdns: NextDNSClient
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings

    @State private var sheet: V5Sheet?
    @AppStorage("ui_v5") private var uiV5 = true
    @AppStorage("agh_faceid_lock") private var faceIDLock = false
    @AppStorage("v424_quick_tiles") private var quickTileIDs = "pcScreen,vless,leak,travel,logs"

    @State private var confirmCacheReset = false
    @State private var confirmStatsReset = false
    @State private var confirmIconCache = false
    @State private var confirmLogout = false

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    HStack {
                        Text("Ещё")
                            .font(.system(size: 20, weight: .bold))
                        Spacer(minLength: 0)
                    }

                    Text("Настройки приложения, защита, источники и обслуживание.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    // MARK: Защита
                    group("Защита") {
                        V5HubRow(icon: "clock.arrow.circlepath", title: "Слепки и восстановление",
                                 subtitle: "Точки сохранения конфигов и откат в пару тов",
                                 value: safetyValue,
                                 valueTint: .green, tint: .teal) {
                            sheet = .safety
                        }
                        divider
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
                        V5HubRow(icon: "arrow.triangle.2.circlepath", title: "Сброс DNS-кэша",
                                 subtitle: "AdGuard Home спросит ответы заново",
                                 tint: .blue) {
                            confirmCacheReset = true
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
                    }

                    // MARK: Приложение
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
                        classicRow
                    }

                    // MARK: Источники
                    group("Источники") {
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
                        divider
                        V5HubRow(icon: "globe", title: "NextDNS",
                                 subtitle: "Профили, журнал, списки и импорт",
                                 value: nextdns.profiles.isEmpty ? nil : "\(nextdns.profiles.count) профиля",
                                 tint: .blue) {
                            sheet = .nextdnsOverview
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
                        V5HubRow(icon: "wifi.router.fill", title: "Роутер",
                                 subtitle: "Статус, OpenClash, Xray, торренты",
                                 tint: .purple) {
                            sheet = .routerClassic
                        }
                        if client.config != nil {
                            divider
                            V5HubRow(icon: "rectangle.portrait.and.arrow.right", title: "Выйти и сбросить Keychain",
                                     subtitle: "Удалить сохранённые логин и адреса",
                                     valueTint: .red, tint: .red) {
                                confirmLogout = true
                            }
                        }
                    }

                    // MARK: Обслуживание
                    group("Обслуживание") {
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
                        divider
                        V5HubRow(icon: "stethoscope", title: "Диагностика",
                                 subtitle: "Обновления, ошибки, логи",
                                 tint: .gray) {
                            sheet = .diagnostics
                        }
                    }

                    // MARK: О приложении и проверка
                    group("О приложении") {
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

                    Text("v5.0 beta: новый каркас включается флагом «Классический интерфейс» — вернуться к прежним вкладкам можно одним переключателем.")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                        .padding(.top, 4)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 22)
            }
            .miniPlayerInset()
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Ещё")
            .navigationBarTitleDisplayMode(.inline)
            .v5Sheets($sheet)
            .task {
                // Один тихий запрос, чтобы в строке «Слепки» было число.
                if tools.safetyList == nil { await tools.loadSafety(silent: true) }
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

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return "\(version) (\(build))"
    }
}

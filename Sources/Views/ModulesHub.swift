import SwiftUI

// MARK: - Какие экраны открываются из модулей

enum ToolSheet: String, Identifiable {
    case devices
    case guest
    case files
    case pc
    case radar
    case speed
    case netcheck
    case ports
    case temp
    case backups
    case blocklists
    case ssh
    case diagnostics

    var id: String { rawValue }
}

// MARK: - Пресеты «1 тап»

struct PresetsRow: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @State private var confirm: PresetInfo?

    private var accent: Color { theme.accent ?? Color(red: 0.62, green: 0.44, blue: 0.98) }

    private let fallback: [PresetInfo] = [
        .init(id: "normal", title: "🏠 Обычный",
              subtitle: "Auto-Fallback, торренты качаются, паузы сняты"),
        .init(id: "cinema", title: "🎬 Кино",
              subtitle: "торренты на паузе, самый быстрый узел"),
        .init(id: "guard", title: "🛡️ Максимум защиты",
              subtitle: "SE1-Main, торренты на паузе, гостевая сеть off")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ToolSectionHeader(title: "Сценарии одного касания", icon: "bolt.fill", tint: .orange)
            HStack(spacing: 7) {
                ForEach(tools.presetState?.presets ?? fallback) { preset in
                    Button {
                        Haptics.tap()
                        confirm = preset
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(preset.title)
                                .font(.system(size: 12.5, weight: .semibold))
                                .lineLimit(1)
                            Text(preset.subtitle)
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)
                            if tools.presetRunning == preset.id {
                                ProgressView().scaleEffect(0.6)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading)
                        .padding(9)
                        .glassCard(corner: 14, tint: .orange, padding: 0)
                    }
                    .buttonStyle(.plain)
                }
            }
            if !tools.presetSteps.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(tools.presetSteps) { step in
                        HStack(spacing: 5) {
                            Image(systemName: step.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(step.ok ? Color.green : Color.red)
                            Text(step.title)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            if !step.detail.isEmpty {
                                Text(step.detail)
                                    .font(.system(size: 9))
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            }
        }
        .padding(11)
        .glassCard(corner: 18, tint: .orange, padding: 0)
        .alert(item: $confirm) { preset in
            Alert(title: Text(preset.title),
                  message: Text(preset.subtitle + "\n\nДействие выполнится на роутере сразу."),
                  primaryButton: .default(Text("Выполнить")) {
                      Task { _ = await tools.applyPreset(preset.id) }
                  },
                  secondaryButton: .cancel(Text("Отмена")))
        }
    }
}

// MARK: - Сетка модулей

struct ModuleEntry: Identifiable {
    let id: ToolSheet
    let title: String
    let subtitle: String
    let icon: String
    let tint: Color
    let badge: String?
}

struct ModulesHubCard: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Binding var sheet: ToolSheet?

    private var accent: Color { theme.accent ?? Color(red: 0.62, green: 0.44, blue: 0.98) }

    private var modules: [ModuleEntry] {
        [
            ModuleEntry(id: .devices, title: "Устройства",
                        subtitle: "Имена, иконки, пауза, QoS", icon: "wifi.router",
                        tint: .blue, badge: "\(tools.devices.filter { $0.online }.count)"),
            ModuleEntry(id: .guest, title: "Гостевая сеть",
                        subtitle: "SSID, пароль, QR, таймер", icon: "person.2.badge.plus",
                        tint: .teal, badge: tools.guest?.enabled == true ? "вкл" : nil),
            ModuleEntry(id: .ssh, title: "SSH-терминал",
                        subtitle: "Прямой shell на роутере", icon: "terminal",
                        tint: .green, badge: nil),
            ModuleEntry(id: .radar, title: "Радар соединений",
                        subtitle: "Кто куда ходит прямо сейчас",
                        icon: "antenna.radiowaves.left.and.right", tint: .purple,
                        badge: tools.connections.isEmpty ? nil : "\(tools.connections.count)"),
            ModuleEntry(id: .files, title: "Файлы SSD",
                        subtitle: "Музыка, фильмы, бэкапы, загрузка", icon: "externaldrive",
                        tint: .indigo, badge: nil),
            ModuleEntry(id: .pc, title: "Пульт ПК",
                        subtitle: "CPU, RAM, процессы, команды", icon: "desktopcomputer",
                        tint: .cyan, badge: tools.pc?.online == true ? "онлайн" : "офлайн"),
            ModuleEntry(id: .speed, title: "Скорость сети",
                        subtitle: "График и замер Wi-Fi", icon: "speedometer",
                        tint: .mint, badge: nil),
            ModuleEntry(id: .netcheck, title: "Проверка сети",
                        subtitle: "Сервисы и утечки", icon: "shield.lefthalf.filled",
                        tint: .orange, badge: nil),
            ModuleEntry(id: .ports, title: "Открытые порты",
                        subtitle: "Аудит устройств в LAN", icon: "lock.open",
                        tint: .red, badge: nil),
            ModuleEntry(id: .temp, title: "Температура 24 ч",
                        subtitle: "Роутер и ПК, график", icon: "thermometer.medium",
                        tint: .pink, badge: nil),
            ModuleEntry(id: .backups, title: "Бэкапы конфигов",
                        subtitle: "Один тап на архив", icon: "archivebox",
                        tint: .brown, badge: nil),
            ModuleEntry(id: .blocklists, title: "Блоклисты",
                        subtitle: "Каталог готовых списков", icon: "list.bullet.rectangle",
                        tint: .green, badge: nil),
            ModuleEntry(id: .diagnostics, title: "Диагностика",
                        subtitle: "Обновления, ошибки, события", icon: "stethoscope",
                        tint: .gray, badge: nil)
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "Модули", icon: "square.grid.2x2", tint: accent)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                      spacing: 8) {
                ForEach(modules) { item in
                    Button {
                        Haptics.tap()
                        sheet = item.id
                    } label: {
                        ModuleCard(title: item.title, subtitle: item.subtitle, icon: item.icon,
                                   tint: item.tint, badge: item.badge)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(11)
        .glassCard(corner: 20, padding: 0)
    }
}

// MARK: - Обёртка, которая держит все листы

struct ToolSheetsHost: ViewModifier {
    @Binding var sheet: ToolSheet?
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @EnvironmentObject var client: AGHClient

    func body(content: Content) -> some View {
        content
            .sheet(item: $sheet) { item in
                Group {
                    switch item {
                    case .devices: DeviceManagerView()
                    case .guest: GuestWiFiView()
                    case .files: FileManagerView()
                    case .pc: PCControlView()
                    case .radar: ConnectionsRadarView()
                    case .speed: NetworkSpeedView()
                    case .netcheck: NetCheckView()
                    case .ports: PortsAuditView()
                    case .temp: TempHistoryView()
                    case .backups: BackupsView()
                    case .blocklists: BlocklistsView()
                    case .ssh: SSHTerminalView()
                    case .diagnostics: DiagnosticsView()
                    }
                }
                .environmentObject(tools)
                .environmentObject(theme)
                .environmentObject(client)
            }
    }
}

extension View {
    func toolSheets(_ sheet: Binding<ToolSheet?>) -> some View {
        modifier(ToolSheetsHost(sheet: sheet))
    }
}

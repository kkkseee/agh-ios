import SwiftUI

// MARK: - Какие экраны открываются из модулей

enum ToolSheet: String, Identifiable {
    case devices
    case music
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
    case services
    case tailscale
    case extras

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
    /// Свёрнутая сетка модулей: состояние помнится между запусками.
    @AppStorage("router.modules.collapsed") private var collapsed = false

    private var accent: Color { theme.accent ?? Color(red: 0.62, green: 0.44, blue: 0.98) }

    private var modules: [ModuleEntry] {
        [
            ModuleEntry(id: .devices, title: "Устройства",
                        subtitle: "Имена, иконки, пауза, QoS", icon: "wifi.router",
                        tint: .blue, badge: "\(tools.devices.filter { $0.online }.count)"),
            ModuleEntry(id: .guest, title: "Гостевая сеть",
                        subtitle: "SSID, пароль, QR, таймер", icon: "person.2.badge.plus",
                        tint: .teal, badge: tools.guest?.enabled == true ? "вкл" : nil),
            ModuleEntry(id: .services, title: "Сервисы и узлы",
                        subtitle: "Группы OpenClash, правила, «почему так»",
                        icon: "square.stack.3d.up", tint: .purple,
                        badge: tools.proxyGroups.isEmpty ? nil : "\(tools.proxyGroups.count)"),
            ModuleEntry(id: .tailscale, title: "Tailscale",
                        subtitle: "Узлы сети и одобрение устройств", icon: "network",
                        tint: .blue,
                        badge: tools.tailscale.map { "\($0.online ?? 0)/\($0.total ?? 0)" }),
            ModuleEntry(id: .extras, title: "Порты и MAC",
                        subtitle: "Кабели, пинг, MAC WAN, диск SSD", icon: "cable.connector",
                        tint: .orange,
                        badge: tools.pingItems.isEmpty ? nil : "\(tools.pingItems.filter { $0.alive == true }.count)/\(tools.pingItems.count)"),
            ModuleEntry(id: .ssh, title: "SSH-терминал",
                        subtitle: "Прямой shell на роутере", icon: "terminal",
                        tint: .green, badge: nil),
            ModuleEntry(id: .radar, title: "Радар соединений",
                        subtitle: "Кто куда ходит прямо сейчас",
                        icon: "antenna.radiowaves.left.and.right", tint: .purple,
                        badge: tools.connections.isEmpty ? nil : "\(tools.connections.count)"),
            ModuleEntry(id: .music, title: "Музыка",
                        subtitle: "Navidrome: новинки, альбомы, избранное", icon: "music.note.house.fill",
                        tint: .pink, badge: NavidromeClient.shared.isConfigured ? "\(NavidromeClient.shared.newest.count)" : nil),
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
            HStack(spacing: 6) {
                ToolSectionHeader(title: "Модули", icon: "square.grid.2x2", tint: accent)
                CollapseChevron(collapsed: $collapsed)
            }
            if collapsed {
                CollapsedHint(text: "Всего модулей — \(modules.count)", tint: accent)
            } else {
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
                    case .music: MusicLibraryView()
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
                    case .services: ServiceRoutingView()
                    case .tailscale: TailscaleView()
                    case .extras: NetworkExtrasView()
                    }
                }
                .environmentObject(tools)
                .environmentObject(theme)
                .environmentObject(client)
                // v4.1.3: у всех модульных шторок явный непрозрачный фон — после
                // закрытия вложенных листов iOS 27 не делает родителя прозрачным.
                .presentationBackground(Color(.systemGroupedBackground))
            }
    }
}

extension View {
    func toolSheets(_ sheet: Binding<ToolSheet?>) -> some View {
        modifier(ToolSheetsHost(sheet: sheet))
    }
}

// MARK: - Приоритет трафика (SQM)

struct SqmCard: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @State private var bandwidth = 200

    private var accent: Color { theme.accent ?? Color(red: 0.62, green: 0.44, blue: 0.98) }
    private let options = [100, 200, 300, 500]

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(accent)
                Text("Приоритет трафика (SQM)")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                if let sqm = tools.sqm {
                    Text(sqm.active == true ? "включён" : (sqm.supported == false ? "нет в ядре" : "выключен"))
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(sqm.active == true ? Color.green : Color.secondary)
                }
            }
            Text(tools.sqm?.active == true
                 ? "cake diffserv4 на br-lan: видео и звонки идут вперёд, буфер не раздувается."
                 : "cake в ядре Flint 4 есть — можно включить честную очередь с приоритетом видео и звонков. Не совмещается с лимитами по устройствам.")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            if tools.sqm?.active == true {
                HintedButton(title: "Выключить SQM",
                             explain: "Очередь cake снимется, вернётся обычный qdisc. Скорость не меняется, приоритет видео пропадёт.",
                             danger: true, confirmTitle: "Выключить") {
                    Task { _ = await tools.setSQM(on: false) }
                } label: {
                    Text("Выключить").font(.system(size: 12, weight: .semibold))
                        .frame(maxWidth: .infinity).padding(.vertical, 7)
                        .foregroundStyle(.red).glassPill(tint: .red)
                }
                .buttonStyle(.plain)
            } else {
                HStack(spacing: 6) {
                    ForEach(options, id: \.self) { value in
                        Button {
                            Haptics.tap()
                            bandwidth = value
                        } label: {
                            Text("\(value)")
                                .font(.system(size: 11.5, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 5)
                                .foregroundStyle(bandwidth == value ? accent : Color.secondary)
                                .glassPill(tint: accent, active: bandwidth == value)
                        }
                        .buttonStyle(.plain)
                    }
                }
                HintedButton(title: "Приоритет трафика (SQM)",
                             explain: "На br-lan включится очередь cake с bandwidth \(bandwidth) Мбит/с и приоритетом видео/звонков (diffserv4). Это сглаживает буфер при загрузке канала. Включение мгновенное, выключение — там же.") {
                    Task { _ = await tools.setSQM(on: true, down: bandwidth) }
                } label: {
                    Text("Включить \(bandwidth) Мбит")
                        .font(.system(size: 12.5, weight: .semibold))
                        .frame(maxWidth: .infinity).padding(.vertical, 8)
                        .foregroundStyle(.white)
                        .background(accent.opacity(0.85), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(tools.sqm?.supported == false || (tools.sqm?.deviceLimits ?? 0) > 0)
            }
            if (tools.sqm?.deviceLimits ?? 0) > 0 {
                Text("Сначала снимите лимиты скорости у устройств — они занимают тот же шейпер.")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
        .task {
            if tools.sqm == nil { await tools.loadSQM() }
        }
    }
}

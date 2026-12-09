import SwiftUI

// MARK: - v5.0: вкладка «Сеть»
//
// Хаб-список: каждый пункт открывает готовый экран из старой версии.
// Один объект — одно место: «Устройства», Tailscale, порты и ПК больше не
// встречаются в двух-трёх вкладках с разными названиями.

struct NetworkV5View: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @EnvironmentObject var route: RouteManager

    @State private var sheet: V5Sheet?

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    HStack(spacing: 8) {
                        Text("Сеть")
                            .font(.system(size: 20, weight: .bold))
                        Spacer(minLength: 0)
                        RouteBadge()
                    }

                    Text("Устройства, Wi-Fi, доступ снаружи и диагностика — в одном месте.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)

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
                        V5HubRow(icon: "cable.connector", title: "Порты и кабель",
                                 subtitle: "Внешний IP, пинг, MAC, диск SSD",
                                 value: pingStatus, valueTint: .green, tint: .orange) {
                            sheet = .networkExtras
                        }
                    }

                    group("Снаружи") {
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

                    group("Диагностика") {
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
                    }

                    group("Роутер") {
                        V5HubRow(icon: "wifi.router.fill", title: "Полный экран «Роутер»",
                                 subtitle: "Статус, OpenClash, Xray и торренты как раньше",
                                 tint: accent) {
                            sheet = .routerClassic
                        }
                    }

                    Text("Всё, что раньше лежало в «Модулях» на вкладке «Роутер», осталось доступно: каждый экран открывается из этой вкладки или из «Ещё».")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                        .padding(.top, 4)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 22)
            }
            .miniPlayerInset()
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Сеть")
            .navigationBarTitleDisplayMode(.inline)
            .v5Sheets($sheet)
            // v5.1: строки-хабы показывают настоящие цифры сразу, а не после
            // открытия экрана. Один тихий запрос на строку, без повторов:
            // `loadPC` — «Пульт ПК», группы — «Узлы», соединения — «Радар»,
            // `smart` — «Порты и кабель» (SSD), `traffic` — «Загрузки» и выше.
            .task {
                if tools.devices.isEmpty { await tools.loadDevices() }
                if tools.tailscale == nil { await tools.loadTailscale() }
                if tools.pc == nil { await tools.loadPC() }
                if tools.ssd == nil { await tools.loadSSD() }
                if tools.traffic == nil { await tools.sampleTraffic(keepHistory: false) }
                if tools.connections.isEmpty { await tools.loadConnections() }
                if tools.metrics == nil { await tools.loadMetricsHistory() }
                if tools.doctor == nil { await tools.loadDoctor() }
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
        }
    }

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

    private var pingStatus: String? {
        guard !tools.pingItems.isEmpty else { return nil }
        let alive = tools.pingItems.filter { $0.alive == true }.count
        return "\(alive)/\(tools.pingItems.count)"
    }
}

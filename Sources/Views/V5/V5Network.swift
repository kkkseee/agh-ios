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
                        V5HubRow(icon: "desktopcomputer", title: "Устройства",
                                 subtitle: "Клиенты AdGuard Home: имена, пауза, журнал",
                                 value: onlineCount, valueTint: .green, tint: .blue) {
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
                                 value: route.reachable == true ? "работает" : "нет связи",
                                 valueTint: route.reachable == true ? .green : .orange,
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
                                 value: tools.pc?.online == true ? "онлайн" : "офлайн",
                                 valueTint: tools.pc?.online == true ? .green : .secondary,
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
                        V5HubRow(icon: "thermometer.medium", title: "Температура 24 ч",
                                 subtitle: "Роутер и ПК, график",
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
            .task {
                if tools.devices.isEmpty { await tools.loadDevices() }
                if tools.tailscale == nil { await tools.loadTailscale() }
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

    private var onlineCount: String? {
        let online = tools.devices.filter { $0.online }.count
        return online > 0 ? "\(online) онлайн" : nil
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

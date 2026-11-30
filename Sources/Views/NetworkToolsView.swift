import Charts
import SwiftUI

// MARK: - Скорость сети в реальном времени

struct NetworkSpeedView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var live = true

    private var accent: Color { theme.accent ?? Color(red: 0.36, green: 0.62, blue: 0.94) }

    private var peak: Double {
        max(1, tools.speedSeries.map { max($0.down, $0.up) }.max() ?? 1)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    tiles
                    chartCard
                    wifiCard
                    noteCard
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 26)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Скорость сети")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Закрыть") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        live.toggle()
                        Haptics.tap()
                    } label: {
                        Image(systemName: live ? "pause.circle" : "play.circle")
                    }
                }
            }
            .task {
                while !Task.isCancelled && live {
                    await tools.sampleTraffic()
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                }
            }
        }
    }

    private var tiles: some View {
        HStack(spacing: 8) {
            StatTile(title: "Скачивание",
                     value: String(format: "%.1f", tools.traffic?.downMbps ?? 0),
                     caption: "Мбит/с сейчас", tint: .green, icon: "arrow.down")
            StatTile(title: "Отдача",
                     value: String(format: "%.1f", tools.traffic?.upMbps ?? 0),
                     caption: "Мбит/с сейчас", tint: .orange, icon: "arrow.up")
            StatTile(title: "Интерфейс", value: tools.traffic?.dev ?? "—",
                     caption: live ? "живой замер" : "пауза", tint: accent, icon: "network")
        }
    }

    private var chartCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "Последние 3 минуты", icon: "chart.xyaxis.line", tint: accent)
            Chart {
                ForEach(tools.speedSeries) { point in
                    LineMark(x: .value("Время", point.date),
                             y: .value("Мбит/с", point.down))
                        .foregroundStyle(by: .value("Направление", "Скачивание"))
                        .interpolationMethod(.catmullRom)
                }
                ForEach(tools.speedSeries) { point in
                    LineMark(x: .value("Время", point.date),
                             y: .value("Мбит/с", point.up))
                        .foregroundStyle(by: .value("Направление", "Отдача"))
                        .interpolationMethod(.catmullRom)
                }
            }
            .chartForegroundStyleScale(["Скачивание": Color.green, "Отдача": Color.orange])
            .chartYScale(domain: 0...(peak * 1.25))
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisValueLabel(format: .dateTime.hour().minute().second())
                        .font(.system(size: 8))
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { _ in
                    AxisValueLabel().font(.system(size: 8))
                    AxisGridLine()
                }
            }
            .frame(height: 170)
            if tools.speedSeries.isEmpty {
                Text("Первые точки появятся через пару секунд.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private var wifiCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            ToolSectionHeader(title: "Чистая скорость Wi-Fi", icon: "wifi", tint: .teal)
            Text("Замер напрямую между iPhone и Flint 4: 24 МБ скачивания и 8 МБ отдачи из памяти роутера. Это реальный потолок вашего Wi-Fi, без влияния VPN и провайдера.")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            if let result = tools.wifiSpeed {
                HStack(spacing: 8) {
                    StatTile(title: "iPhone → роутер", value: String(format: "%.0f", result.downMbps),
                             caption: "Мбит/с", tint: .teal, icon: "arrow.down.circle")
                    StatTile(title: "Роутер → iPhone", value: String(format: "%.0f", result.upMbps ?? 0),
                             caption: "Мбит/с", tint: .indigo, icon: "arrow.up.circle")
                }
            }
            HintedButton(title: "Замер чистой скорости Wi-Fi",
                         explain: "Роутер отдаст в память 24 МБ и примет 8 МБ — это покажет реальную скорость канала между iPhone и роутером. Нагрузка только на время замера, после него ничего не остаётся.") {
                Haptics.select()
                Task { await tools.testWifiSpeed() }
            } label: {
                HStack(spacing: 6) {
                    if tools.isTestingWifi { ProgressView().scaleEffect(0.7) }
                    Text(tools.isTestingWifi ? "Замер…" : "Замерить")
                        .font(.system(size: 13, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .foregroundStyle(.white)
                .background(Color.teal.opacity(0.85), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(tools.isTestingWifi)
        }
        .padding(12)
        .glassCard(corner: 18, tint: .teal, padding: 0)
    }

    private var noteCard: some View {
        VStack(alignment: .leading, spacing: 5) {
            ToolSectionHeader(title: "Откуда цифры", icon: "info.circle", tint: .secondary)
            Text("График читает счётчики WAN-интерфейса на роутере раз в 1,5 секунды — только пока открыт этот экран. Никаких фоновых демонов.")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .glassCard(corner: 18, padding: 0)
    }
}

// MARK: - Тест сервисов и утечек

struct NetCheckView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    private var accent: Color { theme.accent ?? Color(red: 0.36, green: 0.62, blue: 0.94) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    servicesCard
                    leakCard
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 26)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Проверка сети")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Закрыть") { dismiss() } }
            }
            .task {
                if tools.services.isEmpty { await tools.testServices() }
                if tools.leak == nil { await tools.testLeak() }
            }
        }
    }

    private var servicesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "Сервисы с роутера", icon: "antenna.radiowaves.left.and.right", tint: accent)
            if tools.services.isEmpty {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 12)
            } else {
                ForEach(tools.services) { service in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(service.ok ? Color.green : Color.red)
                            .frame(width: 7, height: 7)
                        Text(service.name).font(.system(size: 12.5, weight: .medium))
                        Spacer()
                        Text(service.code)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Text(service.ms.map { "\($0) мс" } ?? "—")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(service.ok ? Color.green : Color.red)
                            .frame(width: 58, alignment: .trailing)
                    }
                }
            }
            HintedButton(title: "Проверить сервисы",
                         explain: "Роутер сам откроет YouTube, ChatGPT, X, Instagram, Spotify и GitHub через текущий узел и покажет код ответа и задержку. Ничего не меняет.") {
                Task { await tools.testServices() }
            } label: {
                HStack(spacing: 6) {
                    if tools.isTestingServices { ProgressView().scaleEffect(0.7) }
                    Text("Проверить снова").font(.system(size: 12.5, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .foregroundStyle(accent)
                .glassPill(tint: accent)
            }
            .buttonStyle(.plain)
            .disabled(tools.isTestingServices)
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private var leakCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "Утечки IP / IPv6 / DNS", icon: "eye.slash", tint: .purple)
            if let leak = tools.leak {
                InfoRow(name: "Через VPN", value: "\(leak.vpn?.ip ?? "—") · \(leak.vpn?.country ?? "")",
                        tint: .purple, mono: true)
                InfoRow(name: "Напрямую (WAN)", value: "\(leak.direct?.ip ?? "—") · \(leak.direct?.country ?? "")",
                        mono: true)
                InfoRow(name: "IPv6", value: (leak.ipv6?.enabled ?? false)
                        ? (leak.ipv6?.external ?? (leak.ipv6?.addresses?.first ?? "есть"))
                        : "выключен", tint: (leak.ipv6?.enabled ?? false) ? .orange : .secondary)
                InfoRow(name: "Резолвер снаружи", value: leak.dnsResolver ?? "—", mono: true)
                if let verdict = leak.verdict {
                    Text(verdict.note ?? "")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(verdict.vpnActive == true ? Color.green : Color.orange)
                }
                if let ups = leak.aghUpstreams, !ups.isEmpty {
                    Text("Апстримы AdGuard: " + ups.prefix(4).joined(separator: ", "))
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
            } else if tools.isTestingLeak {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 12)
            }
            HintedButton(title: "Проверить утечки",
                         explain: "Покажет внешний IP через VPN и напрямую через WAN, состояние IPv6 и какой резолвер видит интернет. Ничего не меняет.") {
                Task { await tools.testLeak() }
            } label: {
                HStack(spacing: 6) {
                    if tools.isTestingLeak { ProgressView().scaleEffect(0.7) }
                    Text("Проверить утечки").font(.system(size: 12.5, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .foregroundStyle(Color.purple)
                .glassPill(tint: .purple)
            }
            .buttonStyle(.plain)
            .disabled(tools.isTestingLeak)
        }
        .padding(12)
        .glassCard(corner: 18, tint: .purple, padding: 0)
    }
}

// MARK: - Аудит открытых портов

struct PortsAuditView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var search = ""

    private var accent: Color { theme.accent ?? Color(red: 0.88, green: 0.40, blue: 0.36) }

    private var hosts: [HostPorts] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return tools.ports }
        return tools.ports.filter { $0.name.lowercased().contains(q) || $0.ip.contains(q) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    summary
                    ForEach(hosts) { host in
                        hostCard(host)
                    }
                    if hosts.isEmpty && !tools.isScanningPorts {
                        Text("Нажмите «Проверить порты» — пройдусь по онлайн-устройствам (TCP, 0,35 с на порт).")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.top, 24)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 24)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Открытые порты")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: "Устройство или IP")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Закрыть") { dismiss() } }
            }
        }
    }

    private var summary: some View {
        HStack(spacing: 8) {
            StatTile(title: "Проверено", value: "\(tools.ports.count)",
                     caption: "устройств", tint: accent, icon: "network")
            StatTile(title: "Найдено", value: "\(tools.ports.reduce(0) { $0 + $1.open.count })",
                     caption: "открытых портов",
                     tint: tools.ports.contains { !$0.open.isEmpty } ? .orange : .green,
                     icon: "lock.open")
        }
        .overlay(alignment: .bottomTrailing) {
            HintedButton(title: "Проверить порты",
                         explain: "С роутера проверятся частые порты (SSH, SMB, RDP, RTSP, qBittorrent и другие) на онлайн-устройствах. Только TCP-подключение с коротким таймаутом — ничего не меняется.") {
                Task { await tools.scanPorts() }
            } label: {
                HStack(spacing: 5) {
                    if tools.isScanningPorts { ProgressView().scaleEffect(0.6) }
                    Text(tools.isScanningPorts ? "Сканирую" : "Проверить порты")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .foregroundStyle(accent)
                .glassPill(tint: accent)
            }
            .buttonStyle(.plain)
            .disabled(tools.isScanningPorts)
            .offset(x: -4, y: 26)
        }
        .padding(.bottom, 14)
    }

    private func hostCard(_ host: HostPorts) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(host.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                Text(host.ip)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(host.open.isEmpty ? "чисто" : "\(host.open.count)")
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(host.open.isEmpty ? Color.green : Color.orange)
            }
            if host.open.isEmpty {
                Text("Открытых портов из списка нет")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(host.open) { port in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(port.port)")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(accent)
                        Text(port.service)
                            .font(.system(size: 11, weight: .medium))
                        Text(port.hint)
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .glassCard(corner: 14, tint: host.open.isEmpty ? nil : .orange, padding: 0)
    }
}

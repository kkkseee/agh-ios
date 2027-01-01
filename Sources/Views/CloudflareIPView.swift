import SwiftUI
import UIKit
import Network

// MARK: - v4.2.3 / v6.22: проверка адресов Cloudflare с iPhone (WS / XHTTP)
//
// Список базовых адресов и готовые `vless://` ссылки приходят с роутера
// (`/cgi-bin/cf_ips`, v6.22: `?transport=ws` — inbound in_ws_sr, без
// параметра — прежний XHTTP). v6.21: полный пул подсетей Cloudflare — 5
// приоритетных с форумов (141.101.183.0/24, 8.6.112.0/24, 8.47.69.0/24,
// 162.159.192.0/24, 162.159.195.0/24) и все 15 официальных IPv4 CIDR,
// случайная выборка в двух режимах (быстрый 50 / глубокий до 250).
// v6.22: переключатель транспорта WS (по умолчанию) / XHTTP и честная
// 4-этапная проверка (TCP :443 → TLS + /cdn-cgi/trace с colo → WS Upgrade 101
// или HTTP-проба xh-… → 256 КБ с того же IP + скорость КБ/с).
// v6.23: WS проверяется по-настоящему сквозным тестом VLESS-внутри-WebSocket
// (TCP → TLS с SNI из cf_ips → WS Upgrade 101 → VLESS v0 + 512 КБ через туннель
// Flint 4; без прямых походов на speed.cloudflare.com) — статус
// «Жив (VLESS + 512 КБ)», пинг = TTFB внутри VLESS и КБ/с. XHTTP — прежний тест.
import SwiftUI
import UIKit
import Network

/// Пара «устройство + адрес» для листа с готовой ссылкой.
struct LinkTarget: Identifiable {
    let device: VLESSDevice
    let ip: String?
    var id: String { device.email + "-" + (ip ?? "") }
}

struct CloudflareIPView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @StateObject private var scan = CloudflareScanModel()
    @State private var mode: CloudflareScanMode = .fast
    @State private var transport: CloudflareTransport = .ws
    @State private var copied = false
    @State private var linkSheet: LinkTarget?
    @State private var onWiFi = false
    @State private var pathMonitor: NWPathMonitor?

    private var accent: Color { theme.accent ?? Color(red: 0.16, green: 0.60, blue: 0.96) }
    /// Профиль выбранного транспорта с роутера (WS по умолчанию).
    private var response: CloudflareIPsResponse? {
        transport == .ws ? tools.cfIPsWS : tools.cfIPs
    }
    private var edges: [CloudflareEdge] { response?.ips ?? [] }
    private var sniHost: String { response?.sni ?? response?.host ?? "" }
    private var sniPhrase: String { sniHost.isEmpty ? "туннеля" : "«\(sniHost)»" }
    private var sniLabel: String { sniHost.isEmpty ? "туннеля" : sniHost }

    /// Ключ синхронизации с роутером: транспорт, адреса базового списка, SNI/путь и UUID.
    private var syncKey: String {
        [transport.rawValue, response?.host ?? "", response?.sni ?? "", response?.path ?? "",
         response?.uuid ?? "", response?.ts ?? "", edges.map(\.ip).joined(separator: ",")].joined(separator: "|")
    }

    var body: some View {
        NavigationStack {
            NativeScrollView {
                VStack(spacing: 12) {
                    headerCard
                    hintCard
                    scanCard
                    if !scan.entries.isEmpty { resultsCard }
                    if scan.entries.isEmpty { emptyCard }
                    actionCard
                    VLESSDevicesCard()
                    noteText
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 28)
            }
            .auroraNavigationBackground(accent: accent)
            .navigationTitle("Проверка Cloudflare IP")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Haptics.tap()
                        Task { await reload() }
                    } label: {
                        if tools.isLoadingCfIPs {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(tools.isLoadingCfIPs || scan.isScanning)
                }
            }
            .task(id: transport) {
                if response == nil { await tools.loadCloudflareIPs(transport: transport.rawValue) }
                if tools.vlessGen == nil { await tools.loadVlessDevices() }
            }
            .onAppear { startPathMonitor() }
            .onDisappear {
                pathMonitor?.cancel()
                pathMonitor = nil
                scan.stop()
            }
            .onChange(of: transport) { _, next in
                scan.setTransport(next)
            }
            .onChange(of: syncKey, initial: true) { _, _ in syncFromRouter() }
            .sheet(item: $linkSheet) { target in
                VLESSLinkSheet(device: target.device, initialIP: target.ip)
                    .environmentObject(tools)
            }
            .refreshable { await reload() }
        }
    }

    // MARK: - шапка

    private var headerCard: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(accent.opacity(0.14)).frame(width: 44, height: 44)
                    Image(systemName: "cloud.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(accent)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(titleText)
                        .font(.system(size: 14, weight: .semibold))
                    HStack(spacing: 5) {
                        PulseDot(color: idle ? Color.secondary : Color.green, size: 6)
                        Text(subtitleText)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if scan.aliveCount > 0 {
                    Text("живых \(scan.aliveCount)")
                        .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .foregroundStyle(.white)
                        .background(Color.green, in: Capsule())
                } else if let count = response?.count, count > 0 {
                    Text("\(count) адр.")
                        .font(.system(size: 10.5, weight: .bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .foregroundStyle(.white)
                        .background(accent, in: Capsule())
                }
            }
            if let err = response?.error, !err.isEmpty {
                Text(err)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private var idle: Bool {
        guard let ok = response?.ok else { return true }
        return !ok
    }

    private var titleText: String {
        if response?.ok == false { return "Роутер не ответил" }
        if response == nil { return "Читаю адреса с роутера…" }
        return "Туннель Flint 4 · \(transport.title)"
    }

    private var subtitleText: String {
        guard let host = response?.host, !host.isEmpty else {
            return "Список адресов приходит с роутера"
        }
        let port = response?.port ?? 443
        if let inboundPort = response?.inboundPort, inboundPort > 0 {
            return "\(host):\(port) → xray \(inboundPort)"
        }
        return "\(host):\(port)"
    }

    // MARK: - подсказка для честного теста LTE

    private var hintCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Image(systemName: onWiFi ? "wifi.exclamationmark" : "antenna.radiowaves.left.and.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(onWiFi ? .orange : accent)
                Text("Для честного теста LTE выключите Wi‑Fi и Shadowrocket")
                    .font(.system(size: 11.5, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(transport == .ws
                 ? "3 этапа на каждый IP, напрямую с этого iPhone: 1) TCP :443 за 2 с + настоящий TLS с SNI \(sniPhrase); 2) WebSocket Upgrade на путь WS — нужен HTTP 101 от xray_sr; 3) прямо в этом же WebSocket — VLESS-запрос (UUID из ответа роутера, только в памяти) к speed.cloudflare.com:80 и ≥ 512 КБ через туннель Flint 4: пинг = TTFB внутри VLESS и реальная скорость КБ/с. Снаружи виден только \(sniLabel)."
                 : "4 этапа на каждый IP, напрямую с этого iPhone: 1) TCP :443 за 2 с; 2) настоящий TLS с SNI \(sniPhrase) + GET /cdn-cgi/trace — нужен HTTP 200 и colo (FRA, ARN, DME…); 3) HTTP-проба на путь xh-… — живой ответ xray без сброса/заморозки; 4) скачивание 256 КБ с того же IP — отсекает заморозку ТСПУ на ~16–100 КБ и даёт реальную скорость КБ/с.")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if onWiFi {
                HStack(spacing: 5) {
                    Image(systemName: "wifi.exclamationmark")
                        .font(.system(size: 10, weight: .bold))
                    Text("Не LTE — активен Wi‑Fi: результат покажет путь через Wi‑Fi, а не через LTE.")
                        .font(.system(size: 9.5, weight: .bold))
                }
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .glassCard(corner: 18, tint: onWiFi ? .orange : accent, padding: 0)
    }

    // MARK: - выбор режима и управление сканом

    private var scanCard: some View {
        VStack(spacing: 10) {
            transportSwitch
            HStack(spacing: 8) {
                ForEach(CloudflareScanMode.allCases) { item in
                    modeButton(item)
                }
            }

            if scan.isScanning || scan.checkedCount > 0 || scan.stopNote != nil {
                progressBlock
            }

            if scan.isScanning {
                stopButton
            } else {
                startButton
            }

            HStack(spacing: 8) {
                secondaryButton(title: "Новая выборка", icon: "shuffle") {
                    Haptics.tap()
                    scan.start(mode: mode)
                }
                secondaryButton(title: "Ещё 50", icon: "plus.circle") {
                    Haptics.tap()
                    scan.addMore(count: 50)
                }
            }

            Text(scanInfoText)
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    /// v6.22: переключатель транспорта вверху сканера — WS (по умолчанию) / XHTTP.
    private var transportSwitch: some View {
        HStack(spacing: 8) {
            ForEach(CloudflareTransport.allCases) { item in
                let active = transport == item
                Button {
                    guard transport != item else { return }
                    Haptics.select()
                    transport = item
                } label: {
                    VStack(spacing: 1) {
                        Text(item.title)
                            .font(.system(size: 13, weight: .semibold))
                        Text(item.subtitle)
                            .font(.system(size: 8.5))
                            .opacity(0.85)
                    }
                    .foregroundStyle(active ? Color.white : Color.primary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(active ? AnyShapeStyle(accent.gradient) : AnyShapeStyle(Color.secondary.opacity(0.10)))
                    )
                }
                .buttonStyle(.plain)
                .disabled(scan.isScanning)
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.primary.opacity(0.06))
                .frame(height: 0.5)
                .offset(y: 5)
        }
    }

    private func modeButton(_ item: CloudflareScanMode) -> some View {
        let active = mode == item
        return Button {
            Haptics.select()
            mode = item
        } label: {
            VStack(spacing: 2) {
                Text(item == .fast ? "Быстрый" : "Глубокий")
                    .font(.system(size: 12.5, weight: .semibold))
                Text(item == .fast ? "50 случайных IP" : "до 250 · автостоп 5 живых")
                    .font(.system(size: 8.5))
                    .opacity(0.85)
            }
            .foregroundStyle(active ? Color.white : Color.primary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(active ? AnyShapeStyle(accent.gradient) : AnyShapeStyle(Color.secondary.opacity(0.10)))
            )
        }
        .buttonStyle(.plain)
        .disabled(scan.isScanning)
    }

    private var progressBlock: some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                if scan.isScanning {
                    ProgressView().controlSize(.mini)
                }
                Text("проверено \(scan.checkedCount)/\(scan.totalCount) · живых \(scan.aliveCount)")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                Spacer(minLength: 4)
                if let note = scan.stopNote {
                    Text(note)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            ProgressView(value: Double(scan.checkedCount), total: Double(max(scan.totalCount, 1)))
                .tint(accent)
        }
    }

    private var startButton: some View {
        Button {
            Haptics.tap()
            scan.start(mode: mode)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 15, weight: .semibold))
                Text(mode == .fast ? "Быстрый скан · 50 IP" : "Глубокий скан · до 250 IP")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity)
            .background(
                LinearGradient(colors: [accent, accent.opacity(0.75)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
            )
            // v6.40: .shadow(radius: 12) убран — кнопка в прокручиваемом экране без offscreen-пасса.
        }
        .buttonStyle(.plain)
        .disabled(edges.isEmpty)
        .opacity(edges.isEmpty ? 0.5 : 1)
    }

    private var stopButton: some View {
        Button {
            Haptics.tap()
            scan.stop()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "stop.fill")
                    .font(.system(size: 13, weight: .semibold))
                Text("Стоп")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Text("\(scan.aliveCount) живых")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .opacity(0.85)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity)
            .background(Color.red.opacity(0.85),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func secondaryButton(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
            }
            .foregroundStyle(accent)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(accent.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .disabled(scan.isScanning || edges.isEmpty)
        .opacity((scan.isScanning || edges.isEmpty) ? 0.45 : 1)
    }

    private var scanInfoText: String {
        let stages = transport == .ws
            ? "Проверка: TCP :443 → TLS (SNI из cf_ips) → WebSocket Upgrade 101 → VLESS + 512 КБ внутри WebSocket."
            : "Проверка (XHTTP): TCP :443 → TLS + /cdn-cgi/trace (colo) → HTTP-проба xh-… → 256 КБ."
        switch mode {
        case .fast:
            return "\(stages) Быстрый скан: 50 случайных IP. 5 приоритетных подсетей с форумов (141.101.183.0/24, 8.6.112.0/24, 8.47.69.0/24, 162.159.192.0/24, 162.159.195.0/24) идут первыми, остальные — равномерно по всем 15 официальным блокам Cloudflare."
        case .deep:
            return "\(stages) Глубокий скан: до 250 случайных IP по всем подсетям Cloudflare. Автостоп — как только найдено 5 реально живых адресов. Кнопка «Стоп» работает в любой момент."
        }
    }

    // MARK: - список адресов

    private var resultsCard: some View {
        let list = scan.sortedEntries
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("Адреса")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                if onWiFi {
                    HStack(spacing: 3) {
                        Image(systemName: "wifi.exclamationmark")
                            .font(.system(size: 8.5, weight: .bold))
                        Text("Не LTE — активен Wi‑Fi")
                            .font(.system(size: 9.5, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.orange, in: Capsule())
                }
                Spacer()
                Text("живых \(scan.aliveCount) · проверено \(scan.checkedCount)/\(scan.totalCount)")
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 6)

            LazyVStack(spacing: 0) {
                ForEach(Array(list.enumerated()), id: \.element.id) { index, entry in
                    row(entry)
                    if index < list.count - 1 {
                        Divider().opacity(0.25).padding(.leading, 14)
                    }
                }
            }
        }
        .glassCard(corner: 18, padding: 0)
    }

    private func row(_ entry: CloudflareScanEntry) -> some View {
        let isPicked = scan.selectedIP == entry.ip
        return Button {
            Haptics.select()
            scan.select(entry.ip)
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(entry.ip)
                            .font(.system(size: 13.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.primary)
                        if entry.priority {
                            Text("форум")
                                .font(.system(size: 8, weight: .bold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .foregroundStyle(accent)
                                .background(accent.opacity(0.14), in: Capsule())
                        } else if entry.isBase {
                            Text("роутер")
                                .font(.system(size: 8, weight: .bold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .foregroundStyle(.secondary)
                                .background(Color.secondary.opacity(0.12), in: Capsule())
                        }
                    }
                    Text(entrySubtitle(entry))
                        .font(.system(size: 9).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                statusView(entry)
                Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15))
                    .foregroundStyle(isPicked ? accent : Color.secondary.opacity(0.35))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(isPicked ? accent.opacity(0.07) : Color.clear)
    }

    private func aliveLatency(_ entry: CloudflareScanEntry) -> String {
        if let ms = entry.ttfbMs { return "жив · TTFB \(ms) мс" }
        if let ms = entry.tcpMs { return "жив · \(ms) мс" }
        return "жив"
    }

    private func entrySubtitle(_ entry: CloudflareScanEntry) -> String {
        var parts: [String] = []
        if entry.isBase {
            parts.append("базовый адрес роутера")
        } else {
            parts.append(entry.subnet)
            if let note = entry.note { parts.append(note) }
        }
        if let colo = entry.colo { parts.append("colo \(colo)") }
        if let code = entry.tunnelCode {
            parts.append(transport == .ws ? "WS \(code)" : "xh HTTP \(code)")
        } else if let code = entry.httpCode, code != 200 {
            parts.append("trace HTTP \(code)")
        }
        if transport == .ws, let ttfb = entry.ttfbMs { parts.append("TTFB \(ttfb) мс") }
        if entry.bytes > 0 {
            parts.append(entry.bytes >= 1024 ? "\(entry.bytes / 1024) КБ" : "\(entry.bytes) Б")
        }
        if let speed = entry.speedKBps, speed > 0 {
            parts.append(String(format: "%.0f КБ/с", speed))
        }
        if let detail = entry.errorDetail,
           entry.status == .tlsOnly || entry.status == .frozen || entry.status == .tlsError
            || entry.status == .wsError || entry.status == .vlessError || entry.status == .wsOnly {
            parts.append(detail)
        }
        return parts.joined(separator: " · ")
    }

    private func statusView(_ entry: CloudflareScanEntry) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            switch entry.status {
            case .idle:
                Text("ожидает")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            case .checking:
                ProgressView().controlSize(.mini)
            case .aliveVLESS, .alive:
                if let ms = entry.ttfbMs ?? entry.tcpMs {
                    msBadge(ms, fastest: entry.ip == scan.bestAliveIP, tint: .green)
                }
                Text(entry.status.label)
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.green)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            case .wsOnly, .tlsOnly:
                if let ms = entry.ttfbMs ?? entry.tcpMs {
                    msBadge(ms, fastest: false, tint: .orange)
                }
                Text(entry.status.label)
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.orange)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            case .frozen:
                Text(entry.status.label)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.red)
            case .wsError, .vlessError:
                Text(entry.status.label)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.red)
            case .tcpTimeout:
                Text(entry.status.label)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.orange)
            case .tlsError:
                Text(entry.status.label)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func msBadge(_ ms: Int, fastest: Bool, tint: Color) -> some View {
        HStack(spacing: 4) {
            if fastest {
                Image(systemName: "bolt.fill").font(.system(size: 8.5, weight: .bold))
            }
            Text(fastest ? "Быстрейший · \(ms) мс" : "\(ms) мс")
                .font(.system(size: 10.5, weight: .bold).monospacedDigit())
        }
        .foregroundStyle(fastest ? Color.white : tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            fastest ? AnyShapeStyle(Color.green.gradient) : AnyShapeStyle(tint.opacity(0.14)),
            in: Capsule()
        )
    }

    // MARK: - выбранный адрес: скопировать vless:// / открыть в Shadowrocket

    private var selectedEntry: CloudflareScanEntry? {
        if let ip = scan.selectedIP, let entry = scan.entries.first(where: { $0.ip == ip }) {
            return entry
        }
        if let ip = scan.bestAliveIP, let entry = scan.entries.first(where: { $0.ip == ip }) {
            return entry
        }
        return scan.entries.first
    }

    private var selectedVLESSLink: String? {
        guard let entry = selectedEntry else { return nil }
        if let edge = edges.first(where: { $0.ip == entry.ip }) { return edge.vless }
        return CloudflareLinkBuilder.vlessLink(for: entry.ip, response: response, primary: primaryDevice)
    }

    private var actionCard: some View {
        let entry = selectedEntry
        let link = selectedVLESSLink
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Выбранный адрес")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if let entry {
                    if entry.status.isAlive {
                        Text(aliveLatency(entry))
                            .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.green)
                    }
                    Text(entry.ip)
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                } else {
                    Text("нет")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
            }

            Button {
                if let link { copyLink(link) }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: copied ? "checkmark.circle.fill" : "doc.on.doc.fill")
                        .font(.system(size: 15, weight: .semibold))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(copied ? "Скопировано в буфер" : "Скопировать vless://")
                            .font(.system(size: 14.5, weight: .semibold))
                        if let entry {
                            Text(entry.ip)
                                .font(.system(size: 10.5).monospacedDigit())
                                .opacity(0.75)
                        }
                    }
                    Spacer()
                }
                .foregroundStyle(copied ? Color.white : accent)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(copied ? AnyShapeStyle(Color.green.gradient)
                                     : AnyShapeStyle(accent.opacity(0.12)))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(accent.opacity(copied ? 0 : 0.35), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .disabled(link == nil)
            .opacity(link == nil ? 0.45 : 1)

            Button {
                if let link { openInShadowrocket(link) }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.up.forward.app.fill")
                        .font(.system(size: 15, weight: .semibold))
                    Text("В Shadowrocket")
                        .font(.system(size: 14.5, weight: .semibold))
                    Spacer()
                    Text("1 тап")
                        .font(.system(size: 10, weight: .semibold))
                        .opacity(0.8)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background(
                    LinearGradient(colors: [accent, accent.opacity(0.75)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
            }
            .buttonStyle(.plain)
            .disabled(link == nil)
            .opacity(link == nil ? 0.45 : 1)

            if let entry, entry.status != .idle, !entry.status.passedTLS {
                Text("Этот адрес не прошёл проверку (\(entry.status.label)) — ссылка всё равно соберётся, но ТСПУ может её заморозить.")
                    .font(.system(size: 9))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if transport == .xhttp, let ip = entry?.ip, let edge = edges.first(where: { $0.ip == ip }), let device = primaryDevice {
                Button {
                    Haptics.tap()
                    linkSheet = LinkTarget(device: device, ip: edge.ip)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "qrcode")
                        Text("QR-код и разрешения базового адреса")
                        Spacer()
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(accent)
                    .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
            }
        }
        .glassCard(corner: 18)
    }

    // MARK: - примечание

    private var noteText: some View {
        Text(transport == .ws
             ? "Проверка идёт напрямую с этого iPhone к выбранному IP (без роутера). Этап 1 — TCP :443 (2 с) и настоящий TLS с SNI \(sniLabel). Этап 2 — WebSocket Upgrade на путь WS (ждём HTTP 101 от xray_sr через туннель). Этап 3 — прямо в этом же WebSocket — минимальный VLESS-запрос (UUID из ответа роутера, только в памяти) и ≥ 512 КБ с speed.cloudflare.com:80 через туннель Flint 4: TTFB внутри VLESS и КБ/с. Снаружи ТСПУ видит только \(sniLabel). Ссылка vless:// собирается из шаблона с роутера — UUID и путь в приложении не хранятся."
             : "Проверка (XHTTP) идёт напрямую с этого iPhone к выбранному IP (без роутера). Этап 1 — TCP :443 (2 с). Этап 2 — TLS с SNI \(sniLabel) + GET /cdn-cgi/trace (нужен HTTP 200 и colo). Этап 3 — HTTP-проба на путь xh-… (ответ xray без заморозки). Этап 4 — 256 КБ с того же IP и скорость КБ/с. Ссылка vless:// собирается из шаблона с роутера — UUID и путь в приложении не хранятся.")
            .font(.system(size: 10))
            .foregroundStyle(.tertiary)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }

    private var emptyCard: some View {
        VStack(spacing: 6) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 20))
                .foregroundStyle(.secondary)
            Text("Нет списка адресов — потяните вниз, чтобы перечитать с роутера")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(18)
        .glassCard(corner: 18, padding: 0)
    }

    // MARK: - данные

    /// Устройство для листа ссылки: живой список из `/cgi-bin/vless_gen`,
    /// а если он ещё не пришёл — собранный из ответа `cf_ips`.
    private var primaryDevice: VLESSDevice? {
        if let device = tools.vlessGen?.devices?.first(where: { $0.isPrimary }) {
            return device
        }
        guard let shown = response?.ips, !shown.isEmpty else { return nil }
        let links = shown.map { VLESSDeviceLink(ip: $0.ip, primary: $0.primary, link: $0.vless) }
        return VLESSDevice(email: "my_iphone_xhttp_street", uuid: "",
                           primary: true, name: "My iPhone xhttp улица",
                           created: nil, link: links.first?.link ?? "",
                           links: links)
    }

    // MARK: - действия

    private func reload() async {
        if scan.isScanning { scan.stop() }
        await tools.loadCloudflareIPs(transport: transport.rawValue)
        if tools.vlessGen == nil { await tools.loadVlessDevices() }
    }

    private func syncFromRouter() {
        guard let r = response else { return }
        let sni = r.sni ?? r.host ?? ""
        let host = r.host ?? sni
        let uuid = r.uuid ?? CloudflareLinkBuilder.uuid(response: r, primary: nil) ?? ""
        scan.configure(transport: transport, sni: sni, host: host, path: r.path ?? "/", uuid: uuid)
        scan.setBase(edges)
    }

    private func startPathMonitor() {
        guard pathMonitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { path in
            let wired = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)
            DispatchQueue.main.async { onWiFi = wired }
        }
        monitor.start(queue: DispatchQueue(label: "agh.cfview.path"))
        pathMonitor = monitor
    }

    @MainActor
    private func copyLink(_ link: String) {
        UIPasteboard.general.string = link
        Haptics.success()
        withAnimation(.easeOut(duration: 0.2)) { copied = true }
        Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            withAnimation(.easeOut(duration: 0.2)) { copied = false }
        }
    }

    /// shadowrocket://add/<percent-encoded vless://…> — штатная схема
    /// одно-узловой ссылки Shadowrocket. Ссылка заранее кладётся в буфер:
    /// если приложение не установилось/не открылось, вставится вручную.
    @MainActor
    private func openInShadowrocket(_ link: String) {
        UIPasteboard.general.string = link
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        guard let encoded = link.addingPercentEncoding(withAllowedCharacters: allowed),
              let url = URL(string: "shadowrocket://add/" + encoded) else {
            tools.message = "Не удалось собрать ссылку для Shadowrocket — vless:// уже в буфере"
            return
        }
        Haptics.tap()
        UIApplication.shared.open(url, options: [:]) { ok in
            if !ok {
                Task { @MainActor in
                    tools.message = "Shadowrocket не открылся — vless:// уже в буфере обмена"
                }
            }
        }
    }
}

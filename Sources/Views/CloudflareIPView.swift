import SwiftUI
import UIKit

// MARK: - v4.2.3: проверка адресов Cloudflare с iPhone

/// Карточка «Проверка Cloudflare IP» для входа «с улицы» (VLESS-XHTTP).
///
/// Список адресов и готовые `vless://` ссылки приходят с роутера
/// (`/cgi-bin/cf_ips`), а задержка измеряется прямо с iPhone TCP-соединением
/// к порту 443 каждого адреса — тот же путь, которым пойдёт трафик.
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

    /// ip → миллисекунды (`nil` внутри — таймаут, ключа нет — ещё не мерили).
    @State private var pings: [String: Int?] = [:]
    @State private var tested: Set<String> = []
    @State private var isTesting = false
    @State private var sortBySpeed = false
    @State private var selected: String?
    @State private var copied = false
    /// v4.2.4: лист с готовой ссылкой на выбранный адрес.
    @State private var linkSheet: LinkTarget?

    private var accent: Color { theme.accent ?? Color(red: 0.16, green: 0.60, blue: 0.96) }
    private var response: CloudflareIPsResponse? { tools.cfIPs }
    private var edges: [CloudflareEdge] { response?.ips ?? [] }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    headerCard
                    testCard
                    if edges.isEmpty {
                        emptyCard
                    } else {
                        listCard
                    }
                    copyCard
                    VLESSDevicesCard()
                    noteText
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 28)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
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
                    .disabled(tools.isLoadingCfIPs || isTesting)
                }
            }
            .task {
                if response == nil { await tools.loadCloudflareIPs() }
                if tools.vlessGen == nil { await tools.loadVlessDevices() }
            }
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
                if let count = response?.count, count > 0 {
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
        return "Туннель Flint 4 · XHTTP"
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

    // MARK: - кнопка проверки

    private var testCard: some View {
        VStack(spacing: 8) {
            Button {
                Task { await test() }
            } label: {
                HStack(spacing: 8) {
                    if isTesting {
                        ProgressView().tint(.white).controlSize(.small)
                    } else {
                        Image(systemName: "speedometer")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    Text(isTesting ? "Меряю задержку…" : "Проверить пинг")
                        .font(.system(size: 15, weight: .semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(
                    LinearGradient(colors: [accent, accent.opacity(0.75)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
                .shadow(color: accent.opacity(0.35), radius: 12, x: 0, y: 5)
            }
            .buttonStyle(.plain)
            .disabled(isTesting || edges.isEmpty)

            Text("TCP до порта 443 с этого iPhone, у каждого адреса свой таймаут 3 с")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    // MARK: - адреса

    private var listCard: some View {
        VStack(spacing: 0) {
            ForEach(shownEdges) { edge in
                row(edge)
                if edge.id != shownEdges.last?.id {
                    Divider().opacity(0.25).padding(.leading, 14)
                }
            }
        }
        .glassCard(corner: 18, padding: 0)
    }

    private func row(_ edge: CloudflareEdge) -> some View {
        let isFastest = edge.ip == fastestIP
        let isPicked = selected == edge.ip
        return Button {
            Haptics.select()
            withAnimation(.easeOut(duration: 0.18)) { selected = edge.ip }
            if let device = primaryDevice {
                linkSheet = LinkTarget(device: device, ip: edge.ip)
            }
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(edge.ip)
                            .font(.system(size: 14, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.primary)
                        if edge.primary == true {
                            Text("основной")
                                .font(.system(size: 8.5, weight: .bold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .foregroundStyle(accent)
                                .background(accent.opacity(0.14), in: Capsule())
                        }
                    }
                    Text(edge.shownLabel)
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if isTesting, !tested.contains(edge.ip) {
                    ProgressView().controlSize(.mini)
                } else if let ms = milliseconds(edge.ip) {
                    msBadge(ms, fastest: isFastest)
                } else if tested.contains(edge.ip) {
                    Text("таймаут")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.orange)
                }
                Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15))
                    .foregroundStyle(isPicked ? accent : Color.secondary.opacity(0.35))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(isPicked ? accent.opacity(0.07) : Color.clear)
    }

    private func msBadge(_ ms: Int, fastest: Bool) -> some View {
        HStack(spacing: 4) {
            if fastest {
                Image(systemName: "bolt.fill").font(.system(size: 8.5, weight: .bold))
            }
            Text(fastest ? "Быстрейший · \(ms) мс" : "\(ms) мс")
                .font(.system(size: 10.5, weight: .bold).monospacedDigit())
        }
        .foregroundStyle(fastest ? Color.white : Color.primary)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            fastest ? AnyShapeStyle(Color.green.gradient) : AnyShapeStyle(Color.primary.opacity(0.07)),
            in: Capsule()
        )
    }

    // MARK: - копирование

    private var copyCard: some View {
        VStack(spacing: 8) {
            Button {
                copyLink()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: copied ? "checkmark.circle.fill" : "doc.on.doc.fill")
                        .font(.system(size: 15, weight: .semibold))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(copied ? "Скопировано в буфер" : "Скопировать vless://")
                            .font(.system(size: 14.5, weight: .semibold))
                        if let edge = copyEdge {
                            Text(edge.ip)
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
                        .fill(copied ? AnyShapeStyle(Color.green.gradient) : AnyShapeStyle(accent.opacity(0.12)))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(accent.opacity(copied ? 0 : 0.35), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .disabled(copyEdge == nil)
        }
    }

    private var noteText: some View {
        Text("Ссылка соберётся сама — UUID и путь берутся из конфига на роутере. Вставьте её в Shadowrocket: подключение пойдёт через выбранный адрес Cloudflare.")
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

    private var shownEdges: [CloudflareEdge] {
        guard sortBySpeed else { return edges }
        return edges.sorted { a, b in
            switch (milliseconds(a.ip), milliseconds(b.ip)) {
            case let (x?, y?): return x < y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return false
            }
        }
    }

    private var fastestIP: String? {
        var best: (String, Int)?
        for edge in edges {
            guard let ms = milliseconds(edge.ip) else { continue }
            if best == nil || ms < best!.1 { best = (edge.ip, ms) }
        }
        return best?.0
    }

    private func milliseconds(_ ip: String) -> Int? {
        guard let value = pings[ip] else { return nil }
        return value
    }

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

    private var copyEdge: CloudflareEdge? {
        if let id = selected, let edge = edges.first(where: { $0.ip == id }) { return edge }
        if let id = fastestIP, let edge = edges.first(where: { $0.ip == id }) { return edge }
        return edges.first(where: { $0.primary == true }) ?? edges.first
    }

    // MARK: - действия

    private func reload() async {
        await tools.loadCloudflareIPs()
        if let shown = response?.ips, !shown.isEmpty {
            pings = [:]
            tested = []
            sortBySpeed = false
            selected = nil
        }
    }

    /// Параллельный замер всех адресов: результаты появляются по мере готовности.
    @MainActor
    private func test() async {
        guard !isTesting, !edges.isEmpty else { return }
        let list = edges
        isTesting = true
        sortBySpeed = false
        pings = [:]
        tested = []
        selected = nil
        Haptics.tap()

        await withTaskGroup(of: (String, Int?).self) { group in
            for edge in list {
                group.addTask {
                    (edge.ip, await TCPPing.measure(host: edge.ip, port: 443, timeout: 3))
                }
            }
            for await (ip, ms) in group {
                withAnimation(.easeOut(duration: 0.18)) {
                    pings[ip] = ms
                    tested.insert(ip)
                }
            }
        }

        withAnimation(.easeInOut(duration: 0.3)) {
            sortBySpeed = true
            selected = fastestIP
            isTesting = false
        }
        if fastestIP != nil { Haptics.success() } else { Haptics.warning() }
    }

    @MainActor
    private func copyLink() {
        guard let edge = copyEdge else { return }
        UIPasteboard.general.string = edge.vless
        Haptics.success()
        withAnimation(.easeOut(duration: 0.2)) { copied = true }
        Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            withAnimation(.easeOut(duration: 0.2)) { copied = false }
        }
    }
}

import SwiftUI

enum RouterNodeFilter: String, CaseIterable, Identifiable {
    case all
    case torrent
    case xhttp
    case hysteria

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "Все"
        case .torrent: return "Torrent"
        case .xhttp: return "XHTTP"
        case .hysteria: return "Hysteria2"
        }
    }

    func matches(_ node: XraySubs.Node) -> Bool {
        let name = node.name.lowercased()
        switch self {
        case .all:
            return true
        case .torrent:
            return name.contains("torrent")
        case .xhttp:
            return (node.transport ?? "").lowercased() == "xhttp" || name.contains("xhttp")
        case .hysteria:
            return (node.proto ?? "").lowercased().contains("hysteria") || name.contains("hy2")
        }
    }
}

enum RouterSection: String, CaseIterable, Identifiable {
    case status
    case openclash
    case xray

    var id: String { rawValue }

    var title: String {
        switch self {
        case .status: return "Роутер"
        case .openclash: return "OpenClash"
        case .xray: return "Xray"
        }
    }

    var icon: String {
        switch self {
        case .status: return "wifi.router.fill"
        case .openclash: return "shield.lefthalf.filled"
        case .xray: return "network"
        }
    }
}

struct RouterView: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var router: RouterClient
    @EnvironmentObject var theme: ThemeSettings
    @AppStorage("router_node_filter") private var filterRaw: String = RouterNodeFilter.all.rawValue
    @State private var section: RouterSection = .status

    // выбор времени для сервера OpenClash
    @State private var timerNode: String?
    @State private var showTimeDialog = false
    @State private var showCustomMinutes = false
    @State private var customMinutes = "45"

    // подтверждения
    @State private var confirmReboot = false

    private var base: String {
        if let url = client.config?.routerURL, !url.isEmpty { return url }
        return "http://192.168.8.1"
    }

    private var filter: RouterNodeFilter {
        RouterNodeFilter(rawValue: filterRaw) ?? .all
    }

    private var accent: Color {
        theme.accent ?? Color(red: 0.62, green: 0.44, blue: 0.98)
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                VStack(spacing: 0) {
                    sectionSwitcher(proxy)

                    ScrollView {
                        VStack(spacing: 14) {
                            if let err = router.lastError {
                                glassBanner(text: err, color: .red, icon: "exclamationmark.triangle.fill")
                            }
                            if let msg = router.message {
                                glassBanner(text: msg, color: .blue, icon: "info.circle.fill")
                            }
                            if router.onReserve {
                                reserveBanner
                            }

                            statusCard
                                .id(RouterSection.status.rawValue)
                            externalIPCard
                            wifiCard
                            openClashCard
                                .id(RouterSection.openclash.rawValue)
                            xrayCard
                                .id(RouterSection.xray.rawValue)
                            dangerCard
                        }
                        .padding(.horizontal, 14)
                        .padding(.bottom, 24)
                    }
                    .refreshable {
                        router.baseURL = base
                        await router.refreshAll()
                    }
                }
                .background(AuroraBackground(accent: accent).opacity(0.9))
                .navigationTitle("Роутер")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            Haptics.tap()
                            Task {
                                router.baseURL = base
                                await router.refreshAll()
                            }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                }
                .task {
                    router.baseURL = base
                    if router.status == nil {
                        await router.refreshAll()
                    }
                }
                .confirmationDialog(
                    "На сколько включить сервер?",
                    isPresented: $showTimeDialog,
                    titleVisibility: .visible
                ) {
                    Button("15 минут") { applyTimer(15) }
                    Button("30 минут") { applyTimer(30) }
                    Button("1 час") { applyTimer(60) }
                    Button("3 часа") { applyTimer(180) }
                    Button("Своё время…") {
                        customMinutes = "45"
                        showCustomMinutes = true
                    }
                    Button("Навсегда") { applyTimer(0) }
                    Button("Отмена", role: .cancel) { timerNode = nil }
                } message: {
                    Text(timerNode ?? "")
                }
                .alert("Своё время (минуты)", isPresented: $showCustomMinutes) {
                    TextField("45", text: $customMinutes)
                        .keyboardType(.numberPad)
                    Button("Включить") {
                        let value = Int(customMinutes.trimmingCharacters(in: .whitespaces)) ?? 0
                        applyTimer(max(1, value))
                    }
                    Button("Отмена", role: .cancel) { timerNode = nil }
                }
                .alert("Перезагрузить роутер?", isPresented: $confirmReboot) {
                    Button("Перезагрузить", role: .destructive) {
                        Haptics.warning()
                        Task { await router.rebootRouter() }
                    }
                    Button("Отмена", role: .cancel) {}
                } message: {
                    Text("Интернет и все службы Flint 4 (AdGuard Home, OpenClash, Tailscale) пропадут на 1–2 минуты.")
                }
            }
        }
    }

    private func applyTimer(_ minutes: Int) {
        guard let node = timerNode else { return }
        Haptics.select()
        Task { await router.selectClashNode(node, minutes: minutes) }
        timerNode = nil
    }

    // MARK: - Переключатель секций

    private func sectionSwitcher(_ proxy: ScrollViewProxy) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(RouterSection.allCases) { item in
                    let active = section == item
                    Button {
                        Haptics.tap()
                        section = item
                        withAnimation(.easeInOut(duration: 0.25)) {
                            proxy.scrollTo(item.rawValue, anchor: .top)
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: item.icon)
                                .font(.system(size: 11, weight: .semibold))
                            Text(item.title)
                                .font(.system(size: 12, weight: active ? .semibold : .regular))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .foregroundStyle(active ? accent : Color.primary.opacity(0.8))
                        .glassPill(tint: accent, active: active)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    Haptics.success()
                    router.baseURL = base
                    Task { await router.checkEverything() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "bolt.horizontal.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Проверить всё")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .foregroundStyle(accent)
                    .glassPill(tint: accent, active: true)
                }
                .buttonStyle(.plain)
                .disabled(router.isPinging)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
    }

    // MARK: - Баннеры

    private func glassBanner(text: String, color: Color, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
            Text(text).font(.footnote)
            Spacer(minLength: 0)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .glassCard(corner: 14, tint: color, padding: 0)
    }

    private var reserveBanner: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 17))
            VStack(alignment: .leading, spacing: 2) {
                Text("Работает резерв")
                    .font(.subheadline.weight(.bold))
                Text("\(router.clashPrimary.isEmpty ? "SE #1" : router.clashPrimary) недоступен — трафик идёт через \(router.clashAuto).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(Color(red: 0.93, green: 0.60, blue: 0.10))
        .padding(12)
        .glassCard(corner: 18, tint: Color(red: 0.95, green: 0.66, blue: 0.18), padding: 0)
    }

    // MARK: - Роутер

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "wifi.router.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Flint 4").font(.headline)
                    Text(uptimeText).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if router.isLoadingStatus { ProgressView().controlSize(.small) }
            }

            ServiceDotRow(items: serviceItems)

            Divider().opacity(0.4)

            HStack(spacing: 8) {
                tempChip(title: "CPU роутера", value: temp(router.status?.router_temp_c),
                         color: tempColor(router.status?.router_temp_c), icon: "cpu")
                tempChip(title: "ПК DESKTOP-25QDF5U",
                         value: pcTempText,
                         color: (router.status?.pc_online ?? false) ? tempColor(router.status?.pc_temp_c) : .secondary,
                         icon: (router.status?.pc_online ?? false) ? "desktopcomputer" : "desktopcomputer.and.arrow.down")
            }

            HStack(spacing: 8) {
                metric(title: "Свободно RAM", value: mb(router.status?.mem?.available_mb),
                       sub: "из \(mb(router.status?.mem?.total_mb))", color: .green)
                metric(title: "Загрузка CPU", value: pct(router.status?.cpu?.percent),
                       sub: "сейчас", color: cpuColor(router.status?.cpu?.percent))
                metric(title: "Swap", value: mb(router.status?.mem?.swap_free_mb),
                       sub: "свободно", color: .teal)
            }
        }
        .glassCard(tint: accent)
    }

    private var serviceItems: [ServiceDotRow.Item] {
        let order = ["openclash": "OpenClash", "xray": "Xray", "adguardhome": "AGH",
                     "tailscale": "Tailscale", "navidrome": "Navidrome"]
        let raw = router.status?.services ?? []
        var items: [ServiceDotRow.Item] = []
        for (key, title) in order {
            if let svc = raw.first(where: { $0.id == key }) {
                items.append(.init(id: key, name: title, running: svc.running == true))
            }
        }
        return items
    }

    private var pcTempText: String {
        guard let st = router.status else { return "—" }
        if st.pc_online == true, let temp = st.pc_temp_c {
            return tempText(temp)
        }
        if let age = st.pc_temp_age_sec, age > 0 {
            return "офлайн · \(ageText(age))"
        }
        return "офлайн"
    }

    private func ageText(_ seconds: Double) -> String {
        let s = Int(seconds)
        if s < 60 { return "\(s) с назад" }
        if s < 3600 { return "\(s / 60) мин назад" }
        return "\(s / 3600) ч назад"
    }

    private var uptimeText: String {
        let secs = router.status?.router_uptime_sec ?? router.status?.uptime_s
        guard let secs else { return "Статус роутера" }
        let total = Int(secs)
        let days = total / 86400
        let hours = (total % 86400) / 3600
        let mins = (total % 3600) / 60
        if days > 0 { return "Работает \(days) д \(hours) ч" }
        if hours > 0 { return "Работает \(hours) ч \(mins) мин" }
        return "Работает \(mins) мин"
    }

    private func tempChip(title: String, value: String, color: Color, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 10, weight: .semibold))
                Text(title).font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .glassCard(corner: 13, tint: color.opacity(0.7), padding: 0)
    }

    private func metric(title: String, value: String, sub: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.system(size: 15, weight: .bold, design: .rounded)).foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(sub).font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
        .glassCard(corner: 12, tint: color.opacity(0.5), padding: 0)
    }

    // MARK: - Внешний IP

    private var externalIPCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("Внешний IP и пинг", systemImage: "globe.europe.africa.fill")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button {
                    Haptics.tap()
                    Task { await router.loadExternalIP() }
                } label: {
                    if router.isLoadingExtIP {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(router.extIP == nil ? "Проверить" : "Обновить")
                            .font(.caption.weight(.semibold))
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(accent)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .glassPill(tint: accent, active: false)
                .disabled(router.isLoadingExtIP)
            }

            if let info = router.extIP {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(info.ip ?? "—")
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                        Text(countryText(info))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    pingBadge("1.1.1.1", info.ping_cloudflare_ms)
                    pingBadge("Google", info.ping_google_ms)
                }
            } else {
                Text("Нажми «Проверить»: узнаем страну выхода и задержку до Cloudflare и Google.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .glassCard(tint: .blue)
    }

    private func countryText(_ info: ExternalIPInfo) -> String {
        var parts: [String] = []
        if let c = info.country, !c.isEmpty { parts.append(flag(c) + " " + c) }
        if let colo = info.colo, !colo.isEmpty { parts.append("Cloudflare \(colo)") }
        if let warp = info.warp, !warp.isEmpty { parts.append("WARP \(warp)") }
        return parts.isEmpty ? "страна неизвестна" : parts.joined(separator: " · ")
    }

    private func flag(_ code: String) -> String {
        let base: UInt32 = 127397
        var out = ""
        for scalar in code.uppercased().unicodeScalars {
            if let value = UnicodeScalar(base + scalar.value) {
                out.unicodeScalars.append(value)
            }
        }
        return out
    }

    private func pingBadge(_ title: String, _ ms: Double?) -> some View {
        VStack(spacing: 1) {
            Text(title).font(.system(size: 9)).foregroundStyle(.secondary)
            Text(ms != nil ? "\(Int(ms!)) мс" : "—")
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(pingColor(ms))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .glassCard(corner: 10, tint: pingColor(ms).opacity(0.6), padding: 0)
    }

    // MARK: - Кто сейчас в Wi-Fi

    private var wifiCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("Кто сейчас в Wi-Fi", systemImage: "dot.radiowaves.left.and.right")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if router.isLoadingWifi {
                    ProgressView().controlSize(.small)
                } else {
                    Text(countsText)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }

            let clients = router.wifi?.clients ?? []
            if clients.isEmpty {
                Text("Список пуст — обнови экран.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(clients) { item in
                    wifiRow(item)
                    if item.id != clients.last?.id {
                        Divider().opacity(0.35)
                    }
                }
            }
        }
        .glassCard(tint: .cyan)
    }

    private var countsText: String {
        guard let counts = router.wifi?.counts else { return "" }
        let parts = ["2.4G", "5G", "6G", "LAN"].compactMap { key -> String? in
            guard let value = counts[key], value > 0 else { return nil }
            return "\(key) \(value)"
        }
        return parts.joined(separator: " · ")
    }

    private func wifiRow(_ item: WifiClientsResponse.Client) -> some View {
        HStack(spacing: 8) {
            Image(systemName: item.wired == true ? "cable.connector" : "wifi")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text((item.host?.isEmpty == false ? item.host! : item.ip))
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Text(item.ip)
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if let dbm = item.signal_dbm {
                SignalBars(dbm: dbm)
                Text("\(Int(dbm))")
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            BandBadge(band: item.band ?? "LAN")
        }
        .padding(.vertical, 1)
    }

    // MARK: - OpenClash

    private var openClashCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 19))
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("OpenClash").font(.headline)
                    Text(clashSubtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if router.isLoadingClash { ProgressView().controlSize(.small) }
            }

            HStack(spacing: 6) {
                infoPill("Сейчас", router.clashActive.isEmpty ? "—" : router.clashActive, .green)
                infoPill("Основной", router.clashPrimary.isEmpty ? "—" : router.clashPrimary, .gray)
            }

            if let end = router.timerEnd, end.timeIntervalSinceNow > 0 {
                timerStrip(end: end)
            }

            HStack(spacing: 8) {
                actionButton(title: router.isPinging ? "Проверяю…" : "Проверить пинги",
                             icon: "waveform.path.ecg", busy: router.isPinging) {
                    Haptics.tap()
                    Task { await router.loadClashServers(ping: true) }
                }
                actionButton(title: router.isLoadingSpeed ? "Замеряю…" : "Скорость",
                             icon: "speedometer", busy: router.isLoadingSpeed) {
                    Haptics.tap()
                    Task { await router.clashSpeed() }
                }
                if let mbps = router.clashSpeedMbps {
                    Text(String(format: "%.1f Мбит/с", mbps))
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(.green)
                        .monospacedDigit()
                }
            }

            HStack(spacing: 8) {
                actionButton(title: "Обновить подписку", icon: "arrow.triangle.2.circlepath",
                             busy: router.updatingSubscription == "openclash",
                             tint: .purple) {
                    Haptics.select()
                    Task { await router.updateSubscription("openclash") }
                }
                if router.timerEnd != nil || router.clash?.pinned == true {
                    actionButton(title: "Вернуть сейчас", icon: "arrow.uturn.backward",
                                 busy: false, tint: .orange) {
                        Haptics.warning()
                        Task { await router.revertClash() }
                    }
                }
            }

            Text("Живые: \(router.clashAlive) из \(router.clashTotal) · по возрастанию пинга")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)

            let alive = router.clashServers.filter { ($0.delay_ms ?? 0) > 0 }
            if alive.isEmpty {
                Text(router.isPinging ? "Проверяю задержки…" : "Живых нод нет — нажми «Проверить пинги».")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(alive) { server in
                    clashServerRow(server)
                    if server.id != alive.last?.id { Divider().opacity(0.35) }
                }
            }
        }
        .glassCard(tint: .green)
    }

    private var clashSubtitle: String {
        var parts: [String] = []
        if let auto = router.clash?.auto_now, !auto.isEmpty { parts.append("резерв: \(auto)") }
        if router.clash?.pinned == true { parts.append("выбран вручную") }
        return parts.isEmpty ? "Ноды подписки и WireGuard" : parts.joined(separator: " · ")
    }

    private func infoPill(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 9)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .glassCard(corner: 10, tint: color.opacity(0.5), padding: 0)
    }

    private func timerStrip(end: Date) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let left = max(0, Int(end.timeIntervalSince(context.date)))
            HStack(spacing: 8) {
                Image(systemName: "timer").foregroundStyle(.orange)
                Text(router.timerNode ?? "Временный сервер")
                    .font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 4)
                Text(clock(left))
                    .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.orange)
                Button("Вернуть") {
                    Haptics.warning()
                    Task { await router.revertClash() }
                }
                .font(.system(size: 11, weight: .bold))
                .buttonStyle(.plain)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .glassPill(tint: .orange, active: true)
            }
            .padding(9)
            .glassCard(corner: 13, tint: .orange, padding: 0)
        }
    }

    private func clock(_ seconds: Int) -> String {
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        let s = seconds % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%02d:%02d", m, s)
    }

    private func clashServerRow(_ server: OpenClashServers.Server) -> some View {
        let active = server.name == router.clashActive
        let switching = router.switchingNode == server.name
        return Button {
            Haptics.tap()
            timerNode = server.name
            showTimeDialog = true
        } label: {
            HStack(spacing: 8) {
                Circle()
                    .fill(active ? Color.green : Color.secondary.opacity(0.35))
                    .frame(width: 7, height: 7)
                Text(server.name)
                    .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("\(server.delay_ms ?? 0) мс")
                    .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(pingColor(Double(server.delay_ms ?? 0)))
                if switching {
                    ProgressView().controlSize(.small)
                } else if active {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.green)
                } else {
                    Image(systemName: "timer")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, 2)
    }

    // MARK: - Xray

    private var xrayCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "network")
                    .font(.system(size: 18))
                    .foregroundStyle(.purple)
                VStack(alignment: .leading, spacing: 2) {
                    Text("VPN-узлы Xray (xfizz.cc)").font(.headline)
                    Text(subsSubtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if router.isLoadingNodes { ProgressView().controlSize(.small) }
            }

            actionButton(title: "Обновить подписку Xray", icon: "arrow.triangle.2.circlepath",
                         busy: router.updatingSubscription == "xray", tint: .purple) {
                Haptics.select()
                Task { await router.updateSubscription("xray") }
            }

            Picker("Фильтр", selection: Binding(
                get: { filter },
                set: { filterRaw = $0.rawValue }
            )) {
                ForEach(RouterNodeFilter.allCases) { f in
                    Text(f.title).tag(f)
                }
            }
            .pickerStyle(.segmented)

            if let now = currentActive(), !now.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "bolt.horizontal.circle.fill").foregroundStyle(.green)
                    Text("Активен: \(now)").font(.caption).lineLimit(1)
                }
            }

            if filteredNodes.isEmpty {
                Text(router.isLoadingNodes ? "Загружаю узлы…" : "Узлы не загрузились — потяни вниз")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(filteredNodes) { node in
                    nodeRow(node)
                    if node.id != filteredNodes.last?.id { Divider().opacity(0.35) }
                }
            }
        }
        .glassCard(tint: .purple)
    }

    private var dangerCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Роутер").font(.subheadline.weight(.semibold))
            Button(role: .destructive) {
                Haptics.warning()
                confirmReboot = true
            } label: {
                HStack {
                    Image(systemName: "power")
                    Text("Перезагрузить роутер")
                    Spacer()
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.red)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .glassCard(corner: 13, tint: .red, padding: 0)
            }
            .buttonStyle(.plain)
            if let item = router.status?.services?.first(where: { $0.restartable == true }) {
                let id = item.id
                Button {
                    Haptics.tap()
                    Task { await router.restart(service: id) }
                } label: {
                    HStack {
                        Image(systemName: "arrow.triangle.2.circlepath")
                        Text(router.restartingService == id ? "Перезапускаю \(item.name)…" : "Перезапустить \(item.name)")
                        Spacer()
                    }
                    .font(.subheadline)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .glassCard(corner: 13, tint: .teal, padding: 0)
                }
                .buttonStyle(.plain)
                .disabled(router.restartingService != nil)
            }
        }
        .glassCard(tint: .red)
    }

    private var subsSubtitle: String {
        guard let subs = router.subs else { return "Список узлов" }
        var parts: [String] = []
        if let used = subs.used_gb { parts.append(String(format: "%.1f ГБ трафика", used)) }
        if let label = subs.expire_label, !label.isEmpty { parts.append("до \(label)") }
        if let online = subs.online, let total = subs.total {
            parts.append("\(Int(online))/\(Int(total)) онлайн")
        }
        return parts.isEmpty ? "Список узлов" : parts.joined(separator: " · ")
    }

    private var filteredNodes: [XraySubs.Node] {
        (router.subs?.nodes ?? []).filter { filter.matches($0) }
    }

    private func currentActive() -> String? {
        router.activeNode.isEmpty ? nil : router.activeNode
    }

    private func nodeRow(_ node: XraySubs.Node) -> some View {
        let isActive = node.name == router.activeNode
        let isTesting = router.testingNode == node.name
        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(node.name)
                    .font(.system(size: 12.5, weight: isActive ? .semibold : .regular))
                    .lineLimit(2)
                HStack(spacing: 4) {
                    tag(node.proto ?? "—", color: .purple)
                    if let tr = node.transport, !tr.isEmpty { tag(tr, color: .gray) }
                    if let sec = node.security, !sec.isEmpty, sec != "none" { tag(sec, color: .blue) }
                }
                if let spd = router.speed[node.name] {
                    Text(String(format: "%.1f Мбит/с", spd))
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.green)
                }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 6) {
                Text(pingText(node.ping_ms))
                    .font(.system(size: 11, weight: .bold).monospacedDigit())
                    .foregroundStyle(pingColor(node.ping_ms))
                HStack(spacing: 8) {
                    if isTesting {
                        ProgressView().controlSize(.small)
                    } else {
                        Button {
                            Haptics.tap()
                            Task { await router.testSpeed(node.name) }
                        } label: {
                            Image(systemName: "speedometer").font(.caption)
                        }
                        .buttonStyle(.borderless)
                        .disabled(router.testingNode != nil)
                    }
                    if isActive {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    } else if router.switchingNode == node.name {
                        ProgressView().controlSize(.small)
                    } else {
                        Button {
                            Haptics.select()
                            Task { await router.switchNode(node.name) }
                        } label: {
                            Image(systemName: "arrow.left.arrow.right").font(.caption)
                        }
                        .buttonStyle(.borderless)
                        .disabled(router.switchingNode != nil)
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if !isActive && router.switchingNode == nil {
                Haptics.select()
                Task { await router.switchNode(node.name) }
            }
        }
    }

    private func tag(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .semibold))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color)
    }

    private func actionButton(title: String, icon: String, busy: Bool,
                              tint: Color = .accentColor,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if busy {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                }
                Text(title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .foregroundStyle(tint)
            .glassPill(tint: tint, active: false)
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }

    // MARK: - Форматирование

    private func pingText(_ ms: Double?) -> String {
        guard let ms = ms else { return "offline" }
        return "\(Int(ms)) мс"
    }

    private func pingColor(_ ms: Double?) -> Color {
        guard let ms = ms else { return .secondary }
        if ms < 100 { return .green }
        if ms < 180 { return .green.opacity(0.85) }
        if ms < 300 { return .orange }
        return .red
    }

    private func temp(_ value: Double?) -> String {
        guard let value else { return "—" }
        return tempText(value)
    }

    private func tempText(_ value: Double) -> String {
        String(format: "%.0f °C", value)
    }

    private func tempColor(_ value: Double?) -> Color {
        guard let value else { return .secondary }
        if value >= 85 { return .red }
        if value >= 70 { return .orange }
        return .green
    }

    private func mb(_ value: Double?) -> String {
        guard let value else { return "—" }
        return "\(Int(value)) МБ"
    }

    private func pct(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "%.0f%%", value)
    }

    private func cpuColor(_ value: Double?) -> Color {
        guard let value else { return .secondary }
        if value > 80 { return .red }
        if value > 50 { return .orange }
        return .green
    }
}

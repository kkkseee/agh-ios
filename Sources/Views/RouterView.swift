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

struct RouterView: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var router: RouterClient
    @AppStorage("router_node_filter") private var filterRaw: String = RouterNodeFilter.all.rawValue

    private var base: String {
        if let url = client.config?.routerURL, !url.isEmpty { return url }
        return "http://192.168.8.1"
    }

    private var filter: RouterNodeFilter {
        RouterNodeFilter(rawValue: filterRaw) ?? .all
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let err = router.lastError {
                        banner(text: err, color: .red, icon: "exclamationmark.triangle.fill")
                    }
                    if let msg = router.message {
                        banner(text: msg, color: .blue, icon: "info.circle.fill")
                    }
                    statusCard
                    vpnCard
                    dohCard
                }
                .padding()
            }
            .navigationTitle("Роутер")
            .refreshable {
                router.baseURL = base
                await router.refreshAll()
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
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
        }
    }

    // MARK: - Баннеры

    private func banner(text: String, color: Color, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
            Text(text).font(.footnote)
            Spacer(minLength: 0)
        }
        .foregroundStyle(color)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - Карточка статуса

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "wifi.router.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Flint 4").font(.headline)
                    Text(uptimeText).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if router.isLoadingStatus {
                    ProgressView()
                }
            }

            memGrid

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("Службы").font(.subheadline.bold())
                ForEach(services) { svc in
                    serviceRow(svc)
                }
                if services.isEmpty {
                    Text("Нет данных — потяни вниз, чтобы обновить")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var services: [RouterStatus.Service] {
        router.status?.services ?? []
    }

    private var uptimeText: String {
        guard let secs = router.status?.uptime_s else { return "Статус роутера" }
        let days = Int(secs) / 86400
        let hours = (Int(secs) % 86400) / 3600
        let mins = (Int(secs) % 3600) / 60
        if days > 0 { return "Работает \(days) д \(hours) ч" }
        if hours > 0 { return "Работает \(hours) ч \(mins) мин" }
        return "Работает \(mins) мин"
    }

    private var memGrid: some View {
        let mem = router.status?.mem
        let cpu = router.status?.cpu?.percent
        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                metric(title: "Свободно RAM", value: mb(mem?.available_mb), sub: "из \(mb(mem?.total_mb))", color: .green)
                metric(title: "Занято", value: pct(mem?.used_pct), sub: "память", color: memColor(mem?.used_pct))
            }
            HStack(spacing: 10) {
                metric(title: "Загрузка CPU", value: pct(cpu), sub: "сейчас", color: cpuColor(cpu))
                metric(title: "Swap свободно", value: mb(mem?.swap_free_mb), sub: "из \(mb(mem?.swap_total_mb))", color: .teal)
            }
        }
    }

    private func metric(title: String, value: String, sub: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.title3.bold()).foregroundStyle(color)
            Text(sub).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    private func serviceRow(_ svc: RouterStatus.Service) -> some View {
        let running = svc.running == true
        return HStack(spacing: 10) {
            Circle()
                .fill(running ? Color.green : Color.orange)
                .frame(width: 9, height: 9)
            Text(svc.name).font(.subheadline)
            Text(running ? (svc.http == false ? "запущен (нет ответа)" : "работает") : "остановлен")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            if svc.restartable == true {
                if router.restartingService == svc.id {
                    ProgressView().controlSize(.small)
                } else {
                    Button {
                        Task { await router.restart(service: svc.id) }
                    } label: {
                        Label("Перезапустить", systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption.bold())
                            .labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(.bordered)
                    .disabled(router.restartingService != nil)
                }
            }
        }
    }

    // MARK: - VPN-узлы

    private var vpnCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "network")
                    .font(.system(size: 22))
                    .foregroundStyle(.purple)
                VStack(alignment: .leading, spacing: 2) {
                    Text("VPN-узлы xfizz.cc").font(.headline)
                    Text(subsSubtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if router.isLoadingNodes { ProgressView() }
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
                    Text("Активен: \(now)")
                        .font(.caption)
                        .lineLimit(1)
                }
            }

            if filteredNodes.isEmpty {
                Text(router.isLoadingNodes ? "Загружаю узлы..." : "Узлы не загрузились — потяни вниз")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(filteredNodes) { node in
                    nodeRow(node)
                    if node.id != filteredNodes.last?.id {
                        Divider()
                    }
                }
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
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
                    .font(.subheadline)
                    .lineLimit(2)
                HStack(spacing: 4) {
                    tag(node.proto ?? "—", color: .purple)
                    if let tr = node.transport, !tr.isEmpty { tag(tr, color: .gray) }
                    if let sec = node.security, !sec.isEmpty, sec != "none" { tag(sec, color: .blue) }
                }
                if let spd = router.speed[node.name] {
                    Text(String(format: "%.1f Мбит/с", spd))
                        .font(.caption2.bold())
                        .foregroundStyle(.green)
                }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 6) {
                Text(pingText(node.ping_ms))
                    .font(.caption.bold())
                    .foregroundStyle(pingColor(node.ping_ms))
                HStack(spacing: 8) {
                    if isTesting {
                        ProgressView().controlSize(.small)
                    } else {
                        Button {
                            Task { await router.testSpeed(node.name) }
                        } label: {
                            Image(systemName: "speedometer")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .disabled(router.testingNode != nil)
                    }
                    if isActive {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    } else if router.switchingNode == node.name {
                        ProgressView().controlSize(.small)
                    } else {
                        Button {
                            Task { await router.switchNode(node.name) }
                        } label: {
                            Image(systemName: "arrow.left.arrow.right")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .disabled(router.switchingNode != nil)
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if !isActive && router.switchingNode == nil {
                Task { await router.switchNode(node.name) }
            }
        }
    }

    private func tag(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .semibold))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(color.opacity(0.2), in: Capsule())
            .foregroundStyle(color)
    }

    private func pingText(_ ms: Double?) -> String {
        guard let ms = ms else { return "offline" }
        return "\(Int(ms)) мс"
    }

    private func pingColor(_ ms: Double?) -> Color {
        guard let ms = ms else { return .secondary }
        if ms < 180 { return .green }
        if ms < 300 { return .orange }
        return .red
    }

    // MARK: - Рейтинг DoH

    private var dohCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "globe.europe.africa.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(.cyan)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Рейтинг DoH").font(.headline)
                    Text(dohSubtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if router.isRunningDoh || router.isLoadingDoh {
                    ProgressView()
                } else {
                    Button {
                        Task { await router.loadDoh(run: true) }
                    } label: {
                        Label("Обновить", systemImage: "arrow.clockwise")
                            .font(.caption.bold())
                    }
                    .buttonStyle(.bordered)
                }
            }

            if dohServers.isEmpty {
                Text(router.isLoadingDoh ? "Загружаю..." : "Нет данных — нажми «Обновить»")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 6) {
                    Text("#").font(.caption2).foregroundStyle(.secondary).frame(width: 16, alignment: .leading)
                    Text("Сервер").font(.caption2).foregroundStyle(.secondary)
                    Spacer()
                    Text("сейчас").font(.caption2).foregroundStyle(.secondary).frame(width: 56, alignment: .trailing)
                    Text("средн.").font(.caption2).foregroundStyle(.secondary).frame(width: 50, alignment: .trailing)
                    Text("побед").font(.caption2).foregroundStyle(.secondary).frame(width: 42, alignment: .trailing)
                }
                ForEach(Array(sortedDohServers.enumerated()), id: \.offset) { pair in
                    dohRow(index: pair.offset + 1, server: pair.element)
                    if pair.element.id != sortedDohServers.last?.id {
                        Divider()
                    }
                }
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private var dohServers: [DohRace.Server] {
        router.doh?.servers ?? []
    }

    private var sortedDohServers: [DohRace.Server] {
        dohServers.sorted { a, b in
            let la = a.last_ms ?? 99999
            let lb = b.last_ms ?? 99999
            if la == lb { return (a.name) < (b.name) }
            return la < lb
        }
    }

    private var dohSubtitle: String {
        guard let doh = router.doh else { return "8 серверов OpenClash · замер каждые 30 мин" }
        var parts: [String] = []
        if let winner = doh.last_winner, !winner.isEmpty {
            parts.append("быстрее всех: \(winner)")
        }
        if let winnerMs = doh.last_winner_ms {
            parts.append("\(Int(winnerMs)) мс")
        }
        if let ts = doh.updated_at, ts.count >= 16 {
            parts.append("замер \(String(ts.prefix(16).suffix(11)))")
        }
        return parts.isEmpty ? "Замер каждые 30 минут" : parts.joined(separator: " · ")
    }

    private func dohRow(index: Int, server: DohRace.Server) -> some View {
        HStack(spacing: 6) {
            Text("\(index)")
                .font(.caption.bold())
                .foregroundStyle(.secondary)
                .frame(width: 16, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(server.name)
                    .font(.subheadline)
                    .lineLimit(1)
                if server.ok != true, let note = server.note, !note.isEmpty {
                    Text(note).font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Text(pingText(server.last_ms))
                .font(.caption.bold())
                .foregroundStyle(server.ok == true ? pingColor(server.last_ms) : .secondary)
                .frame(width: 56, alignment: .trailing)
            Text(pingText(server.avg_ms))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 50, alignment: .trailing)
            Text("\(Int(server.wins ?? 0))")
                .font(.caption.bold())
                .foregroundStyle(.cyan)
                .frame(width: 42, alignment: .trailing)
        }
    }

    // MARK: - Форматирование

    private func mb(_ value: Double?) -> String {
        guard let value = value else { return "—" }
        return "\(Int(value)) МБ"
    }

    private func pct(_ value: Double?) -> String {
        guard let value = value else { return "—" }
        return String(format: "%.0f%%", value)
    }

    private func memColor(_ value: Double?) -> Color {
        guard let value = value else { return .secondary }
        if value > 85 { return .red }
        if value > 70 { return .orange }
        return .green
    }

    private func cpuColor(_ value: Double?) -> Color {
        guard let value = value else { return .secondary }
        if value > 80 { return .red }
        if value > 50 { return .orange }
        return .green
    }
}

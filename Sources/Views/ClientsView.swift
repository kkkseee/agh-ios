import SwiftUI

struct ClientsView: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss
    @State private var sheet: StreetSheet?

    /// v5.0.1: экран открыт шторкой из «Сети» — после тапа по устройству
    /// закрываем шторку и уводим в «Журнал → Flint 4» с фильтром. В классическом
    /// интерфейсе те же значения безвредны: там вкладку переключает `client.selectedTab`.
    @AppStorage("v5_tab") private var v5TabRaw = V5Tab.home.rawValue
    /// v5.2.2: журнал фильтрует по ключу устройства, а не по источнику.
    @AppStorage("v5_log_device_id") private var v5LogDeviceRaw = ""

    /// Один лист на два случая: домены клиента с улицы и проверка адресов Cloudflare.
    private enum StreetSheet: Identifiable {
        case client(StreetClient)
        case cfIP

        var id: String {
            switch self {
            case .client(let info): return "client-\(info.id)"
            case .cfIP: return "cf-ip"
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                streetSection

                Section("Онлайн сейчас (\(client.onlineDevices.count))") {
                    if client.onlineDevices.isEmpty {
                        Text("Нет активных устройств или список ещё загружается")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(client.onlineDevices) { dev in
                            let displayName = client.onlineName(for: dev)
                            Button {
                                Haptics.select()
                                client.openLiveLog(forIP: dev.ip, name: displayName)
                                v5LogDeviceRaw = "home|\(dev.ip)"
                                v5TabRaw = V5Tab.log.rawValue
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    Circle()
                                        .fill(Color.green)
                                        .frame(width: 9, height: 9)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(displayName)
                                            .font(.headline)
                                            .foregroundStyle(.primary)
                                        Text("\(dev.ip) • \(dev.mac)")
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .miniPlayerInset()
            .glassListBackground()
            .background(AuroraBackground(accent: Color(red: 0.41, green: 0.76, blue: 0.49)).opacity(0.9))
            .navigationTitle("Устройства")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable {
                await client.refreshOnlineDevices()
                await client.loadStreetClients()
            }
            .task {
                await client.refreshOnlineDevices()
                await client.loadStreetClients()
            }
            .sheet(item: $sheet) { item in
                switch item {
                case .client(let info):
                    StreetClientSheet(info: info)
                        .environmentObject(client)
                        .environmentObject(tools)
                        .environmentObject(theme)
                case .cfIP:
                    CloudflareIPView()
                }
            }
        }
    }

    // MARK: - С улицы (XHTTP / WS)

    @ViewBuilder
    private var streetSection: some View {
        Section {
            Button {
                Haptics.tap()
                sheet = .cfIP
            } label: {
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(Color(red: 0.16, green: 0.60, blue: 0.96).opacity(0.14))
                            .frame(width: 32, height: 32)
                        Image(systemName: "speedometer")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color(red: 0.16, green: 0.60, blue: 0.96))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Проверка Cloudflare IP")
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text("Пинг с iPhone до 4 адресов и копия vless://")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if client.streetClients.isEmpty {
                Text("Нет данных: роутер не отдал список клиентов с улицы")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(client.streetClients) { c in
                    Button {
                        Haptics.select()
                        sheet = .client(c)
                    } label: {
                        HStack(spacing: 12) {
                            Circle()
                                .fill(c.isOnline ? Color.green : Color.secondary.opacity(0.45))
                                .frame(width: 9, height: 9)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(c.name)
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                                Text("\(c.protocolLabel) · порт \(c.port ?? 0) · \(c.domains_count ?? 0) дом. · \(c.requests_count ?? 0) запр.")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Text(c.lastSeenLabel)
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        } header: {
            HStack(spacing: 6) {
                Image(systemName: "antenna.radiowaves.left.and.right")
                Text("С улицы (XHTTP / WS)")
            }
        } footer: {
            Text("iPhone через Cloudflare-туннель: tap — все домены устройства")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Домены клиента с улицы

struct StreetClientSheet: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    let info: StreetClient
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    /// v4.2.4: маршрут домена в один тап прямо из списка «с улицы».
    @State private var routeTarget: RouteDomainTarget?

    private var live: StreetClient {
        client.streetClients.first(where: { $0.id == info.id }) ?? info
    }

    private var rows: [StreetDomain] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return client.streetDomains.filter { d in
            if let email = d.email, !email.isEmpty, email != info.id { return false }
            if q.isEmpty { return true }
            return d.domain.lowercased().contains(q)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        Circle()
                            .fill(live.isOnline ? Color.green : Color.secondary.opacity(0.45))
                            .frame(width: 10, height: 10)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(live.isOnline ? "Онлайн" : "Не в сети")
                                .font(.headline)
                            Text(live.lastSeenLabel)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(live.protocolLabel)
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.blue.opacity(0.15), in: Capsule())
                    }
                    LabeledContent("Вход", value: "\(live.inbound ?? "—") · порт \(live.port ?? 0)")
                    LabeledContent("Запросов", value: "\(live.requests_count ?? 0)")
                    LabeledContent("Доменов", value: "\(live.domains_count ?? 0)")
                    if let ip = live.source_ip, !ip.isEmpty {
                        LabeledContent("IP в сети", value: ip)
                    }
                } header: {
                    Text(info.name)
                }

                Section("Домены (\(rows.count))") {
                    if rows.isEmpty {
                        Text(query.isEmpty ? "Пока нет обращений — включите VPN с улицы" : "Ничего не найдено")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(rows) { d in
                            HStack(spacing: 10) {
                                DomainIconView(domain: d.domain, size: 22)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(d.domain)
                                        .font(.system(size: 14, weight: .medium))
                                        .lineLimit(1)
                                    Text("порт \(d.port ?? "—") · \(d.proto ?? "tcp")")
                                        .font(.system(size: 10.5).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text("\(d.date ?? "") \(d.time ?? "")")
                                    .font(.system(size: 10.5).monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                            .contextMenu {
                                Button {
                                    UIPasteboard.general.string = d.domain
                                    Haptics.success()
                                } label: {
                                    Label("Скопировать домен", systemImage: "doc.on.doc")
                                }
                                Button {
                                    Haptics.select()
                                    routeTarget = RouteDomainTarget(domain: d.domain)
                                } label: {
                                    Label("Маршрут в 1 тап", systemImage: "arrow.triangle.branch")
                                }
                            }
                        }
                    }
                }
            }
            .searchable(text: $query, prompt: "Поиск по домену")
            .navigationTitle("С улицы")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await client.loadStreetClients() }
                    } label: {
                        if client.isLoadingStreet {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(client.isLoadingStreet)
                }
            }
            .refreshable { await client.loadStreetClients() }
            .task { await client.loadStreetClients() }
            .sheet(item: $routeTarget) { item in
                DomainRouteSheet(domain: item.domain)
                    .environmentObject(tools)
                    .environmentObject(theme)
            }
        }
    }
}

import SwiftUI

// MARK: - Иконки устройств

struct DeviceIconItem: Identifiable, Hashable {
    let id: String
    let symbol: String
    let title: String
}

enum DeviceIcons {
    static let all: [DeviceIconItem] = [
        DeviceIconItem(id: "iphone", symbol: "iphone", title: "iPhone"),
        DeviceIconItem(id: "ipad", symbol: "ipad", title: "iPad"),
        DeviceIconItem(id: "mac", symbol: "macbook", title: "Mac"),
        DeviceIconItem(id: "laptop", symbol: "laptopcomputer", title: "Ноутбук"),
        DeviceIconItem(id: "desktop", symbol: "desktopcomputer", title: "ПК"),
        DeviceIconItem(id: "appletv", symbol: "appletv.fill", title: "Apple TV"),
        DeviceIconItem(id: "tv", symbol: "tv", title: "Телевизор"),
        DeviceIconItem(id: "watch", symbol: "applewatch", title: "Часы"),
        DeviceIconItem(id: "speaker", symbol: "homepod.fill", title: "Колонка"),
        DeviceIconItem(id: "camera", symbol: "video.fill", title: "Камера"),
        DeviceIconItem(id: "robot", symbol: "figure.walk.motion", title: "Робот"),
        DeviceIconItem(id: "vacuum", symbol: "circle.hexagongrid.fill", title: "Пылесос"),
        DeviceIconItem(id: "bulb", symbol: "lightbulb.fill", title: "Лампа"),
        DeviceIconItem(id: "router", symbol: "wifi.router.fill", title: "Роутер"),
        DeviceIconItem(id: "console", symbol: "gamecontroller.fill", title: "Консоль"),
        DeviceIconItem(id: "printer", symbol: "printer.fill", title: "Принтер"),
        DeviceIconItem(id: "nas", symbol: "externaldrive.fill", title: "NAS"),
        DeviceIconItem(id: "iot", symbol: "sensor.fill", title: "Умный дом"),
        DeviceIconItem(id: "guest", symbol: "person.2.fill", title: "Гость"),
        DeviceIconItem(id: "shield", symbol: "shield.fill", title: "Защита"),
        DeviceIconItem(id: "question", symbol: "questionmark.circle", title: "Другое")
    ]

    static func symbol(_ id: String) -> String {
        all.first { $0.id == id }?.symbol ?? "questionmark.circle"
    }

    static func title(_ id: String) -> String {
        all.first { $0.id == id }?.title ?? "Другое"
    }
}

// MARK: - Менеджер устройств

struct DeviceManagerView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss
    @State private var selected: RouterDevice?
    @State private var search = ""
    @State private var showPorts = false

    private var accent: Color { theme.accent ?? Color(red: 0.62, green: 0.44, blue: 0.98) }

    private var visible: [RouterDevice] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return tools.devices }
        return tools.devices.filter {
            $0.shownName.lowercased().contains(q) || $0.ip.contains(q)
                || $0.mac.lowercased().contains(q)
                || $0.leaseName.lowercased().contains(q)
                || $0.glName.lowercased().contains(q)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 10) {
                    summary
                    ForEach(visible) { device in
                        deviceRow(device)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                Haptics.tap()
                                selected = device
                            }
                    }
                    if visible.isEmpty {
                        Text("Никого не нашлось")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.top, 30)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 24)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Устройства")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: "Имя, IP или MAC")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Haptics.tap()
                        Task { await tools.loadDevices() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .task {
                if tools.devices.isEmpty { await tools.loadDevices() }
            }
            .sheet(item: $selected) { device in
                DeviceDetailView(device: device)
                    .environmentObject(tools)
                    .environmentObject(theme)
            }
        }
    }

    private var summary: some View {
        HStack(spacing: 8) {
            StatTile(title: "В сети", value: "\(tools.devices.filter { $0.online }.count)",
                     caption: "из \(tools.devices.count)", tint: .green, icon: "wifi")
            StatTile(title: "2.4G", value: "\(tools.deviceCounts["2.4G"] ?? 0)",
                     tint: Color(red: 0.95, green: 0.66, blue: 0.20), icon: "dot.radiowaves.left.and.right")
            StatTile(title: "5G", value: "\(tools.deviceCounts["5G"] ?? 0)",
                     tint: .blue, icon: "dot.radiowaves.left.and.right")
            StatTile(title: "6G", value: "\(tools.deviceCounts["6G"] ?? 0)",
                     tint: .purple, icon: "dot.radiowaves.left.and.right")
        }
    }

    private func deviceRow(_ device: RouterDevice) -> some View {
        HStack(spacing: 11) {
            ZStack {
                Circle().fill(accent.opacity(0.14)).frame(width: 36, height: 36)
                Image(systemName: DeviceIcons.symbol(device.icon))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(device.online ? accent : Color.secondary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(device.shownName)
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(device.ip.isEmpty ? device.mac : device.ip)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                    if !device.band.isEmpty { BandBadge(band: device.band) }
                    if let dbm = device.signalDbm, !device.wired {
                        SignalBars(dbm: dbm)
                    }
                }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 4) {
                HStack(spacing: 5) {
                    QuickToggle(title: "VPN",
                                icon: "shield.lefthalf.filled",
                                on: vpnOn(device),
                                tint: .purple,
                                busy: tools.workingDevice == device.id) {
                        Task { _ = await tools.setDeviceVPN(device, on: !vpnOn(device)) }
                    }
                    QuickToggle(title: "Интернет",
                                icon: device.paused ? "pause.fill" : "wifi",
                                on: !device.paused,
                                tint: .orange,
                                busy: tools.workingDevice == device.id) {
                        Task { _ = await tools.setDeviceInternet(device, on: device.paused) }
                    }
                }
                if let qos = device.qos, let down = qos.down, down > 0 {
                    miniBadge("\(down) Мбит", color: .pink)
                }
                if !device.online {
                    miniBadge("офлайн", color: .secondary)
                }
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .glassCard(corner: 16, tint: device.online ? accent : nil, padding: 0)
    }

    private func vpnOn(_ device: RouterDevice) -> Bool {
        guard let target = device.route?.target, !target.isEmpty else { return false }
        return target != "DIRECT"
    }

    private func miniBadge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .bold, design: .rounded))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.15), in: Capsule())
    }
}

// MARK: - Карточка устройства

struct DeviceDetailView: View {
    let device: RouterDevice
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @EnvironmentObject var client: AGHClient
    @Environment(\.dismiss) private var dismiss

    @State private var name: String = ""
    @State private var icon: String = "question"
    @State private var qosValue: Int = 0
    @State private var pauseCustom = "60"
    @State private var showPauseCustom = false
    @State private var showRouteWarning = false
    @State private var routeTarget = ""

    // родительский контроль
    @State private var aghClient: ParentalClient?
    @State private var services: [BlockedService] = []
    @State private var selectedServices: Set<String> = []
    @State private var safeSearch = false
    @State private var adultBlock = false

    private var accent: Color { theme.accent ?? Color(red: 0.62, green: 0.44, blue: 0.98) }

    private var fresh: RouterDevice {
        tools.devices.first { $0.id == device.id } ?? device
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 12) {
                    header
                    quickTogglesCard
                    identityCard
                    internetCard
                    speedCard
                    routeCard
                    parentalCard
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 28)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle(fresh.shownName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Готово") { dismiss() }
                }
            }
            .task {
                name = fresh.alias
                icon = fresh.icon
                qosValue = fresh.qos?.down ?? 0
                routeTarget = fresh.route?.target ?? ""
                await loadParental()
            }
            .alert("Своё время паузы (минуты)", isPresented: $showPauseCustom) {
                TextField("60", text: $pauseCustom).keyboardType(.numberPad)
                Button("Поставить") {
                    let value = max(1, Int(pauseCustom.trimmingCharacters(in: .whitespaces)) ?? 60)
                    Task { await tools.pause(fresh, minutes: value) }
                }
                Button("Отмена", role: .cancel) {}
            }
            .confirmationDialog("Маршрут устройства", isPresented: $showRouteWarning,
                                titleVisibility: .visible) {
                ForEach(tools.routeTargets) { target in
                    Button(target.name) {
                        Haptics.select()
                        Task { await tools.setRoute(fresh, target: target.name) }
                    }
                }
                Button("Снять правило", role: .destructive) {
                    Task { await tools.setRoute(fresh, target: "") }
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("OpenClash перезапустится (5–15 секунд без VPN). Если не поднимется — правила вернутся сами.")
            }
        }
    }

    private var vpnOn: Bool {
        guard let target = fresh.route?.target, !target.isEmpty else { return false }
        return target != "DIRECT"
    }

    private var quickTogglesCard: some View {
        VStack(spacing: 9) {
            HStack(spacing: 9) {
                toggleTile(title: "VPN",
                           subtitle: vpnOn ? (fresh.route?.target ?? "через группу") : "напрямую",
                           icon: "shield.lefthalf.filled",
                           on: vpnOn, tint: .purple,
                           busy: tools.workingDevice == fresh.id) {
                    Haptics.select()
                    Task { _ = await tools.setDeviceVPN(fresh, on: !vpnOn) }
                }
                toggleTile(title: "Интернет",
                           subtitle: fresh.paused ? "на паузе" : "работает",
                           icon: fresh.paused ? "pause.fill" : "wifi",
                           on: !fresh.paused, tint: .orange,
                           busy: tools.workingDevice == fresh.id) {
                    Haptics.tap()
                    Task { _ = await tools.setDeviceInternet(fresh, on: fresh.paused) }
                }
            }
            Text("VPN включает маршрут через группу OpenClash (перезапуск 5–15 секунд). Интернет — мгновенная пауза всего трафика устройства до нажатия «включить».")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .glassCard(corner: 18, padding: 0)
    }

    private func toggleTile(title: String, subtitle: String, icon: String, on: Bool,
                            tint: Color, busy: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                HStack(spacing: 5) {
                    if busy {
                        ProgressView().scaleEffect(0.6).frame(width: 14, height: 14)
                    } else {
                        Image(systemName: icon)
                            .font(.system(size: 13, weight: .semibold))
                    }
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .foregroundStyle(on ? Color.white : Color.secondary)
                Text(subtitle)
                    .font(.system(size: 9.5))
                    .foregroundStyle(on ? Color.white.opacity(0.85) : Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(on ? tint.opacity(0.85) : Color.primary.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }

    private var header: some View {
        VStack(spacing: 6) {
            Image(systemName: DeviceIcons.symbol(icon))
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(accent)
                .padding(14)
                .background(accent.opacity(0.12), in: Circle())
            Text(fresh.shownName).font(.system(size: 17, weight: .bold))
            HStack(spacing: 6) {
                if !fresh.ip.isEmpty {
                    Text(fresh.ip).font(.system(size: 11, design: .monospaced))
                }
                if !fresh.mac.isEmpty {
                    Text(fresh.mac).font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 6) {
                if !fresh.band.isEmpty { BandBadge(band: fresh.band) }
                Text(fresh.online ? "в сети" : "офлайн")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(fresh.online ? Color.green : Color.secondary)
                Text("· \(fresh.nameSource)")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
    }

    // MARK: Имя и иконка

    private var identityCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            ToolSectionHeader(title: "Имя и иконка", icon: "person.text.rectangle", tint: accent)
            HStack(spacing: 8) {
                Image(systemName: DeviceIcons.symbol(icon))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(accent)
                TextField("Например: iPhone My", text: $name)
                    .font(.system(size: 13))
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(DeviceIcons.all) { item in
                        Button {
                            Haptics.tap()
                            icon = item.id
                        } label: {
                            Image(systemName: item.symbol)
                                .font(.system(size: 14, weight: .semibold))
                                .frame(width: 34, height: 34)
                                .foregroundStyle(icon == item.id ? accent : Color.secondary)
                                .background(icon == item.id ? accent.opacity(0.18) : Color.primary.opacity(0.05),
                                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 1)
            }
            HStack(spacing: 8) {
                Button {
                    Haptics.select()
                    Task { _ = await tools.setAlias(fresh, name: name, icon: icon) }
                } label: {
                    Text("Сохранить")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .foregroundStyle(.white)
                        .background(accent, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(tools.workingDevice != nil)
                if !fresh.alias.isEmpty {
                    Button {
                        Haptics.warning()
                        name = ""
                        icon = "question"
                        Task { _ = await tools.setAlias(fresh, name: "", icon: "question") }
                    } label: {
                        Text("Сбросить")
                            .font(.system(size: 12.5, weight: .semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .glassPill(tint: .red)
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("Своё имя важнее имени GL.iNet и DHCP — оно видно во всех списках приложения.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .glassCard(corner: 18, padding: 0)
    }

    // MARK: Интернет (пауза)

    private var internetCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            ToolSectionHeader(title: "Интернет", icon: "wifi", tint: accent)
            if fresh.paused, let until = fresh.pauseUntil {
                HStack(spacing: 8) {
                    Image(systemName: "pause.circle.fill").foregroundStyle(.orange)
                    Text("Интернет на паузе до \(ToolFormat.dayTime(Date(timeIntervalSince1970: TimeInterval(until))))")
                        .font(.system(size: 12, weight: .medium))
                    Spacer()
                    Button {
                        Haptics.warning()
                        Task { await tools.pause(fresh, minutes: 0) }
                    } label: {
                        Text("Вернуть")
                            .font(.system(size: 11.5, weight: .bold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .foregroundStyle(.orange)
                            .glassPill(tint: .orange, active: true)
                    }
                    .buttonStyle(.plain)
                }
            } else {
                Text("Интернет работает. Пауза режет весь трафик устройства на роутере — и Wi-Fi, и LAN.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 7) {
                ForEach([15, 30, 60, 180], id: \.self) { minutes in
                    HintedButton(title: "Пауза интернета на \(minutes) мин",
                                 explain: "Устройство «\(fresh.shownName)» останется в сети, но весь трафик к интернету будет отброшен на роутере. Через \(minutes) минут всё вернётся само.",
                                 confirmTitle: "Поставить паузу") {
                        Haptics.warning()
                        Task { await tools.pause(fresh, minutes: minutes) }
                    } label: {
                        Text(label(minutes))
                            .font(.system(size: 11.5, weight: .semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity)
                            .glassPill(tint: .orange)
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    pauseCustom = "60"
                    showPauseCustom = true
                } label: {
                    Text("своё")
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .glassPill(tint: .orange)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: .orange, padding: 0)
    }

    private func label(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) мин" : "\(minutes / 60) ч"
    }

    // MARK: Скорость (QoS)

    private var speedCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            ToolSectionHeader(title: "Ограничение скорости", icon: "speedometer", tint: .pink)
            HStack(spacing: 8) {
                ForEach([5, 10, 25, 50, 100], id: \.self) { mbit in
                    Button {
                        Haptics.tap()
                        qosValue = mbit
                    } label: {
                        Text("\(mbit)")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .foregroundStyle(qosValue == mbit ? .pink : Color.secondary)
                            .glassPill(tint: .pink, active: qosValue == mbit)
                    }
                    .buttonStyle(.plain)
                }
            }
            Text(qosValue == 0 ? "Без ограничения" : "Скачивание до \(qosValue) Мбит/с")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(qosValue == 0 ? Color.secondary : Color.pink)
            Text("Шейпер на роутере ограничивает скачивание на это устройство. Отдача не ограничивается — так сеть не ломается.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                HintedButton(title: "Лимит скорости",
                             explain: qosValue == 0
                                ? "Лимит будет снят: устройство снова получит всю полосу."
                                : "На роутере включится шейпер: скачивание на «\(fresh.shownName)» ограничится \(qosValue) Мбит/с. Работает без перезагрузки сети.",
                             confirmTitle: "Применить") {
                    Haptics.select()
                    Task { await tools.setQoS(fresh, mbit: qosValue) }
                } label: {
                    Text(qosValue == 0 ? "Снять лимит" : "Применить \(qosValue) Мбит/с")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .foregroundStyle(.white)
                        .background(Color.pink.opacity(0.85), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                if (fresh.qos?.down ?? 0) > 0 {
                    Text("сейчас \(fresh.qos?.down ?? 0)")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.pink)
                }
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: .pink, padding: 0)
    }

    // MARK: Маршрут (VPN)

    private var routeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            ToolSectionHeader(title: "Маршрут через OpenClash", icon: "arrow.triangle.branch", tint: .purple)
            if let route = fresh.route, let target = route.target, !target.isEmpty {
                InfoRow(name: "Правило", value: target, tint: .purple, mono: true)
            } else {
                Text("Устройство идёт по общим правилам (MATCH → FALLBACK).")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            HintedButton(title: "Маршрут устройства",
                         explain: "Можно закрепить конкретное устройство за группой OpenClash или пустить его напрямую (DIRECT). Правило добавляется первым в custom-rules и применяется только после перезапуска OpenClash — это 5–15 секунд без VPN. При сбое правила возвращаются сами.",
                         confirmTitle: "Выбрать группу") {
                Haptics.tap()
                Task {
                    await tools.loadRouteTargets()
                    showRouteWarning = true
                }
            } label: {
                Text("Выбрать маршрут")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .foregroundStyle(Color.purple)
                    .glassPill(tint: .purple)
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .glassCard(corner: 18, tint: .purple, padding: 0)
    }

    // MARK: Родительский контроль

    private var parentalCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            ToolSectionHeader(title: "Родительский контроль", icon: "figure.and.child.holdinghands", tint: .blue)
            if aghClient == nil {
                Text("В AdGuard Home нет отдельного клиента для этого устройства. Добавьте его в разделе «Устройства» AGH, чтобы включать блокировки и фильтры.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                Toggle(isOn: Binding(
                    get: { adultBlock },
                    set: { adultBlock = $0 }
                )) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Фильтр 18+").font(.system(size: 12.5, weight: .medium))
                        Text("Parental-фильтр AdGuard для этого устройства")
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                }
                .tint(.blue)
                Toggle(isOn: Binding(
                    get: { safeSearch },
                    set: { safeSearch = $0 }
                )) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Безопасный поиск").font(.system(size: 12.5, weight: .medium))
                        Text("Google, YouTube, Bing, DuckDuckGo, Яндекс")
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                }
                .tint(.blue)

                if services.isEmpty {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    Text("Блокировать сервисы")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 6)], spacing: 6) {
                        ForEach(mainServices, id: \.id) { svc in
                            let on = selectedServices.contains(svc.id)
                            Button {
                                Haptics.tap()
                                if on { selectedServices.remove(svc.id) }
                                else { selectedServices.insert(svc.id) }
                            } label: {
                                Text(serviceTitle(svc.id))
                                    .font(.system(size: 11, weight: .semibold))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 7)
                                    .foregroundStyle(on ? Color.blue : Color.secondary)
                                    .glassPill(tint: .blue, active: on)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Button {
                    Haptics.select()
                    Task { await saveParental() }
                } label: {
                    Text("Сохранить в AdGuard Home")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .foregroundStyle(.white)
                        .background(Color.blue.opacity(0.85), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: .blue, padding: 0)
    }

    private var mainServices: [BlockedService] {
        let wanted = ["youtube", "tiktok", "instagram", "facebook", "snapchat",
                      "roblox", "steam", "discord", "twitch", "whatsapp", "telegram",
                      "minecraft", "fortnite", "x"]
        return services.filter { wanted.contains($0.id) }
    }

    private func serviceTitle(_ id: String) -> String {
        let map = ["youtube": "YouTube", "tiktok": "TikTok", "instagram": "Instagram",
                   "facebook": "Facebook", "snapchat": "Snapchat", "roblox": "Roblox",
                   "steam": "Steam", "discord": "Discord", "twitch": "Twitch",
                   "whatsapp": "WhatsApp", "telegram": "Telegram", "minecraft": "Minecraft",
                   "fortnite": "Fortnite", "x": "X (Twitter)"]
        return map[id] ?? id
    }

    private func loadParental() async {
        services = await client.loadBlockedServices()
        let all = await client.loadParentalClients()
        let match = all.first { c in
            c.ids.contains(fresh.ip) || c.ids.contains(fresh.mac)
                || (!fresh.ip.isEmpty && c.name == fresh.leaseName)
        }
        if let match {
            aghClient = match
            selectedServices = match.services
            safeSearch = match.safeSearch
            adultBlock = match.parental
        }
    }

    private func saveParental() async {
        guard var updated = aghClient else { return }
        updated.services = selectedServices
        updated.safeSearch = safeSearch
        updated.parental = adultBlock
        updated.useGlobalServices = false
        let ok = await client.saveParental(updated)
        aghClient = updated
        if ok { Haptics.success() } else { Haptics.error() }
    }
}

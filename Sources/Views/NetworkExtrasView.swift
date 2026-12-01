import SwiftUI

// MARK: - Порты и кабели, MAC адрес WAN, пинг-монитор, здоровье SSD

struct NetworkExtrasView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var macDraft = ""
    @State private var editingMac = false
    @State private var showMacRandom = false
    @State private var showMacReset = false
    @State private var macError: String?

    private var accent: Color { theme.accent ?? Color(red: 0.62, green: 0.44, blue: 0.98) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    cablesCard
                    macCard
                    pingCard
                    ssdCard
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 28)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Порты и диск")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Haptics.tap()
                        Task { await reloadAll() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .task {
                await reloadAll()
            }
            .task(id: "ping") {
                // тихий монитор пинга: раз в 6 секунд, пока экран открыт
                while !Task.isCancelled {
                    await tools.runPingMonitor()
                    try? await Task.sleep(nanoseconds: 6_000_000_000)
                }
            }
            .confirmationDialog("Случайный MAC-адрес WAN?",
                                isPresented: $showMacRandom, titleVisibility: .visible) {
                Button("Поставить случайный") {
                    Haptics.warning()
                    Task { _ = await tools.setMac(random: true) }
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Интернет на роутере кратко переподключится (5–20 секунд). У некоторых провайдеров новый MAC требует новой аренды адреса — если интернет не вернётся, нажмите «Заводской».")
            }
            .confirmationDialog("Вернуть заводской MAC?", isPresented: $showMacReset,
                                titleVisibility: .visible) {
                Button("Вернуть заводской", role: .destructive) {
                    Haptics.warning()
                    Task { _ = await tools.resetMac() }
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Провайдер снова увидит адрес из коробки. Интернет кратко переподключится.")
            }
        }
    }

    private func reloadAll() async {
        await tools.loadSysInfo()
        if tools.pingItems.isEmpty { await tools.runPingMonitor() }
    }

    // MARK: Кабели и порты

    private var cablesCard: some View {
        GlassSection(title: "Кабели и порты", icon: "cable.connector", tint: accent) {
            let ports = tools.cables
            if ports.isEmpty {
                Text("Роутер не отдал состояние портов.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(ports) { port in
                    HStack(spacing: 9) {
                        Image(systemName: port.up ? "cable.connector" : "cable.connector.slash")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(port.up ? Color.green : Color.secondary.opacity(0.55))
                            .frame(width: 18)
                        Text(port.port)
                            .font(.system(size: 12, weight: .medium))
                        Spacer()
                        Text(port.speedText)
                            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(port.up ? accent : Color.secondary)
                        Circle()
                            .fill(port.up ? Color.green : Color.secondary.opacity(0.3))
                            .frame(width: 6, height: 6)
                    }
                    .padding(.vertical, 3)
                }
            }
            Text("Порт считается живым, если есть линк с кабелем и несущая.")
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
        }
    }

    // MARK: MAC WAN

    private var macCard: some View {
        GlassSection(title: "MAC-адрес WAN", icon: "number", tint: .orange) {
            if let info = tools.mac, info.ok == true {
                InfoRow(name: "Интерфейс", value: info.device ?? "—", mono: true)
                InfoRow(name: "Сейчас", value: info.mac ?? "—", tint: .orange, mono: true)
                if let override = info.override, !override.isEmpty {
                    InfoRow(name: "Свой адрес", value: override, mono: true)
                }
                if editingMac {
                    HStack(spacing: 7) {
                        TextField("aa:bb:cc:dd:ee:ff", text: $macDraft)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.asciiCapable)
                            .font(.system(size: 12.5, design: .monospaced))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 7)
                            .background(Color.primary.opacity(0.06),
                                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        Button("Готово") {
                            applyMac()
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                    }
                    if let macError {
                        Text(macError)
                            .font(.system(size: 10))
                            .foregroundStyle(.red)
                    }
                } else {
                    HStack(spacing: 7) {
                        Button {
                            Haptics.tap()
                            macDraft = info.mac ?? ""
                            macError = nil
                            editingMac = true
                        } label: {
                            macButton("Свой адрес", icon: "pencil", tint: .orange)
                        }
                        .buttonStyle(.plain)
                        Button {
                            Haptics.tap()
                            showMacRandom = true
                        } label: {
                            macButton("Случайный", icon: "dice", tint: .blue)
                        }
                        .buttonStyle(.plain)
                        Button {
                            Haptics.tap()
                            showMacReset = true
                        } label: {
                            macButton("Заводской", icon: "arrow.uturn.backward", tint: .gray)
                        }
                        .buttonStyle(.plain)
                    }
                }
                Text("Смена MAC видна провайдеру: интернет кратко переподключится. Все правила, VPN и AdGuard остаются как были.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                if tools.isSwitchingMac {
                    HStack(spacing: 6) {
                        ProgressView().scaleEffect(0.7)
                        Text("Переключаю…")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Text(tools.mac?.error ?? "MAC не прочитан")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func applyMac() {
        let value = macDraft.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let parts = value.split(separator: ":")
        let valid = parts.count == 6 && parts.allSatisfy { p in
            p.count == 2 && Int(p, radix: 16) != nil
        }
        guard valid else {
            macError = "Нужен формат aa:bb:cc:dd:ee:ff"
            Haptics.error()
            return
        }
        macError = nil
        editingMac = false
        Haptics.select()
        Task { _ = await tools.setMac(random: false, value: value) }
    }

    private func macButton(_ title: String, icon: String, tint: Color) -> some View {
        VStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
            Text(title)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.8))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 7)
        .glassPill(tint: tint)
    }

    // MARK: Пинг

    private var pingCard: some View {
        GlassSection(title: "Пинг-монитор", icon: "waveform.path", tint: .green) {
            if tools.pingItems.isEmpty {
                SkeletonRow(height: 32)
            } else {
                ForEach(tools.pingItems) { item in
                    HStack(spacing: 9) {
                        Circle()
                            .fill(color(item.tint))
                            .frame(width: 7, height: 7)
                        Text(item.title.isEmpty ? item.host : item.title)
                            .font(.system(size: 12))
                        Text(item.host)
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.tertiary)
                        Spacer()
                        Text(item.valueText)
                            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(color(item.tint))
                    }
                    .padding(.vertical, 2)
                }
            }
            Text("Обновляется каждые 6 секунд, пока экран открыт.")
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
        }
    }

    private func color(_ name: String) -> Color {
        switch name {
        case "green": return .green
        case "orange": return .orange
        case "red": return .red
        default: return .secondary
        }
    }

    // MARK: SSD

    private var ssdCard: some View {
        GlassSection(title: "Диск SSD", icon: "externaldrive", tint: .indigo) {
            if let ssd = tools.ssd {
                InfoRow(name: "Модель", value: ssd.model ?? "—")
                if let device = ssd.device, !device.isEmpty {
                    InfoRow(name: "Устройство", value: device, mono: true)
                }
                if let total = ssd.totalGb, let free = ssd.freeGb {
                    InfoRow(name: "Объём",
                            value: String(format: "%.0f ГБ · свободно %.0f ГБ", total, free))
                    ProgressView(value: max(0, min(1, (ssd.usedPct ?? 0) / 100)))
                        .tint((ssd.usedPct ?? 0) > 90 ? .red : .indigo)
                }
                if let temp = ssd.tempC, !temp.isEmpty {
                    InfoRow(name: "Температура", value: "\(temp) °C")
                }
                if let health = ssd.health, !health.isEmpty {
                    Text(health)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
            } else {
                SkeletonRow(height: 40)
            }
        }
        .task {
            if tools.ssd == nil { await tools.loadSSD() }
        }
    }
}

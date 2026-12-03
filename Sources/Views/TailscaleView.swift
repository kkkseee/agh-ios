import SwiftUI

// MARK: - Tailscale: узлы сети, одобрение новых устройств и одноразовые ключи

struct TailscaleView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var deleteTarget: TailscaleDevice?
    @State private var showKeyLengths = false
    @State private var authKey: TailscaleAuthKey?

    private var accent: Color { theme.accent ?? Color(red: 0.30, green: 0.55, blue: 0.98) }
    private var devices: [TailscaleDevice] { tools.tailscale?.devices ?? [] }
    private var pending: [TailscaleDevice] { devices.filter { !$0.authorized } }
    private var approved: [TailscaleDevice] { devices.filter { $0.authorized } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    headerCard
                    if !pending.isEmpty { pendingCard }
                    devicesCard
                    addKeyCard
                    adminCard
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 28)
            }
            .refreshable { await tools.loadTailscale() }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Tailscale")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Haptics.tap()
                        Task { await tools.loadTailscale() }
                    } label: {
                        if tools.isLoadingTailscale {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                }
            }
            .task {
                if tools.tailscale == nil { await tools.loadTailscale() }
            }
            .confirmationDialog(
                "Удалить «\(deleteTarget?.name ?? "")» из Tailscale?",
                isPresented: Binding(get: { deleteTarget != nil },
                                     set: { if !$0 { deleteTarget = nil } }),
                titleVisibility: .visible
            ) {
                Button("Удалить устройство", role: .destructive) {
                    guard let device = deleteTarget else { return }
                    deleteTarget = nil
                    Task { await tools.deleteTailscaleDevice(device) }
                }
                Button("Отмена", role: .cancel) { deleteTarget = nil }
            } message: {
                Text("Узел исчезнет из сети и потеряет доступ к роутеру и другим устройствам. Вернуть — только подключив его заново.")
            }
            .confirmationDialog("На сколько создать ключ?", isPresented: $showKeyLengths,
                                titleVisibility: .visible) {
                Button("1 час") { makeKey(seconds: 3600) }
                Button("24 часа") { makeKey(seconds: 86400) }
                Button("7 дней") { makeKey(seconds: 604800) }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Ключ одноразовый: после первого подключения он больше не действует.")
            }
            .sheet(item: $authKey) { key in
                AuthKeySheet(key: key, accent: accent)
                    .presentationDetents([.medium, .large])
            }
        }
    }

    // MARK: шапка со статусом сети

    private var headerCard: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(accent.opacity(0.14)).frame(width: 44, height: 44)
                    Image(systemName: "network")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(accent)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(backendTitle)
                        .font(.system(size: 14, weight: .semibold))
                    HStack(spacing: 5) {
                        PulseDot(color: backendRunning ? .green : .orange, size: 6)
                        Text(countsText)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if !pending.isEmpty {
                    Text("\(pending.count) ждёт")
                        .font(.system(size: 10.5, weight: .bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .foregroundStyle(.white)
                        .background(Color.orange.gradient, in: Capsule())
                }
            }
            if let err = tools.tailscale?.localError ?? tools.tailscale?.error, !err.isEmpty {
                Text(err)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private var backendRunning: Bool {
        (tools.tailscale?.backend ?? "") == "Running"
    }

    private var backendTitle: String {
        if backendRunning { return "Сеть работает" }
        if tools.tailscale?.localOk == false { return "Локальный Tailscale не ответил" }
        return "Сеть не подключена"
    }

    private var countsText: String {
        let total = tools.tailscale?.total ?? devices.count
        let online = tools.tailscale?.online ?? 0
        return "\(online) из \(total) узлов в сети"
    }

    // MARK: ожидают одобрения

    private var pendingCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.shield.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Ожидают одобрения")
                        .font(.system(size: 13.5, weight: .bold))
                    Text("Новые устройства не попадут в сеть, пока их не одобрить.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            ForEach(pending) { device in
                pendingRow(device)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.orange.opacity(0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.45), lineWidth: 1)
                )
        )
    }

    private func pendingRow(_ device: TailscaleDevice) -> some View {
        HStack(spacing: 10) {
            Image(systemName: device.osIcon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.orange)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(device.name)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text([device.ip, device.os].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                Haptics.select()
                Task { await tools.authorizeTailscaleDevice(device) }
            } label: {
                HStack(spacing: 4) {
                    if tools.tailscaleWorking == device.id {
                        ProgressView().controlSize(.mini).tint(.white)
                    } else {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .bold))
                    }
                    Text("Одобрить")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .foregroundStyle(.white)
                .background(Color.orange.gradient,
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(tools.tailscaleWorking != nil)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.07),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: все устройства

    private var devicesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ToolSectionHeader(title: "Устройства", icon: "circle.grid.2x2", tint: accent)
                Spacer()
                Text("\(approved.count)")
                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.12), in: Capsule())
            }
            if let apiError = tools.tailscale?.apiError, !apiError.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "icloud.slash")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Tailscale Cloud не ответил — список из роутера")
                        .font(.system(size: 10.5))
                }
                .foregroundStyle(.orange)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if tools.isLoadingTailscale && devices.isEmpty {
                SkeletonRow(); SkeletonRow(); SkeletonRow()
            } else if approved.isEmpty && pending.isEmpty {
                Text(tools.tailscale?.localOk == false
                     ? "Кроме роутера в сети никого нет."
                     : "Список устройств пуст.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(approved) { device in
                    deviceRow(device)
                }
            }
            if tools.tailscale?.apiOk == false, let peers = tools.tailscale?.peers, !peers.isEmpty {
                Divider().padding(.vertical, 2)
                ForEach(peers) { peer in
                    peerRow(peer)
                }
            }
        }
        .padding(11)
        .glassCard(corner: 20, padding: 0)
    }

    private func deviceRow(_ device: TailscaleDevice) -> some View {
        HStack(spacing: 10) {
            Image(systemName: device.osIcon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(device.online ? accent : Color.secondary)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(device.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    if device.isSelf {
                        Text("этот роутер")
                            .font(.system(size: 8.5, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .foregroundStyle(accent)
                            .background(accent.opacity(0.14), in: Capsule())
                    }
                    if device.updateAvailable {
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.orange)
                    }
                }
                HStack(spacing: 5) {
                    Text(device.ip.isEmpty ? "—" : device.ip)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                    if !device.os.isEmpty {
                        Text("· \(device.os)")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
                if !device.tags.isEmpty {
                    Text(device.tags.joined(separator: " "))
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 3) {
                HStack(spacing: 4) {
                    Circle()
                        .fill(device.online ? Color.green : Color.secondary.opacity(0.4))
                        .frame(width: 6, height: 6)
                    Text(device.online ? "в сети" : "офлайн")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(device.online ? Color.green : Color.secondary)
                }
                if !device.online {
                    Text(device.lastSeenText)
                        .font(.system(size: 9).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            if !device.isSelf {
                Button {
                    Haptics.tap()
                    deleteTarget = device
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.red.opacity(0.75))
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .disabled(tools.tailscaleWorking != nil)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .glassCard(corner: 14, tint: device.online ? accent : nil, padding: 0)
    }

    /// Старый локальный список (когда Cloud API недоступен).
    private func peerRow(_ peer: TailscalePeer) -> some View {
        HStack(spacing: 10) {
            Image(systemName: peer.osIcon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(peer.online ? accent : Color.secondary)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(peer.name)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Text(peer.ip.isEmpty ? "—" : peer.ip)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                    if !peer.os.isEmpty {
                        Text("· \(peer.os)")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 4)
            HStack(spacing: 4) {
                Circle()
                    .fill(peer.online ? Color.green : Color.secondary.opacity(0.4))
                    .frame(width: 6, height: 6)
                Text(peer.online ? "в сети" : "офлайн")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(peer.online ? Color.green : Color.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .glassCard(corner: 14, tint: peer.online ? accent : nil, padding: 0)
    }

    // MARK: добавить устройство по ключу

    private var addKeyCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "Новое устройство", icon: "plus.circle", tint: accent)
            Text("Ключ создаётся здесь, на роутере, и подходит для iPhone, ПК или роутера. Он одноразовый и действует выбранное время.")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            Button {
                Haptics.select()
                showKeyLengths = true
            } label: {
                HStack(spacing: 6) {
                    if tools.isCreatingTailscaleKey {
                        ProgressView().controlSize(.small).tint(.white)
                    } else {
                        Image(systemName: "key.fill")
                    }
                    Text("Добавить устройство (Auth Key)")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .foregroundStyle(.white)
                .background(accent.gradient,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(tools.isCreatingTailscaleKey)
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private func makeKey(seconds: Int) {
        Task {
            if let key = await tools.createTailscaleKey(seconds: seconds) {
                authKey = key
            }
        }
    }

    // MARK: запасная ссылка в админку

    private var adminCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            Button {
                Haptics.select()
                if let url = tools.tailscaleAdminURL { openURL(url) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "safari")
                    Text("Открыть админку Tailscale")
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 10, weight: .bold))
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .foregroundStyle(accent)
                .background(accent.opacity(0.10),
                            in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
            .buttonStyle(.plain)
            Text("Запасной вариант: там же DNS, ACL и настройки ключей.")
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
        }
        .padding(12)
        .glassCard(corner: 18, padding: 0)
    }
}

// MARK: - Карточка с одноразовым ключом

private struct AuthKeySheet: View {
    let key: TailscaleAuthKey
    let accent: Color
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    private var command: String { "sudo tailscale up --auth-key=\(key.key)" }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Image(systemName: "key.horizontal.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(accent)
                            Text("Одноразовый ключ")
                                .font(.system(size: 14, weight: .bold))
                            Spacer()
                        }
                        Text(key.key)
                            .font(.system(size: 12.5, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(Color.secondary.opacity(0.10),
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        HStack(spacing: 6) {
                            Image(systemName: "clock")
                                .font(.system(size: 10))
                            Text("Действует до \(key.expiresText) и только для одного подключения")
                                .font(.system(size: 10.5))
                        }
                        .foregroundStyle(.secondary)
                        Button {
                            UIPasteboard.general.string = key.key
                            Haptics.success()
                            copied = true
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                Text(copied ? "Скопировано" : "Скопировать ключ")
                                    .font(.system(size: 12.5, weight: .semibold))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .foregroundStyle(.white)
                            .background(accent.gradient,
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(13)
                    .glassCard(corner: 18, tint: accent, padding: 0)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Как подключить")
                            .font(.system(size: 12, weight: .semibold))
                        step("1", "iPhone или iPad: откройте Tailscale → «Log in» → «Use an auth key» и вставьте ключ.")
                        step("2", "ПК или роутер (Linux / macOS / Windows): выполните команду")
                        Text(command)
                            .font(.system(size: 10.5, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(9)
                            .background(Color.secondary.opacity(0.10),
                                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        step("3", "Устройство появится на этом экране сразу одобренным — ключ можно закрыть.")
                    }
                    .padding(13)
                    .glassCard(corner: 18, padding: 0)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
            .background(AuroraBackground(accent: accent).opacity(0.85))
            .navigationTitle("Новое устройство")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Готово") { dismiss() }
                }
            }
        }
    }

    private func step(_ number: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Text(number)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 15, height: 15)
                .background(accent.opacity(0.8), in: Circle())
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

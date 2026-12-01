import SwiftUI

// MARK: - Tailscale: узлы сети и одобрение новых устройств

struct TailscaleView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private var accent: Color { theme.accent ?? Color(red: 0.30, green: 0.55, blue: 0.98) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    headerCard
                    peersCard
                    adminCard
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 28)
            }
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
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .task {
                if tools.tailscale == nil { await tools.loadTailscale() }
            }
        }
    }

    private var headerCard: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(accent.opacity(0.14)).frame(width: 44, height: 44)
                    Image(systemName: "network")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(accent)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(tools.tailscale?.backend == "Running" ? "Сеть работает" : "Сеть не подключена")
                        .font(.system(size: 14, weight: .semibold))
                    HStack(spacing: 5) {
                        PulseDot(color: tools.tailscale?.backend == "Running" ? .green : .orange,
                                 size: 6)
                        Text("\(tools.tailscale?.online ?? 0) из \(tools.tailscale?.total ?? 0) узлов в сети")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            if let err = tools.tailscale?.error, !err.isEmpty {
                Text(err)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private var peersCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "Узлы", icon: "desktopcomputer", tint: accent)
            if tools.isLoadingTailscale && (tools.tailscale?.peers ?? []).isEmpty {
                SkeletonRow(); SkeletonRow()
            } else if (tools.tailscale?.peers ?? []).isEmpty {
                Text("Кроме роутера в сети никого нет.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(tools.tailscale?.peers ?? []) { peer in
                    peerRow(peer)
                }
            }
        }
        .padding(11)
        .glassCard(corner: 20, padding: 0)
    }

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
            VStack(alignment: .trailing, spacing: 2) {
                HStack(spacing: 4) {
                    Circle()
                        .fill(peer.online ? Color.green : Color.secondary.opacity(0.4))
                        .frame(width: 6, height: 6)
                    Text(peer.online ? "в сети" : "офлайн")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(peer.online ? Color.green : Color.secondary)
                }
                if peer.exitNode {
                    Text("exit node")
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .foregroundStyle(.purple)
                        .background(Color.purple.opacity(0.14), in: Capsule())
                } else if !peer.online && !peer.lastSeen.isEmpty {
                    Text(peer.lastSeenText)
                        .font(.system(size: 9).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .glassCard(corner: 14, tint: peer.online ? accent : nil, padding: 0)
    }

    private var adminCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Новое устройство появляется здесь только после одобрения в админке Tailscale.")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            Button {
                Haptics.select()
                if let url = tools.tailscaleAdminURL { openURL(url) }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.shield")
                    Text("Одобрить устройства в админке")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .foregroundStyle(.white)
                .background(accent.opacity(0.85),
                            in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }
}

import SwiftUI

struct ClientsView: View {
    @EnvironmentObject var client: AGHClient

    var body: some View {
        NavigationStack {
            List {
                Section("Онлайн сейчас (\(client.onlineDevices.count))") {
                    if client.onlineDevices.isEmpty {
                        Text("Нет активных устройств или список ещё загружается")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(client.onlineDevices) { dev in
                            let displayName = client.deviceName(for: dev.ip) ?? (dev.host.isEmpty ? dev.ip : dev.host)
                            Button {
                                Haptics.select()
                                client.openLiveLog(forIP: dev.ip, name: displayName)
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
            }
            .task {
                await client.refreshOnlineDevices()
            }
        }
    }
}

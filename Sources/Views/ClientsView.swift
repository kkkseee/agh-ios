import SwiftUI

struct ClientsView: View {
    @EnvironmentObject var client: AGHClient

    var body: some View {
        NavigationStack {
            List {
                Section("Сохранённые устройства (\(client.clients?.clients?.count ?? 0))") {
                    ForEach(client.clients?.clients ?? []) { c in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(c.name)
                                .font(.headline)
                            Text(c.ids.joined(separator: " • "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section("Автообнаруженные (\(client.clients?.auto_clients?.count ?? 0))") {
                    ForEach(client.clients?.auto_clients ?? []) { c in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(c.name?.isEmpty == false ? c.name! : c.ip)
                                    .font(.subheadline)
                                Text(c.ip)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(c.source ?? "")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Устройства")
            .refreshable { await client.refreshAll() }
        }
    }
}

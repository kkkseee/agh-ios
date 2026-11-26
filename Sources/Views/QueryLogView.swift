import SwiftUI

struct QueryLogView: View {
    @EnvironmentObject var client: AGHClient
    @State private var searchText = ""
    @State private var onlyBlocked = false

    private var filtered: [QueryLogItem] {
        client.queryLog.filter { item in
            if onlyBlocked && !item.isBlocked { return false }
            if !searchText.isEmpty {
                let q = searchText.lowercased()
                return item.question.name.lowercased().contains(q)
                    || item.displayClient.lowercased().contains(q)
            }
            return true
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Picker("Фильтр", selection: $onlyBlocked) {
                    Text("Все (\(client.queryLog.count))").tag(false)
                    Text("Заблокированные").tag(true)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)

                ForEach(filtered) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Circle()
                                .fill(item.isBlocked ? Color.red : Color.green)
                                .frame(width: 8, height: 8)
                            Text(item.question.name)
                                .font(.subheadline.weight(.medium))
                                .lineLimit(1)
                            Spacer()
                            if let ms = item.elapsedMs, let val = Double(ms) {
                                Text("\(String(format: "%.1f", val)) мс")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        HStack {
                            Text(item.displayClient)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(item.question.type ?? "A")
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.secondary.opacity(0.2), in: Capsule())
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        if item.isBlocked {
                            Button("Разрешить") {
                                Task { await client.toggleBlockDomain(item.question.name, block: false) }
                            }
                            .tint(.green)
                        } else {
                            Button("Блок") {
                                Task { await client.toggleBlockDomain(item.question.name, block: true) }
                            }
                            .tint(.red)
                        }
                    }
                }
            }
            .searchable(text: $searchText, prompt: "Домен или устройство")
            .navigationTitle("Журнал запросов")
            .refreshable { await client.refreshAll() }
        }
    }
}

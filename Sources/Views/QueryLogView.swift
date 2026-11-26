import SwiftUI

struct QueryLogView: View {
    @EnvironmentObject var client: AGHClient
    @State private var searchText = ""
    @State private var onlyBlocked = false
    @State private var isLive = true
    @State private var selectedItem: QueryLogItem?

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
                    Button {
                        selectedItem = item
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Circle()
                                    .fill(item.isBlocked ? Color.red : Color.green)
                                    .frame(width: 8, height: 8)
                                Text(item.question.name)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer()
                                if let ms = item.elapsedMs, let val = Double(ms) {
                                    Text("\(String(format: "%.1f", val)) мс")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            HStack(spacing: 6) {
                                if !item.formattedTime.isEmpty {
                                    Text(item.formattedTime)
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    Text("·")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }
                                Text(item.displayClient)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(item.question.type ?? "A")
                                    .font(.caption2)
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.secondary.opacity(0.2), in: Capsule())
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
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
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        isLive.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(isLive ? Color.green : Color.secondary)
                                .frame(width: 8, height: 8)
                            Text(isLive ? "Live" : "Пауза")
                                .font(.caption.weight(.semibold))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            (isLive ? Color.green : Color.secondary).opacity(0.16),
                            in: Capsule()
                        )
                    }
                    .tint(isLive ? .green : .secondary)
                }
            }
            .refreshable { await client.refreshQueryLogOnly() }
            .task(id: isLive) {
                guard isLive else { return }
                while !Task.isCancelled {
                    await client.refreshQueryLogOnly()
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
            }
            .sheet(item: $selectedItem) { item in
                QueryDetailSheet(item: item)
                    .environmentObject(client)
            }
        }
    }
}

private struct QueryDetailSheet: View {
    @EnvironmentObject var client: AGHClient
    @Environment(\.dismiss) private var dismiss
    let item: QueryLogItem
    @State private var isUpdating = false

    var body: some View {
        NavigationStack {
            List {
                Section("Домен") {
                    HStack {
                        Text(item.question.name)
                            .font(.body.weight(.semibold))
                            .textSelection(.enabled)
                        Spacer()
                        Button {
                            UIPasteboard.general.string = item.question.name
                        } label: {
                            Image(systemName: "doc.on.doc")
                        }
                    }
                    LabeledContent("Статус") {
                        Label(
                            item.isBlocked ? "Заблокирован" : "Разрешён",
                            systemImage: item.isBlocked ? "xmark.shield.fill" : "checkmark.shield.fill"
                        )
                        .foregroundStyle(item.isBlocked ? .red : .green)
                    }
                    LabeledContent("Причина", value: item.reason)
                }

                Section("Детали запроса") {
                    if !item.formattedTime.isEmpty {
                        LabeledContent("Время", value: item.formattedTime)
                    }
                    LabeledContent("Устройство", value: item.displayClient)
                    if item.displayClient != item.client {
                        LabeledContent("IP клиента", value: item.client)
                    }
                    LabeledContent("Тип", value: item.question.type ?? "A")
                    if let status = item.status, !status.isEmpty {
                        LabeledContent("Ответ DNS", value: status)
                    }
                    if let ms = item.elapsedMs, let val = Double(ms) {
                        LabeledContent("Время ответа", value: "\(String(format: "%.2f", val)) мс")
                    }
                    if let cached = item.cached {
                        LabeledContent("Из кэша", value: cached ? "Да" : "Нет")
                    }
                    if let upstream = item.upstream, !upstream.isEmpty {
                        LabeledContent("Upstream", value: upstream)
                    }
                }

                if let rules = item.rules, !rules.isEmpty {
                    Section("Сработавшие правила") {
                        ForEach(Array(rules.enumerated()), id: \.offset) { _, r in
                            Text(r.text ?? "—")
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                        }
                    }
                }

                Section {
                    Button(role: item.isBlocked ? nil : .destructive) {
                        isUpdating = true
                        Task {
                            await client.toggleBlockDomain(item.question.name, block: !item.isBlocked)
                            isUpdating = false
                            dismiss()
                        }
                    } label: {
                        HStack {
                            Spacer()
                            if isUpdating {
                                ProgressView()
                            } else {
                                Label(
                                    item.isBlocked ? "Разблокировать домен" : "Заблокировать домен",
                                    systemImage: item.isBlocked ? "checkmark.circle.fill" : "hand.raised.fill"
                                )
                                .font(.headline)
                            }
                            Spacer()
                        }
                    }
                    .tint(item.isBlocked ? .green : .red)
                    .disabled(isUpdating)
                }
            }
            .navigationTitle("Детали запроса")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }
    }
}

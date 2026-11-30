import SwiftUI

struct QueryLogView: View {
    @EnvironmentObject var client: AGHClient
    @State private var searchText = ""
    @State private var onlyBlocked = false
    @State private var isLive = true
    @State private var selectedItem: QueryLogItem?

    private var filtered: [QueryLogItem] {
        client.queryLog.filter { item in
            if let ipFilter = client.logClientFilterIP, !ipFilter.isEmpty {
                let nameFilter = client.logClientFilterName ?? ""
                if item.client != ipFilter && (nameFilter.isEmpty || item.displayClient != nameFilter) {
                    return false
                }
            }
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
                if let ipFilter = client.logClientFilterIP {
                    HStack(spacing: 8) {
                        Image(systemName: "desktopcomputer")
                            .foregroundStyle(.green)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(client.logClientFilterName ?? ipFilter)
                                .font(.subheadline.weight(.semibold))
                            Text("Живой журнал устройства · \(ipFilter)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Все") {
                            client.clearLogClientFilter()
                        }
                        .font(.caption.bold())
                        .buttonStyle(.bordered)
                    }
                    .listRowBackground(Color.green.opacity(0.12))
                }

                Picker("Фильтр", selection: $onlyBlocked) {
                    Text("Все (\(filtered.count))").tag(false)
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
                                DomainIconView(domain: item.question.name, size: 20)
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
                                if !item.formattedStamp.isEmpty {
                                    Text(item.formattedStamp)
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
                    .onAppear {
                        if item.id == filtered.last?.id {
                            Task { await client.loadMoreQueryLog() }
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
                if client.isLoadingMoreLog {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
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
                Section("Запрос") {
                    if !item.formattedTimeWithMs.isEmpty {
                        LabeledContent("Время", value: item.formattedTimeWithMs)
                    }
                    if !item.formattedDate.isEmpty {
                        LabeledContent("Дата", value: item.formattedDate)
                    }
                    LabeledContent("Статус") {
                        Text(item.isBlocked ? "Заблокировано" : "Разрешено")
                            .fontWeight(.semibold)
                            .foregroundStyle(item.isBlocked ? .red : .green)
                    }
                    HStack {
                        Text("Домен")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(item.question.name)
                            .font(.subheadline.weight(.semibold))
                            .multilineTextAlignment(.trailing)
                            .textSelection(.enabled)
                        Button {
                            UIPasteboard.general.string = item.question.name
                        } label: {
                            Image(systemName: "doc.on.doc")
                        }
                        .buttonStyle(.borderless)
                    }
                    LabeledContent("Тип", value: item.question.type ?? "A")
                    LabeledContent("Протокол", value: item.protocolLabel)
                }

                if let tracker = TrackerLookup.find(item.question.name) {
                    Section("Известный трекер") {
                        LabeledContent("Имя", value: tracker.name)
                        LabeledContent("Категория", value: tracker.category)
                        LabeledContent("Источник трекинга", value: tracker.source)
                    }
                }

                Section("Детали ответа") {
                    if let ms = item.elapsedMs, let val = Double(ms) {
                        LabeledContent("Затрачено", value: "\(String(format: "%.2f", val)) мс")
                    }
                    if let rules = item.rules, !rules.isEmpty {
                        ForEach(Array(rules.enumerated()), id: \.offset) { _, r in
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Правило")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(r.text ?? "—")
                                    .font(.caption.monospaced())
                                    .textSelection(.enabled)
                                if let listName = client.filterName(for: r.filter_list_id) {
                                    Text(listName)
                                        .font(.caption.italic())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    if let answers = item.answer, !answers.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Ответ")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            ForEach(Array(answers.enumerated()), id: \.offset) { _, a in
                                let t = a.type ?? "A"
                                let v = a.value ?? ""
                                let ttlStr = a.ttl != nil ? " (ttl=\(a.ttl!))" : ""
                                Text("\(t): \(v)\(ttlStr)")
                                    .font(.caption.monospaced())
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    if let status = item.status, !status.isEmpty {
                        LabeledContent("Код ответа", value: status)
                    }
                    LabeledContent("Причина", value: item.reason)
                    if let cached = item.cached {
                        LabeledContent("Из кэша", value: cached ? "Да" : "Нет")
                    }
                    if let upstream = item.upstream, !upstream.isEmpty {
                        LabeledContent("Upstream", value: upstream)
                    }
                }

                Section("Информация о клиенте") {
                    LabeledContent("IP-адрес", value: item.client)
                    if item.displayClient != item.client {
                        LabeledContent("Имя", value: item.displayClient)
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
                                    item.isBlocked ? "Разблокировать" : "Заблокировать",
                                    systemImage: item.isBlocked ? "checkmark.circle.fill" : "hand.raised.fill"
                                )
                                .font(.headline)
                            }
                            Spacer()
                        }
                    }
                    .tint(item.isBlocked ? .green : .red)
                    .disabled(isUpdating)

                    Button {
                        isUpdating = true
                        Task {
                            await client.toggleBlockDomain(
                                item.question.name,
                                block: !item.isBlocked,
                                clientIP: item.client
                            )
                            isUpdating = false
                            dismiss()
                        }
                    } label: {
                        HStack {
                            Spacer()
                            Text(
                                item.isBlocked
                                    ? "Разблокировать только для этого клиента"
                                    : "Заблокировать только для этого клиента"
                            )
                            .font(.subheadline.weight(.medium))
                            Spacer()
                        }
                    }
                    .tint(.primary)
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

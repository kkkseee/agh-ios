import SwiftUI

struct NextDNSLogView: View {
    @EnvironmentObject var nextdns: NextDNSClient
    @State private var selected: NextDNSLogItem?

    var body: some View {
        NavigationStack {
            List {
                filtersRow

                if nextdns.logs.isEmpty && !nextdns.isLoadingLogs {
                    Text(nextdns.lastError ?? "Записей нет. Проверь, что в профиле включён журнал запросов.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                }

                ForEach(nextdns.logs) { item in
                    Button {
                        selected = item
                    } label: {
                        logRow(item)
                    }
                    .buttonStyle(.plain)
                    .onAppear {
                        if item.id == nextdns.logs.last?.id {
                            Task { await nextdns.loadMoreLogs() }
                        }
                    }
                }

                if nextdns.isLoadingLogs {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .searchable(text: $nextdns.logSearch, prompt: "Поиск по домену")
            .onSubmit(of: .search) {
                Task { await nextdns.resetAndLoadLogs() }
            }
            .navigationTitle("Журнал NextDNS")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Toggle("Показывать все DNS-запросы", isOn: Binding(
                            get: { nextdns.logRaw },
                            set: { v in
                                nextdns.logRaw = v
                                Task { await nextdns.resetAndLoadLogs() }
                            }
                        ))
                        if nextdns.logDevice != nil {
                            Button("Сбросить фильтр устройства") {
                                nextdns.logDevice = nil
                                Task { await nextdns.resetAndLoadLogs() }
                            }
                        }
                        if !nextdns.devices.isEmpty {
                            Divider()
                            Section("Устройство") {
                                ForEach(nextdns.devices) { d in
                                    Button(d.displayName) {
                                        nextdns.logDevice = d.id
                                        Task { await nextdns.resetAndLoadLogs() }
                                    }
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await nextdns.resetAndLoadLogs() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .sheet(item: $selected) { item in
                NextDNSDomainDetailView(item: item)
                    .environmentObject(nextdns)
            }
        }
    }

    private var filtersRow: some View {
        VStack(spacing: 8) {
            Picker("Статус", selection: Binding(
                get: { nextdns.logFilter },
                set: { v in
                    nextdns.logFilter = v
                    Task { await nextdns.resetAndLoadLogs() }
                }
            )) {
                ForEach(NextDNSLogFilter.allCases) { f in
                    Text(f.title).tag(f)
                }
            }
            .pickerStyle(.segmented)

            HStack(spacing: 6) {
                if let deviceID = nextdns.logDevice {
                    let name = nextdns.devices.first { $0.id == deviceID }?.displayName ?? deviceID
                    Label(name, systemImage: "desktopcomputer")
                        .font(.caption2)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.blue.opacity(0.18), in: Capsule())
                }
                if nextdns.logRaw {
                    Text("raw").font(.caption2)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.orange.opacity(0.18), in: Capsule())
                }
                Spacer()
                Text("\(nextdns.logs.count)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .listRowBackground(Color.clear)
    }

    private func logRow(_ item: NextDNSLogItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Circle()
                    .fill(color(for: item.status))
                    .frame(width: 8, height: 8)
                Text(item.domain)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
                Text(item.formattedTime)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                if let device = item.displayDevice {
                    Text(device)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text("·")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                Text(item.protocolName ?? "DNS")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                if item.isBlocked {
                    Text(item.statusTitle)
                        .font(.caption2.bold())
                        .foregroundStyle(.red)
                } else if item.status == "allowed" {
                    Text(item.statusTitle)
                        .font(.caption2.bold())
                        .foregroundStyle(.green)
                }
            }
            if let reason = item.reasonNames.first, item.isBlocked {
                Text(reason)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
    }

    private func color(for status: String) -> Color {
        switch status {
        case "blocked": return .red
        case "allowed": return .green
        case "error": return .orange
        default: return .gray
        }
    }
}

// MARK: - Карточка домена

struct NextDNSDomainDetailView: View {
    let item: NextDNSLogItem
    @EnvironmentObject var nextdns: NextDNSClient
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var message: String?
    @State private var messageIsError = false

    var body: some View {
        NavigationStack {
            List {
                Section("Домен") {
                    detailRow("Домен", item.domain)
                    if let root = item.root, !root.isEmpty, root != item.domain {
                        detailRow("Корень", root)
                    }
                    if let tracker = item.tracker, !tracker.isEmpty {
                        detailRow("Трекер", tracker)
                    }
                    detailRow("Статус", item.statusTitle)
                    detailRow("Время", item.formattedDateTime)
                    if let p = item.protocolName, !p.isEmpty {
                        detailRow("Протокол", p)
                    }
                    if let ip = item.clientIp, !ip.isEmpty {
                        detailRow("IP клиента", ip)
                    }
                    if let device = item.displayDevice {
                        detailRow("Устройство", device)
                    }
                }

                if !item.reasonNames.isEmpty {
                    Section("Причины") {
                        ForEach(item.reasonNames, id: \.self) { name in
                            Text(name).font(.footnote)
                        }
                    }
                }

                Section {
                    if nextdns.isDenied(item.domain) {
                        Button(role: .destructive) {
                            perform { await nextdns.remove(item.domain, from: .denylist) }
                        } label: {
                            Label("Убрать из чёрного списка", systemImage: "minus.circle")
                        }
                    } else {
                        Button {
                            perform { await nextdns.add(item.domain, to: .denylist) }
                        } label: {
                            Label("Заблокировать домен", systemImage: "hand.raised.fill")
                        }
                        .tint(.red)
                    }

                    if let root = item.root, !root.isEmpty, root != item.domain {
                        if nextdns.isDenied(root) {
                            Button(role: .destructive) {
                                perform { await nextdns.remove(root, from: .denylist) }
                            } label: {
                                Label("Убрать \(root) из чёрного списка", systemImage: "minus.circle")
                            }
                        } else {
                            Button {
                                perform { await nextdns.add(root, to: .denylist) }
                            } label: {
                                Label("Заблокировать корень \(root)", systemImage: "hand.raised.fill")
                            }
                            .tint(.red)
                        }
                    }

                    if nextdns.isAllowed(item.domain) {
                        Button(role: .destructive) {
                            perform { await nextdns.remove(item.domain, from: .allowlist) }
                        } label: {
                            Label("Убрать из белого списка", systemImage: "minus.circle")
                        }
                    } else {
                        Button {
                            perform { await nextdns.add(item.domain, to: .allowlist) }
                        } label: {
                            Label("Разрешить домен", systemImage: "checkmark.shield")
                        }
                        .tint(.green)
                    }

                    if busy {
                        HStack {
                            ProgressView()
                            Text("Применяю...").font(.footnote).foregroundStyle(.secondary)
                        }
                    }

                    if let message = message {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(messageIsError ? .red : .green)
                    }
                } header: {
                    Text("Действия")
                } footer: {
                    Text("Заблокированный домен попадёт в Denylist профиля NextDNS, разрешённый — в Allowlist. Правила действуют на все поддомены.")
                }
            }
            .navigationTitle("Запрос")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Готово") { dismiss() }
                }
            }
        }
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.caption.monospaced())
                .multilineTextAlignment(.trailing)
        }
    }

    private func perform(_ action: @escaping () async -> String?) {
        busy = true
        message = nil
        Task {
            let err = await action()
            busy = false
            if let err = err {
                message = err
                messageIsError = true
            } else {
                message = "Готово — списки профиля обновлены"
                messageIsError = false
            }
        }
    }
}

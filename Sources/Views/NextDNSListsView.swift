import SwiftUI

struct NextDNSListsView: View {
    @EnvironmentObject var nextdns: NextDNSClient
    @EnvironmentObject var theme: ThemeSettings
    @State private var kind: NextDNSListKind = .denylist
    @State private var newDomain = ""
    @State private var busy = false
    @State private var message: String?
    @State private var messageIsError = false
    @State private var pendingDelete: (kind: NextDNSListKind, domain: String)?
    @State private var showImport = false
    @State private var showBuiltin = false
    @State private var checkInput = ""
    @State private var checkSummary: String?
    @State private var checkBlocked = false
    @State private var checking = false

    private var entries: [NextDNSListEntry] {
        kind == .denylist ? nextdns.denylist : nextdns.allowlist
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Список", selection: $kind) {
                        ForEach(NextDNSListKind.allCases) { k in
                            Text("\(k.title) (\(count(for: k)))").tag(k)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                }

                Section {
                    HStack {
                        TextField("example.com", text: $newDomain)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                        Button {
                            addEntry()
                        } label: {
                            if busy {
                                ProgressView()
                            } else {
                                Image(systemName: "plus.circle.fill")
                            }
                        }
                        .disabled(busy || nextdns.normalizeDomain(newDomain).isEmpty)
                    }
                    if let message = message {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(messageIsError ? .red : .green)
                    }
                } header: {
                    Text(kind == .denylist ? "Добавить в чёрный список" : "Добавить в белый список")
                } footer: {
                    Text("Правила действуют на домен и все поддомены. Домены вводятся латиницей (Punycode), без точек и звёздочек в начале.")
                }

                Section {
                    if entries.isEmpty {
                        Text(kind == .denylist ? "Чёрный список пуст" : "Белый список пуст")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(entries) { entry in
                            HStack(spacing: 8) {
                                DomainIconView(domain: entry.id, size: 20)
                                Image(systemName: kind == .denylist ? "hand.raised.fill" : "checkmark.shield.fill")
                                    .font(.caption)
                                    .foregroundStyle(kind == .denylist ? .red : .green)
                                Text(entry.id)
                                    .font(.subheadline.monospaced())
                                Spacer()
                                if entry.active == false {
                                    Text("выкл")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    pendingDelete = (kind, entry.id)
                                } label: {
                                    Label("Удалить", systemImage: "trash")
                                }
                            }
                        }
                    }
                } header: {
                    Text("Записи: \(entries.count)")
                }

                Section {
                    TextField("example.com", text: $checkInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .font(.system(size: 13, design: .monospaced))
                    Button {
                        Haptics.select()
                        runCheck()
                    } label: {
                        if checking {
                            ProgressView()
                        } else {
                            Label("Проверить по профилю NextDNS", systemImage: "magnifyingglass")
                        }
                    }
                    .disabled(checking)
                    if let checkSummary {
                        Text(checkSummary)
                            .font(.caption)
                            .foregroundStyle(checkBlocked ? .red : .secondary)
                    }
                } header: {
                    Text("Проверить домен")
                } footer: {
                    Text("Смотрю последние 100 записей журнала по этому домену: заблокирован ли, каким правилом, и есть ли он в твоих списках.")
                        .font(.caption2)
                }

                Section {
                    Button {
                        Haptics.tap()
                        showBuiltin = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "sparkles")
                                .foregroundStyle(.purple)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Умные дополнения (нет в My🩷)")
                                Text("Встроенные списки NextDNS и телеметрия Apple/LG/Windows/Xiaomi")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    Button {
                        Haptics.tap()
                        showImport = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "square.and.arrow.down.on.square")
                                .foregroundStyle(.blue)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Импорт списка из GitHub")
                                Text("Готовые блоклисты AdAway, StevenBlack и свои")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    Button {
                        Task {
                            await nextdns.loadLists()
                        }
                    } label: {
                        Label("Обновить списки", systemImage: "arrow.clockwise")
                    }
                }
            }
            .sheet(isPresented: $showImport) {
                NextDNSImportView()
                    .environmentObject(nextdns)
            }
            .sheet(isPresented: $showBuiltin) {
                NextDNSBuiltinListsView()
                    .environmentObject(nextdns)
                    .environmentObject(theme)
            }
            .miniPlayerInset()
            .navigationTitle("Списки NextDNS")
            .refreshable { await nextdns.loadLists() }
            .task {
                if nextdns.denylist.isEmpty && nextdns.allowlist.isEmpty {
                    await nextdns.loadLists()
                }
            }
            .alert("Удалить запись?", isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            )) {
                Button("Удалить", role: .destructive) {
                    if let pending = pendingDelete {
                        removeEntry(pending.kind, pending.domain)
                    }
                }
                Button("Отмена", role: .cancel) { pendingDelete = nil }
            } message: {
                Text(pendingDelete?.domain ?? "")
            }
        }
    }

    private func runCheck() {
        let input = checkInput
        guard input.contains(".") else {
            checkSummary = "Нужен домен вида example.com"
            checkBlocked = false
            return
        }
        checking = true
        checkSummary = nil
        Task {
            let result = await nextdns.checkDomain(input)
            checking = false
            guard let result else {
                checkSummary = "Не удалось проверить — нет профиля или сети"
                checkBlocked = false
                return
            }
            checkBlocked = result.blocked > 0
            var parts: [String] = []
            if result.inDenylist { parts.append("в твоём чёрном списке") }
            if result.inAllowlist { parts.append("в белом списке") }
            if result.total == 0 {
                parts.append("в последних 100 записях журнала его нет")
            } else {
                parts.append("в журнале \(result.total) записей: заблокировано \(result.blocked), разрешено \(result.allowed)")
                if let reason = result.reasons.first {
                    parts.append("причина: \(reason)")
                }
            }
            checkSummary = parts.joined(separator: " · ")
        }
    }

    private func count(for kind: NextDNSListKind) -> Int {
        kind == .denylist ? nextdns.denylist.count : nextdns.allowlist.count
    }

    private func addEntry() {
        let domain = nextdns.normalizeDomain(newDomain)
        guard !domain.isEmpty else { return }
        busy = true
        message = nil
        Task {
            let err = await nextdns.add(domain, to: kind)
            busy = false
            if let err = err {
                message = err
                messageIsError = true
            } else {
                message = "Добавлено: \(domain)"
                messageIsError = false
                newDomain = ""
            }
        }
    }

    private func removeEntry(_ kind: NextDNSListKind, _ domain: String) {
        pendingDelete = nil
        busy = true
        message = nil
        Task {
            let err = await nextdns.remove(domain, from: kind)
            busy = false
            if let err = err {
                message = err
                messageIsError = true
            } else {
                message = "Удалено: \(domain)"
                messageIsError = false
            }
        }
    }
}

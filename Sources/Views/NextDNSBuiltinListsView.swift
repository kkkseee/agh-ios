import SwiftUI

// MARK: - Встроенные списки NextDNS, телеметрия и наш компактный доп-список

struct NextDNSBuiltinListsView: View {
    @EnvironmentObject var nextdns: NextDNSClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var busy: String?
    @State private var message: String?
    @State private var importing = false
    @State private var progress: Double = 0

    private var accent: Color { theme.accent ?? Color(red: 0.30, green: 0.60, blue: 0.98) }

    private let smartURL = "https://raw.githubusercontent.com/kkkseee/agh-ios/main/blocklist/extra_nextdns_native.txt"

    private struct BuiltinRow: Identifiable {
        let id: String
        let title: String
        let note: String
        let entries: Int?
        let updated: String?
    }

    /// Строка каталога: наши подобранные id плюс всё, что уже включено в профиле.
    private var rows: [BuiltinRow] {
        let enabled = nextdns.privacy?.blocklists ?? []
        let catalog = nextdns.blocklistCatalog.isEmpty ? enabled : nextdns.blocklistCatalog
        var out: [BuiltinRow] = []
        var seen = Set<String>()
        for item in catalog {
            guard !seen.contains(item.id) else { continue }
            seen.insert(item.id)
            let note = NextDNSCatalog.presets.first { $0.id == item.id }?.note
                ?? item.description
                ?? "Встроенный список NextDNS"
            out.append(BuiltinRow(id: item.id,
                                  title: item.title.isEmpty ? prettyName(item.id) : item.title,
                                  note: note,
                                  entries: item.entries,
                                  updated: item.updatedOn))
        }
        for live in enabled where !seen.contains(live.id) {
            out.append(BuiltinRow(id: live.id,
                                  title: live.title,
                                  note: live.description ?? "Встроенный список NextDNS",
                                  entries: live.entries,
                                  updated: live.updatedOn))
        }
        // Наши подсказки (HaGeZi, OISD и т.п.) — наверх среди выключенных.
        let hintOrder = Dictionary(uniqueKeysWithValues:
            NextDNSCatalog.presets.enumerated().map { ($1.id, $0) })
        return out.sorted { lhs, rhs in
            let l = nextdns.enabledBlocklists.contains(lhs.id)
            let r = nextdns.enabledBlocklists.contains(rhs.id)
            if l != r { return l && !r }
            let lh = hintOrder[lhs.id] ?? Int.max
            let rh = hintOrder[rhs.id] ?? Int.max
            if lh != rh { return lh < rh }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        Haptics.select()
                        importSmart()
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "sparkles")
                                .foregroundStyle(.purple)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(importing ? "Импортирую… \(Int(progress * 100))%" : "Импортировать телеметрию Apple/LG/Windows/Xiaomi")
                                    .font(.subheadline.weight(.semibold))
                                Text("1 384 домена · компактно для denylist NextDNS · без EXCLUSIONS")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .disabled(importing)
                    if importing {
                        ProgressView(value: progress)
                    }
                    if let message {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(message.hasPrefix("Готово") ? .green : .orange)
                    }
                } header: {
                    Text("Умный доп-список")
                } footer: {
                    Text("Собран из HaGeZi Native и вычтены EXCLUSIONS AdblockMuse. NextDNS не знает My🩷, поэтому здесь телеметрия закрывается отдельным компактным списком.")
                        .font(.caption2)
                }

                Section {
                    ForEach(NextDNSCatalog.natives, id: \.self) { id in
                        Toggle(isOn: Binding(
                            get: { nextdns.enabledNatives.contains(id) },
                            set: { value in toggleNative(id, value: value) }
                        )) {
                            HStack(spacing: 8) {
                                Text(nativeTitle(id))
                                    .font(.subheadline)
                                if nextdns.enabledNatives.contains(id) {
                                    Text("вкл")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(.green)
                                }
                            }
                        }
                        .tint(accent)
                    }
                } header: {
                    Text("Native Tracking Protection")
                } footer: {
                    Text("NextDNS вырезает телеметрию устройств на уровне CNAME. Все восемь включаются и выключаются одним тапом.")
                        .font(.caption2)
                }

                Section {
                    ForEach(rows, id: \.id) { row in
                        blockRow(row)
                    }
                } header: {
                    Text("Встроенные блоклисты NextDNS \(nextdns.enabledBlocklists.count) из \(nextdns.blocklistCatalog.isEmpty ? nextdns.enabledBlocklists.count : nextdns.blocklistCatalog.count)")
                } footer: {
                    Text("Сверху — уже включённые в профиле, ниже — чего в нём нет. Цифра — домены в списке, дата — когда NextDNS его обновил.")
                        .font(.caption2)
                }
            }
            .navigationTitle("Списки NextDNS")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Закрыть") { dismiss() } }
            }
            .task {
                if nextdns.privacy == nil { await nextdns.loadPrivacy() }
            }
        }
    }

    private func blockRow(_ row: BuiltinRow) -> some View {
        let on = nextdns.enabledBlocklists.contains(row.id)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(row.title)
                    .font(.subheadline.weight(on ? .semibold : .regular))
                Spacer()
                Toggle("", isOn: Binding(
                    get: { on },
                    set: { value in toggleBlocklist(row.id, title: row.title, value: value) }
                ))
                .labelsHidden()
                .tint(accent)
                .disabled(busy != nil)
            }
            HStack(spacing: 6) {
                if let entries = row.entries {
                    Text("\(SmartFormat.number(entries)) доменов")
                        .monospacedDigit()
                }
                if let updated = SmartFormat.shortDate(row.updated) {
                    Text("· \(updated)")
                }
                Spacer()
                if on {
                    Text("включён")
                        .foregroundStyle(.green)
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            Text(row.note)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(2)
        }
        .padding(.vertical, 2)
    }

    private func toggleBlocklist(_ id: String, title: String, value: Bool) {
        Haptics.tap()
        busy = id
        message = nil
        Task {
            let error = value ? await nextdns.addBlocklist(id) : await nextdns.removeBlocklist(id)
            busy = nil
            if let error {
                message = "\(value ? "Не включилось" : "Не выключилось"): \(error)"
            } else {
                message = value ? "Включён: \(title)" : "Выключен: \(title)"
            }
        }
    }

    private func toggleNative(_ id: String, value: Bool) {
        Haptics.tap()
        busy = id
        message = nil
        Task {
            let error = value ? await nextdns.addNative(id) : await nextdns.removeNative(id)
            busy = nil
            if let error {
                message = "Не переключилось: \(error)"
            }
        }
    }

    private func importSmart() {
        importing = true
        progress = 0
        message = nil
        Task {
            let result = await nextdns.importList(from: smartURL, to: .denylist) { done, total in
                progress = total > 0 ? Double(done) / Double(total) : 0
            }
            importing = false
            progress = 1
            message = "Готово: \(result)"
            Haptics.success()
        }
    }

    private func nativeTitle(_ id: String) -> String {
        NextDNSNative(id: id).title
    }

    private func prettyName(_ id: String) -> String {
        id.replacingOccurrences(of: "-", with: " ").capitalized
    }
}

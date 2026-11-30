import SwiftUI

struct FiltersAndSettingsView: View {
    @EnvironmentObject var client: AGHClient
    @State private var newRule = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        ThemeSettingsView()
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "paintbrush.fill")
                                .foregroundStyle(Color.accentColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Оформление и цвета")
                                Text("Тема, акцент, кнопки, текст")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                if let dns = client.dnsInfo {
                    Section("Параметры DNS и кэша") {
                        row("Режим upstream", dns.upstream_mode ?? "—")
                        row("Кэш", dns.cache_enabled == true ? "Включён (\((dns.cache_size ?? 0) / 1024 / 1024) МБ)" : "Выключен")
                        row("Optimistic cache", dns.cache_optimistic == true ? "Да" : "Нет")
                        row("Min / Max TTL", "\(dns.cache_ttl_min ?? 0)с / \(dns.cache_ttl_max ?? 0)с")
                        row("Rate limit", "\(dns.ratelimit ?? 0)")
                    }
                }

                Section("Списки блокировок") {
                    ForEach(client.filtering?.filters ?? []) { list in
                        Toggle(isOn: Binding(
                            get: { list.enabled },
                            set: { newVal in
                                Task { await client.toggleFilterList(list, enabled: newVal) }
                            }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(list.name)
                                    .font(.subheadline)
                                Text("\(list.rules_count) правил")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section("Пользовательские правила") {
                    if let deleted = client.lastDeletedRule {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Удалено правило")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Text(deleted.rule)
                                    .font(.caption.monospaced())
                                    .lineLimit(1)
                            }
                            Spacer()
                            Button("Вернуть") {
                                Task { await client.undoDeleteUserRule() }
                            }
                            .font(.caption.bold())
                            .buttonStyle(.borderedProminent)
                            .tint(.green)
                        }
                        .listRowBackground(Color.orange.opacity(0.14))
                    }
                    HStack {
                        TextField("||example.com^ или @@||site.com^", text: $newRule)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("Добавить") {
                            let r = newRule.trimmingCharacters(in: CharacterSet(charactersIn: ". \t\n")).isEmpty ? "" : newRule.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !r.isEmpty else { return }
                            newRule = ""
                            Task { await client.addUserRule(r) }
                        }
                    }
                    ForEach((client.filtering?.user_rules ?? []).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }, id: \.self) { rule in
                        HStack {
                            Text(rule)
                                .font(.caption.monospaced())
                            Spacer()
                            Button(role: .destructive) {
                                Task { await client.removeUserRule(rule) }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                                    .foregroundStyle(.red)
                            }
                            .buttonStyle(.plain)
                        }
                        .swipeActions(edge: .trailing) {
                            Button("Удалить", role: .destructive) {
                                Task { await client.removeUserRule(rule) }
                            }
                        }
                    }
                }

                Section {
                    if client.deletedRulesHistory.isEmpty {
                        Text("Корзина пуста. Удалённые правила появятся здесь.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(client.deletedRulesHistory, id: \.self) { rule in
                            HStack {
                                Text(rule)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("Вернуть") {
                                    Task { await client.restoreDeletedRule(rule) }
                                }
                                .font(.caption.bold())
                                .buttonStyle(.bordered)
                                .tint(.green)
                            }
                        }
                        Button("Очистить корзину", role: .destructive) {
                            client.clearDeletedHistory()
                        }
                        .font(.caption)
                    }
                } header: {
                    Text("Корзина удалённых правил")
                }

                Section("Подключение") {
                    if let cfg = client.config {
                        row("Режим", cfg.authMode.title)
                        row("AGH URL", cfg.baseURL)
                    }
                    Button("Выйти и сбросить Keychain", role: .destructive) {
                        client.logout()
                    }
                }

                Section("О приложении") {
                    row("Версия", appVersion)
                    NavigationLink {
                        ThemeSettingsView()
                    } label: {
                        Label("Оформление и цвета", systemImage: "paintbrush.fill")
                    }
                }
            }
            .navigationTitle("Управление")
            .refreshable { await client.refreshAll() }
        }
    }

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return "\(version) (\(build))"
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k)
            Spacer()
            Text(v).foregroundStyle(.secondary)
        }
    }
}

import SwiftUI

struct FiltersAndSettingsView: View {
    @EnvironmentObject var client: AGHClient
    @State private var newRule = ""

    var body: some View {
        NavigationStack {
            List {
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
                    HStack {
                        TextField("||example.com^ или @@||site.com^", text: $newRule)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("Добавить") {
                            let r = newRule.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !r.isEmpty else { return }
                            newRule = ""
                            Task { await client.addUserRule(r) }
                        }
                    }
                    ForEach(client.filtering?.user_rules ?? [], id: \.self) { rule in
                        Text(rule)
                            .font(.caption.monospaced())
                    }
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
            }
            .navigationTitle("Управление")
            .refreshable { await client.refreshAll() }
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k)
            Spacer()
            Text(v).foregroundStyle(.secondary)
        }
    }
}

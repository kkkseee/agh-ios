import SwiftUI

struct FiltersAndSettingsView: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var theme: ThemeSettings
    @EnvironmentObject var tools: ToolsClient
    @AppStorage("agh_faceid_lock") private var faceIDLock = false
    @State private var showRewrites = false
    @State private var showServices = false
    @State private var showTailscale = false
    @State private var showExtras = false
    @State private var newRule = ""
    @State private var newDomain = ""
    @State private var ruleSearch = ""
    @State private var showIconCacheReset = false
    @State private var showStatsReset = false
    @State private var toast: String?

    private var accent: Color {
        theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49)
    }

    private var userRules: [String] {
        (client.filtering?.user_rules ?? []).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private var shownRules: [String] {
        let q = ruleSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return userRules }
        return userRules.filter { $0.lowercased().contains(q) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Оформление") {
                    NavigationLink {
                        ThemeSettingsView()
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "paintbrush.fill")
                                .foregroundStyle(accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Тема, акцент и цвета")
                                Text("Системная / светлая / тёмная, свои цвета кнопок и текста")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section("Добавить домен") {
                    HStack(spacing: 8) {
                        TextField("example.com", text: $newDomain)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                        Button {
                            addDomain(block: false)
                        } label: {
                            Label("Разрешить", systemImage: "plus")
                                .font(.caption.weight(.semibold))
                                .labelStyle(.titleAndIcon)
                        }
                        .buttonStyle(.bordered)
                        .tint(.green)
                        Button {
                            addDomain(block: true)
                        } label: {
                            Label("Заблокировать", systemImage: "plus")
                                .font(.caption.weight(.semibold))
                                .labelStyle(.titleAndIcon)
                        }
                        .buttonStyle(.bordered)
                        .tint(.red)
                    }
                }

                TempAllowListCard()

                if let dns = client.dnsInfo {
                    Section("Параметры DNS и кэша") {
                        row("Режим upstream", dns.upstream_mode ?? "—")
                        row("Кэш", dns.cache_enabled == true
                            ? "Включён (\((dns.cache_size ?? 0) / 1024 / 1024) МБ)" : "Выключен")
                        row("Optimistic cache", dns.cache_optimistic == true ? "Да" : "Нет")
                        row("Min / Max TTL", "\(dns.cache_ttl_min ?? 0)с / \(dns.cache_ttl_max ?? 0)с")
                        row("Rate limit", "\(dns.ratelimit ?? 0)")
                    }
                }

                Section {
                    HStack(spacing: 8) {
                        StatTile(title: "В списках", value: "\(client.enabledListRules)",
                                 caption: "правил загружено", tint: accent, icon: "list.bullet")
                        StatTile(title: "Свои", value: "\(client.userRulesCount)",
                                 caption: "правил в AGH", tint: .blue, icon: "hand.raised")
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
                } header: {
                    Text("Счётчики правил")
                } footer: {
                    Text("Число у списка — сколько правил AdGuard Home загрузил из него (обновляется при обновлении списка). Свои правила — это добавленные вручную домены, их число меняется сразу.")
                        .font(.caption2)
                }

                Section("Списки блокировок") {
                    ForEach(client.filtering?.filters ?? []) { list in
                        Toggle(isOn: Binding(
                            get: { list.enabled },
                            set: { newVal in
                                Haptics.tap()
                                Task { await client.toggleFilterList(list, enabled: newVal) }
                            }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(list.name).font(.subheadline)
                                HStack(spacing: 6) {
                                    Text("\(list.rules_count) правил в списке")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                    if list.enabled {
                                        Text("активен")
                                            .font(.system(size: 9, weight: .bold))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .foregroundStyle(accent)
                                            .background(accent.opacity(0.14), in: Capsule())
                                    }
                                }
                                if let updated = list.last_updated, !updated.isEmpty {
                                    Text("обновлён \(updated.prefix(16).replacingOccurrences(of: "T", with: " "))")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                        .tint(accent)
                        .swipeActions(edge: .trailing) {
                            Button {
                                Haptics.tap()
                                Task { await client.refreshFilters() }
                            } label: {
                                Label("Обновить", systemImage: "arrow.clockwise")
                            }
                            .tint(.blue)
                        }
                    }
                }

                Section {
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
                                Haptics.success()
                                Task { await client.undoDeleteUserRule() }
                            }
                            .font(.caption.bold())
                            .buttonStyle(.borderedProminent)
                            .tint(.green)
                        }
                    }
                    HStack {
                        TextField("||example.com^ или @@||site.com^", text: $newRule)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("Добавить") {
                            let r = newRule.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !r.isEmpty else { return }
                            newRule = ""
                            Haptics.success()
                            Task { await client.addUserRule(r) }
                        }
                        .font(.caption.bold())
                        .buttonStyle(.bordered)
                        .tint(accent)
                    }
                    if !ruleSearch.isEmpty && shownRules.isEmpty {
                        Text("По запросу «\(ruleSearch)» своих правил нет.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(shownRules, id: \.self) { rule in
                        HStack {
                            Text(rule)
                                .font(.caption.monospaced())
                            Spacer()
                            Button(role: .destructive) {
                                Haptics.warning()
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
                } header: {
                    Text("Пользовательские правила (\(userRules.count))")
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
                                    Haptics.success()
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

                NotificationsSettingsSection()

                Section {
                    Button {
                        Haptics.tap()
                        showIconCacheReset = true
                    } label: {
                        Label("Сбросить кэш иконок сайтов", systemImage: "photo.on.rectangle.angled")
                    }
                } header: {
                    Text("Кэш")
                } footer: {
                    Text("Иконки доменов снова загрузятся при показе журнала. DNS-кэш AdGuard Home сбрасывается на вкладке «Обзор».")
                        .font(.caption2)
                }

                Section("Обслуживание") {
                    Button {
                        Haptics.tap()
                        showStatsReset = true
                    } label: {
                        Label("Сбросить статистику AdGuard Home", systemImage: "chart.bar.xaxis")
                            .foregroundStyle(.orange)
                    }
                }

                Section {
                    Toggle(isOn: $faceIDLock) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Вход по Face ID")
                            Text("Приложение спрашивает лицо при запуске")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tint(accent)
                    Button {
                        Haptics.tap()
                        showRewrites = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .foregroundStyle(.indigo)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("DNS-перезаписи")
                                Text("Свои адреса для принтера, NAS и умного дома")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("Безопасность и DNS")
                } footer: {
                    Text("Face ID или код-пароль iPhone защищает приложение: без него данные роутера и NextDNS не показываются.")
                        .font(.caption2)
                }

                Section("Сеть и устройства") {
                    Button {
                        Haptics.tap()
                        showServices = true
                    } label: {
                        Label("Сервисы и узлы OpenClash", systemImage: "square.stack.3d.up")
                    }
                    Button {
                        Haptics.tap()
                        showTailscale = true
                    } label: {
                        Label("Tailscale: узлы сети", systemImage: "network")
                    }
                    Button {
                        Haptics.tap()
                        showExtras = true
                    } label: {
                        Label("Порты, MAC и диск", systemImage: "cable.connector")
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

                Section {
                    row("Версия", appVersion)
                    row("Приложение", "AdGuard Home Manager v3.2")
                    Text("v3.2: сегмент «Обычные» и глубокая история журнала, тумблеры VPN и Интернета у каждого устройства, экран сервисов с группами и узлами OpenClash, правила маршрутизации, «Почему так?», временный белый список, DNS-перезаписи, карточка Tailscale, смена MAC WAN, порты и кабели, пинг-монитор, диск SSD, вход по Face ID, импорт доменов в NextDNS из GitHub и обновлённый стеклянный интерфейс.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("О приложении")
                }
            }
            .sheet(isPresented: $showRewrites) {
                RewritesView()
                    .environmentObject(client)
                    .environmentObject(theme)
            }
            .sheet(isPresented: $showServices) {
                ServiceRoutingView()
                    .environmentObject(tools)
                    .environmentObject(theme)
            }
            .sheet(isPresented: $showTailscale) {
                TailscaleView()
                    .environmentObject(tools)
                    .environmentObject(theme)
            }
            .sheet(isPresented: $showExtras) {
                NetworkExtrasView()
                    .environmentObject(tools)
                    .environmentObject(theme)
            }
            .searchable(text: $ruleSearch, prompt: "Поиск по своим правилам")
            .glassListBackground()
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Управление")
            .navigationBarTitleDisplayMode(.inline)
            .refreshable { await client.refreshAll() }
            .overlay(alignment: .bottom) {
                if let toast {
                    Text(toast)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .glassPill(tint: accent, active: true)
                        .padding(.bottom, 18)
                }
            }
            .alert("Сбросить кэш иконок?", isPresented: $showIconCacheReset) {
                Button("Сбросить", role: .destructive) {
                    DomainIconStore.shared.clear()
                    Haptics.success()
                    flash("Кэш иконок очищен")
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Иконки сайтов будут загружены заново при следующем показе журнала.")
            }
            .alert("Сбросить статистику?", isPresented: $showStatsReset) {
                Button("Сбросить", role: .destructive) {
                    Haptics.warning()
                    Task { await client.resetStatistics() }
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("AdGuard Home начнёт считать запросы и блокировки заново. Журнал запросов не удаляется.")
            }
        }
    }

    private func addDomain(block: Bool) {
        let domain = newDomain
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .split(separator: "/").first.map(String.init) ?? ""
        guard !domain.isEmpty, domain.contains(".") else {
            flash("Нужен домен вида example.com")
            Haptics.error()
            return
        }
        newDomain = ""
        Haptics.success()
        Task { await client.toggleBlockDomain(domain, block: block) }
        flash(block ? "Заблокирован: \(domain)" : "Разрешён: \(domain)")
    }

    private func flash(_ text: String) {
        withAnimation(.easeInOut(duration: 0.2)) { toast = text }
        Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            withAnimation(.easeInOut(duration: 0.3)) { toast = nil }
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

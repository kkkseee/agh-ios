import SwiftUI
import Foundation

// MARK: - v6.11: «Правила и списки» — правила OpenClash, списки GitHub и группы
//
// Один экран на всё, что раньше было раскидано по «Узлам и маршрутам»:
//   • Списки GitHub (RULE-SET): имя, число правил, время обновления, хост,
//     предпросмотр содержимого (`provider_rules`) и кнопка «Обновить» —
//     `provider_update` идёт через mihomo `PUT /providers/rules/<name>` и
//     НЕ перезапускает OpenClash. Новый список — `provider_add` (рестарт).
//   • Все правила в боевом порядке (`rules_all`): фильтр Все / Обычные /
//     Списки / Мои, поиск, бейдж типа, значение, чип цели (цвета как в
//     Журнале: DIRECT — зелёный, REJECT — красный, группа — фиолетовый),
//     счётчик попаданий. Тап по цели — смена цели (только группы, DIRECT,
//     REJECT), меню строки — правка (`rule_update`), удаление
//     (`rule_delete`), выше/ниже (`rule_move`); плюс — новое правило
//     (`rule_add2`).
//   • Группы прокси + «Создать группу» (`group_create`: select / fallback /
//     url-test, участники из групп и узлов, URL и интервал для авто-групп).
//
// Контракт — work/oc_edit_20261221/CONTRACT_AGH_611.md. Любое изменение
// правил/групп/новый список: тест `clash_meta -t`, авто-бэкап на SSD,
// перезапуск OpenClash (5–15 с) и откат при ошибке.

struct V5ClashRulesView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var filter: ClashRuleFilter = .all
    @State private var search = ""
    @State private var toast: String?
    @State private var toastToken = 0
    @State private var workingAction: String?
    @State private var sheet: ClashRulesSheet?
    @State private var pendingDelete: ClashFullRule?
    @State private var groupsExpanded = false
    /// v6.17 (M2): индекс поиска и счётчиков по снимку `rules_all`.
    @State private var index = ClashRulesIndex()

    private var accent: Color { theme.accent ?? Color(red: 0.62, green: 0.44, blue: 0.98) }

    private var all: ClashAllRulesResponse? { tools.clashAllRules }
    private var rules: [ClashFullRule] { all?.rules ?? [] }
    private var providers: [ClashRuleProvider] { all?.providers ?? [] }
    private var targets: [ClashRuleTarget] { all?.targets ?? [] }
    private var groupTargets: [ClashRuleTarget] { targets.filter { $0.isGroup } }

    /// Цели правила — только группы, DIRECT и REJECT: одиночные узлы сервер
    /// не принимает (OpenClash выбрасывает такие правила при сборке).
    private var targetNames: [String] {
        let names = targets.map { $0.name }
        return names.isEmpty ? ["DIRECT", "REJECT"] : names
    }

    private var providerNames: [String] { providers.map { $0.name } }

    private var visibleRules: [ClashFullRule] {
        // v6.17 (M2): поиск по уже готовому индексу (lowercased один раз на снимок)
        // и кэш видимого списка по ключу (снимок + фильтр + запрос).
        let idx = ensureIndex()
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let key = "\(idx.signature)|\(filter.rawValue)|\(q)"
        if idx.visibleKey != key {
            idx.visible = rules.filter { rule in
                guard matchesFilter(rule, filter) else { return false }
                guard !q.isEmpty else { return true }
                return (idx.keys[rule.index] ?? "").contains(q)
            }
            idx.visibleKey = key
        }
        return idx.visible
    }

    /// Пересобирает индекс поиска и счётчики только при смене снимка правил.
    private func ensureIndex() -> ClashRulesIndex {
        let sig = "\(all?.ts ?? "")|\(rules.count)|\(rules.first?.index ?? -1)|\(rules.last?.index ?? -1)|\(rules.first?.rawLine ?? "")|\(rules.last?.rawLine ?? "")"
        if index.signature != sig {
            var keys: [Int: String] = [:]
            keys.reserveCapacity(rules.count)
            var counts: [String: Int] = [:]
            for f in ClashRuleFilter.allCases { counts[f.rawValue] = 0 }
            for rule in rules {
                keys[rule.index] = (rule.rawLine + " " + rule.file).lowercased()
                for f in ClashRuleFilter.allCases where matchesFilter(rule, f) {
                    counts[f.rawValue, default: 0] += 1
                }
            }
            index.keys = keys
            index.counts = counts
            index.signature = sig
            index.visibleKey = ""
        }
        return index
    }

    var body: some View {
        NavigationStack {
            NativeScrollView {
                VStack(spacing: 10) {
                    infoCard
                    if all == nil, !tools.isLoadingAllClashRules, let err = tools.lastError, !err.isEmpty {
                        errorBox(err)
                    }
                    providersCard
                    groupsCard
                    rulesCard
                    noteCard
                }
                .padding(.horizontal, 14)
                .padding(.top, 6)
                .padding(.bottom, 28)
            }
            .auroraNavigationBackground(accent: accent)
            .navigationTitle("Правила и списки")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Haptics.tap()
                        Task { await reload(force: true) }
                    } label: {
                        if tools.isLoadingAllClashRules {
                            ProgressView().scaleEffect(0.7)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(tools.isLoadingAllClashRules || workingAction != nil)
                    .accessibilityLabel("Обновить правила и списки")
                }
            }
            .refreshable { await reload(force: true) }
            .task { await reload() }
            .overlay(alignment: .bottom) {
                if let toast {
                    Text(toast)
                        .font(.system(size: 11, weight: .semibold))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .glassPill(tint: accent, active: true)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 18)
                        .transition(.opacity)
                }
            }
            .sheet(item: $sheet) { item in
                switch item {
                case .provider(let provider):
                    ClashProviderPreviewSheet(provider: provider)
                        .environmentObject(tools)
                        .environmentObject(theme)
                case .edit(let rule, let options):
                    ClashRuleFormSheet(mode: .edit(rule, options),
                                       targets: targetNames,
                                       providers: providerNames) { msg in
                        showToast(msg)
                        Task { await tools.loadRules() }
                    }
                    .environmentObject(tools)
                    .environmentObject(theme)
                case .addRule:
                    ClashRuleFormSheet(mode: .add,
                                       targets: targetNames,
                                       providers: providerNames) { msg in
                        showToast(msg)
                        Task { await tools.loadRules() }
                    }
                    .environmentObject(tools)
                    .environmentObject(theme)
                case .addProvider:
                    ClashAddProviderSheet { msg in showToast(msg) }
                        .environmentObject(tools)
                        .environmentObject(theme)
                case .newGroup:
                    ClashGroupCreateSheet { msg in showToast(msg) }
                        .environmentObject(tools)
                        .environmentObject(theme)
                }
            }
            .confirmationDialog("Удалить правило?",
                                isPresented: Binding(
                                    get: { pendingDelete != nil },
                                    set: { if !$0 { pendingDelete = nil } }),
                                titleVisibility: .visible) {
                Button("Удалить и применить", role: .destructive) {
                    if let rule = pendingDelete {
                        pendingDelete = nil
                        deleteRule(rule, apply: true)
                    }
                }
                Button("Только из файла (без перезапуска)") {
                    if let rule = pendingDelete {
                        pendingDelete = nil
                        deleteRule(rule, apply: false)
                    }
                }
                Button("Отмена", role: .cancel) { pendingDelete = nil }
            } message: {
                if let rule = pendingDelete {
                    Text("\(rule.rawLine)\n\nПри применении OpenClash перезапустится (5–15 с): сначала тест конфига, авто-бэкап на SSD и откат при ошибке.")
                }
            }
        }
    }

    // MARK: - Загрузка и тосты

    private func reload(force: Bool = false) async {
        let tools = self.tools
        // v6.17 (M2): при открытии шторки не тянем rules_all заново, если он
        // уже загружен — обновление по кнопке, pull-to-refresh или после правок.
        let needAll = force || tools.clashAllRules == nil
        let needRules = force || tools.clashRules.isEmpty
        let needGroups = tools.proxyGroups.isEmpty
        await withTaskGroup(of: Void.self) { group in
            if needAll { group.addTask { await tools.loadAllClashRules() } }
            if needRules { group.addTask { await tools.loadRules() } }
            if needGroups { group.addTask { await tools.loadProxyGroups() } }
        }
    }

    private func showToast(_ text: String) {
        toast = text
        toastToken += 1
        let token = toastToken
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_800_000_000)
            if toastToken == token { toast = nil }
        }
    }

    private func errorBox(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.orange)
            Text(text)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(10)
        .glassCard(corner: 14, tint: .orange, padding: 0)
    }

    // MARK: - Шапка

    private var infoCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(accent.opacity(0.16))
                    Image(systemName: "list.bullet.rectangle")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(accent)
                }
                .frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text("OpenClash: правила, списки и группы")
                        .font(.system(size: 13.5, weight: .bold))
                    if all == nil && tools.isLoadingAllClashRules {
                        Text("Загружаю правила…")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("\(rules.count) правил · \(providers.count) списков · \(groupTargets.count) групп")
                            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            infoLine(icon: "bolt.fill", tint: .green,
                     text: "Обновление списка GitHub (RULE-SET) — мгновенно, без перезапуска OpenClash.")
            infoLine(icon: "arrow.triangle.2.circlepath", tint: .orange,
                     text: "Изменение правил и групп перезапускает OpenClash (5–15 с): сначала тест конфига, авто-бэкап на SSD и откат при ошибке.")
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private func infoLine(icon: String, tint: Color, text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 14)
            Text(text)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private var noteCard: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "info.circle")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("Правила показаны в боевом порядке: срабатывает первое подходящее. Цель — только группа, DIRECT или REJECT (одиночный узел OpenClash отбрасывает). Счётчик попаданий обнуляется после перезапуска OpenClash.")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .padding(.top, 2)
    }

    // MARK: - Списки GitHub (RULE-SET)

    private var providersCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                ToolSectionHeader(title: "Списки GitHub (RULE-SET)", icon: "globe", tint: accent)
                Spacer(minLength: 4)
                Text("\(providers.count)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                Button {
                    Haptics.tap()
                    sheet = .addProvider
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Добавить список")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .glassPill(tint: accent, active: false)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(workingAction != nil)
            }

            if providers.isEmpty {
                Text(tools.isLoadingAllClashRules
                     ? "Загружаю списки…"
                     : "Списков GitHub нет — добавьте ссылку на classical-список.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ForEach(providers) { provider in
                    providerRow(provider)
                    if provider.id != providers.last?.id {
                        Divider().opacity(0.22)
                    }
                }
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private func providerRow(_ provider: ClashRuleProvider) -> some View {
        let working = workingAction == "provider:\(provider.name)"
        return HStack(alignment: .center, spacing: 8) {
            Button {
                Haptics.tap()
                sheet = .provider(provider)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(provider.name)
                            .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                            .lineLimit(1)
                        if provider.live == false {
                            Text("нет в mihomo")
                                .font(.system(size: 8, weight: .bold))
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .foregroundStyle(.orange)
                                .background(Color.orange.opacity(0.14), in: Capsule())
                        }
                    }
                    Text("\(provider.ruleCount ?? 0) правил · обновлён \(clashTimeText(provider.updatedAt))")
                        .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                    Text(provider.host.isEmpty ? provider.url : provider.host)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(provider.name): посмотреть содержимое списка")

            Button {
                updateProvider(provider)
            } label: {
                HStack(spacing: 4) {
                    if working {
                        ProgressView().scaleEffect(0.6).frame(width: 12, height: 12)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 10, weight: .bold))
                    }
                    Text(working ? "Обновляю…" : "Обновить")
                        .font(.system(size: 10, weight: .bold))
                        .lineLimit(1)
                }
                .foregroundStyle(accent)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .glassPill(tint: accent, active: false)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(workingAction != nil)
            .accessibilityLabel("Обновить список \(provider.name) без перезапуска")
        }
        .padding(.vertical, 2)
    }

    private func updateProvider(_ provider: ClashRuleProvider) {
        guard workingAction == nil else { return }
        workingAction = "provider:\(provider.name)"
        Haptics.tap()
        Task {
            let res = await tools.updateRuleProvider(name: provider.name)
            workingAction = nil
            guard let res else {
                Haptics.error()
                showToast(tools.lastError ?? "Список не обновился")
                return
            }
            if res.ok == false {
                Haptics.error()
                showToast(res.failureText ?? "Список не обновился")
                return
            }
            Haptics.success()
            let count = res.ruleCount ?? provider.ruleCount ?? 0
            if res.changed == false {
                showToast("\(provider.name): без изменений · \(count) правил")
            } else {
                showToast("\(provider.name): обновлён без перезапуска · \(count) правил")
            }
        }
    }

    // MARK: - Группы прокси

    private var groupsCard: some View {
        let groups = groupTargets
        let shown = groupsExpanded ? groups : Array(groups.prefix(8))
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                ToolSectionHeader(title: "Группы прокси", icon: "square.stack.3d.up", tint: .purple)
                Spacer(minLength: 4)
                Text("\(groups.count)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                Button {
                    Haptics.tap()
                    sheet = .newGroup
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Создать группу")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(.purple)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .glassPill(tint: .purple, active: false)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(workingAction != nil)
            }

            if groups.isEmpty {
                Text(tools.isLoadingAllClashRules ? "Загружаю группы…" : "Групп прокси нет.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ForEach(shown) { target in
                    HStack(spacing: 6) {
                        Text(target.name)
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .lineLimit(1)
                        Text(target.typeTitle)
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.purple)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.purple.opacity(0.14), in: Capsule())
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(target.nowShort)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .padding(.vertical, 2)
                    if target.id != shown.last?.id {
                        Divider().opacity(0.18)
                    }
                }
                if groups.count > 8 {
                    Button {
                        Haptics.tap()
                        withAnimation(.easeInOut(duration: 0.2)) { groupsExpanded.toggle() }
                    } label: {
                        Text(groupsExpanded ? "Свернуть" : "Показать все (\(groups.count))")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.purple)
                            .padding(.vertical, 2)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: .purple, padding: 0)
    }

    // MARK: - Все правила в боевом порядке

    private var rulesCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                ToolSectionHeader(title: "Все правила в боевом порядке", icon: "list.number", tint: accent)
                Spacer(minLength: 4)
                Text("\(visibleRules.count)/\(rules.count)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                Button {
                    Haptics.tap()
                    sheet = .addRule
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Правило")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .glassPill(tint: accent, active: false)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(workingAction != nil)
                .accessibilityLabel("Добавить своё правило")
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(ClashRuleFilter.allCases) { f in
                        Button {
                            Haptics.select()
                            filter = f
                        } label: {
                            HStack(spacing: 4) {
                                Text(f.rawValue)
                                    .font(.system(size: 10.5, weight: .semibold))
                                Text("\(count(for: f))")
                                    .font(.system(size: 9, weight: .bold).monospacedDigit())
                                    .opacity(0.7)
                            }
                            .foregroundStyle(filter == f ? accent : Color.secondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .glassPill(tint: accent, active: filter == f)
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 1)
            }

            V5SearchField(placeholder: "Поиск: домен, список, группа, тип", text: $search, tint: accent)

            if rules.isEmpty {
                Text(tools.isLoadingAllClashRules ? "Загружаю правила…" : "Правил нет.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if visibleRules.isEmpty {
                Text("Ничего не найдено — измените фильтр или поиск.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                LazyVStack(spacing: 6) {
                    ForEach(visibleRules) { rule in
                        ruleRow(rule)
                    }
                }
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private func ruleRow(_ rule: ClashFullRule) -> some View {
        let working = workingAction == "rule:\(rule.index)"
        let tint = targetTint(rule.target)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Text(rule.canonicalType)
                    .font(.system(size: 8.5, weight: .bold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .foregroundStyle(accent)
                    .background(accent.opacity(0.14), in: Capsule())
                    .lineLimit(1)
                if rule.canonicalType == "MATCH" {
                    Text("всё остальное")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                } else {
                    Text(rule.payload)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .lineLimit(2)
                        .textSelection(.enabled)
                }
                Spacer(minLength: 4)
                if working {
                    ProgressView().scaleEffect(0.6).frame(width: 16, height: 16)
                } else {
                    Text("\(rule.hitCount)")
                        .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(rule.hitCount > 0 ? Color.secondary : Color.secondary.opacity(0.5))
                        .accessibilityLabel("Попаданий: \(rule.hitCount)")
                }
                Menu {
                    ruleMenu(rule)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 22)
                        .contentShape(Rectangle())
                }
                .disabled(workingAction != nil)
                .accessibilityLabel("Действия с правилом")
            }

            HStack(spacing: 5) {
                Text(sourceLabel(rule))
                    .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                targetMenu(rule, tint: tint)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .listRowSurface(corner: 11)
        .contentShape(Rectangle())
        .onTapGesture {
            guard rule.editable, workingAction == nil else { return }
            Haptics.tap()
            sheet = .edit(rule, options(for: rule))
        }
    }

    /// Чип цели с меню: только группы, DIRECT и REJECT (`targets` сервера).
    private func targetMenu(_ rule: ClashFullRule, tint: Color) -> some View {
        Menu {
            ForEach(targetNames, id: \.self) { name in
                Button {
                    changeTarget(rule, to: name)
                } label: {
                    if name == rule.target {
                        Label(name, systemImage: "checkmark")
                    } else {
                        Text(name)
                    }
                }
            }
        } label: {
            HStack(spacing: 3) {
                Text(rule.target)
                    .font(.system(size: 9.5, weight: .bold))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 7, weight: .bold))
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(tint.opacity(0.14), in: Capsule())
            .contentShape(Capsule())
        }
        .disabled(!rule.editable || workingAction != nil)
        .accessibilityLabel("Цель правила \(rule.target), изменить")
    }

    @ViewBuilder
    private func ruleMenu(_ rule: ClashFullRule) -> some View {
        if rule.editable {
            Button {
                Haptics.tap()
                sheet = .edit(rule, options(for: rule))
            } label: {
                Label("Редактировать…", systemImage: "pencil")
            }
            if let up = moveUpTarget(rule) {
                Button {
                    moveRule(rule, toLine: up)
                } label: {
                    Label("Переместить выше", systemImage: "arrow.up")
                }
            }
            if let down = moveDownTarget(rule) {
                Button {
                    moveRule(rule, toLine: down)
                } label: {
                    Label("Переместить ниже", systemImage: "arrow.down")
                }
            }
            Button(role: .destructive) {
                Haptics.warning()
                pendingDelete = rule
            } label: {
                Label("Удалить…", systemImage: "trash")
            }
        } else {
            Text("Встроенное правило — только чтение")
        }
    }

    private func targetTint(_ target: String) -> Color {
        let t = target.uppercased()
        if t == "DIRECT" { return .green }
        if t.contains("REJECT") { return .red }
        return .purple
    }

    private func sourceLabel(_ rule: ClashFullRule) -> String {
        switch rule.source {
        case "custom":
            return rule.line.map { "свои · стр. \($0)" } ?? "свои"
        case "overwrite":
            let name = rule.file.isEmpty ? "модуль" : rule.file
            return rule.line.map { "\(name) · стр. \($0)" } ?? name
        default:
            return "встроенное · только чтение"
        }
    }

    /// Доп. параметры правила (`no-resolve`) — из исправленного `action=rules`
    /// (там `line` и `options` совпадают с `rules_all` для своих правил).
    private func options(for rule: ClashFullRule) -> [String] {
        guard rule.source == "custom", let line = rule.line,
              let hit = tools.clashRules.first(where: { $0.line == line }),
              let opts = hit.options else { return [] }
        return opts
    }

    // MARK: - Фильтр

    private func matchesFilter(_ rule: ClashFullRule, _ f: ClashRuleFilter) -> Bool {
        switch f {
        case .all: return true
        case .plain: return rule.canonicalType != "RULE-SET"
        case .sets: return rule.canonicalType == "RULE-SET"
        case .mine: return rule.source == "custom"
        }
    }

    private func count(for f: ClashRuleFilter) -> Int {
        // v6.17 (M2): готовые счётчики из индекса вместо filter по всем правилам.
        ensureIndex().counts[f.rawValue] ?? 0
    }

    // MARK: - Перестановка правил

    /// Соседи правила в том же файле (боевой порядок = порядок строк файла).
    private func fileSiblings(_ rule: ClashFullRule) -> [ClashFullRule] {
        guard rule.editable else { return [] }
        return rules
            .filter { $0.editable && $0.source == rule.source && $0.file == rule.file }
            .sorted { ($0.line ?? 0) < ($1.line ?? 0) }
    }

    /// `to_line` для шага вверх: предыдущее правило того же файла.
    private func moveUpTarget(_ rule: ClashFullRule) -> Int? {
        guard let line = rule.line else { return nil }
        let siblings = fileSiblings(rule)
        guard let idx = siblings.firstIndex(where: { $0.line == line }), idx > 0 else { return nil }
        return siblings[idx - 1].line
    }

    /// `to_line` для шага вниз: `rule_move` ставит правило ПЕРЕД `to_line`,
    /// поэтому для сдвига на одну позицию вниз нужно правило через одно в том
    /// же файле (line == to_line сервер считает «уже на месте»).
    private func moveDownTarget(_ rule: ClashFullRule) -> Int? {
        guard let line = rule.line else { return nil }
        let siblings = fileSiblings(rule)
        guard let idx = siblings.firstIndex(where: { $0.line == line }),
              idx + 2 < siblings.count else { return nil }
        return siblings[idx + 2].line
    }

    // MARK: - Действия с правилами

    private func buildRule(type: String, payload: String, target: String, noResolve: Bool) -> String {
        let t = type.uppercased()
        if t == "MATCH" { return "MATCH,\(target)" }
        let p = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        var s = "\(t),\(p),\(target)"
        if noResolve && (t == "IP-CIDR" || t == "IP-CIDR6") { s += ",no-resolve" }
        return s
    }

    private func changeTarget(_ rule: ClashFullRule, to target: String) {
        guard let line = rule.line, rule.editable, target != rule.target,
              workingAction == nil else { return }
        let newRule = buildRule(type: rule.canonicalType, payload: rule.payload,
                                target: target, noResolve: options(for: rule).contains("no-resolve"))
        guard newRule != rule.rawLine else { return }
        workingAction = "rule:\(rule.index)"
        Haptics.select()
        Task {
            let res = await tools.updateClashRule(source: rule.source, file: rule.file,
                                                  line: line, newRule: newRule, apply: true)
            workingAction = nil
            if let res, res.ok != false {
                Haptics.success()
                if res.already == true {
                    showToast("Такое правило уже есть в этом файле")
                } else {
                    showToast("Цель изменена → \(target)" + restartSuffix(res.restartS))
                }
                await tools.loadRules()
            } else {
                Haptics.error()
                showToast(res?.failureText ?? tools.lastError ?? "Правило не изменилось")
            }
        }
    }

    private func moveRule(_ rule: ClashFullRule, toLine: Int) {
        guard let line = rule.line, rule.editable, workingAction == nil else { return }
        workingAction = "rule:\(rule.index)"
        Haptics.select()
        Task {
            let res = await tools.moveClashRule(source: rule.source, file: rule.file,
                                                line: line, toLine: toLine, apply: true)
            workingAction = nil
            if let res, res.ok != false {
                Haptics.success()
                showToast((res.already == true ? "Уже на месте" : "Правило перемещено") + restartSuffix(res.restartS))
                await tools.loadRules()
            } else {
                Haptics.error()
                showToast(res?.failureText ?? tools.lastError ?? "Правило не переместилось")
            }
        }
    }

    private func deleteRule(_ rule: ClashFullRule, apply: Bool) {
        guard let line = rule.line, rule.editable, workingAction == nil else { return }
        workingAction = "rule:\(rule.index)"
        Haptics.warning()
        Task {
            let res = await tools.deleteClashRule(source: rule.source, file: rule.file,
                                                  line: line, apply: apply)
            workingAction = nil
            if let res, res.ok != false {
                Haptics.success()
                if apply {
                    showToast("Правило удалено и применено" + restartSuffix(res.restartS))
                } else {
                    showToast("Правило удалено из файла (без перезапуска)")
                }
                await tools.loadRules()
            } else {
                Haptics.error()
                showToast(res?.failureText ?? tools.lastError ?? "Правило не удалилось")
            }
        }
    }

    private func restartSuffix(_ seconds: Double?) -> String {
        guard let seconds, seconds > 0 else { return "" }
        return String(format: " · перезапуск %.0f с", seconds)
    }
}

// MARK: - Вкладки фильтра

/// v6.17 (M2): индекс поиска и счётчики по правилам «Правил и списков».
/// Пересчитывается один раз на снимок `rules_all`, а не на каждый символ
/// поиска и каждую перерисовку body.
private final class ClashRulesIndex {
    var signature = ""
    var keys: [Int: String] = [:]
    var counts: [String: Int] = [:]
    var visibleKey = ""
    var visible: [ClashFullRule] = []
}

private enum ClashRuleFilter: String, CaseIterable, Identifiable {
    case all = "Все"
    case plain = "Обычные"
    case sets = "Списки"
    case mine = "Мои"

    var id: String { rawValue }
}

// MARK: - Что открывается шторкой внутри экрана

private enum ClashRulesSheet: Identifiable {
    case provider(ClashRuleProvider)
    case edit(ClashFullRule, [String])
    case addRule
    case addProvider
    case newGroup

    var id: String {
        switch self {
        case .provider(let provider): return "provider-\(provider.name)"
        case .edit(let rule, _): return "edit-\(rule.index)-\(rule.line ?? -1)"
        case .addRule: return "addRule"
        case .addProvider: return "addProvider"
        case .newGroup: return "newGroup"
        }
    }
}

// MARK: - Предпросмотр списка GitHub

private struct ClashProviderPreviewSheet: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    let provider: ClashRuleProvider

    @State private var content: RuleProviderContent?
    @State private var loading = true
    @State private var error: String?

    private var accent: Color { theme.accent ?? Color(red: 0.62, green: 0.44, blue: 0.98) }

    var body: some View {
        NavigationStack {
            NativeScrollView {
                VStack(spacing: 10) {
                    headerCard
                    if loading {
                        HStack(spacing: 8) {
                            ProgressView().scaleEffect(0.8)
                            Text("Читаю список с роутера…")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 22)
                    } else if let error {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.orange)
                            Text(error)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(12)
                        .glassCard(corner: 16, tint: .orange, padding: 0)
                    } else if let content {
                        rulesCard(content)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 6)
                .padding(.bottom, 26)
            }
            .auroraNavigationBackground(accent: accent)
            .navigationTitle(provider.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .task { await load() }
        }
    }

    private func load() async {
        loading = true
        error = nil
        let res = await tools.loadRuleProviderContent(name: provider.name)
        loading = false
        if let res, res.ok != false {
            content = res
        } else {
            error = res?.error ?? tools.lastError ?? "Список не прочитался"
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Image(systemName: "globe")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent)
                Text(provider.name)
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                if provider.live == false {
                    Text("нет в mihomo")
                        .font(.system(size: 8, weight: .bold))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .foregroundStyle(.orange)
                        .background(Color.orange.opacity(0.14), in: Capsule())
                }
                Spacer(minLength: 0)
                Text(provider.behavior.isEmpty ? "classical" : provider.behavior)
                    .font(.system(size: 8.5, weight: .bold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .foregroundStyle(accent)
                    .background(accent.opacity(0.14), in: Capsule())
            }
            InfoRow(name: "Правил", value: "\(content?.count ?? content?.ruleCount ?? provider.ruleCount ?? 0)")
            InfoRow(name: "Обновлён", value: clashTimeText(content?.updatedAt ?? provider.updatedAt))
            InfoRow(name: "Размер", value: clashBytes(content?.size ?? provider.size))
            if let interval = provider.interval {
                InfoRow(name: "Интервал", value: clashIntervalText(interval))
            }
            if !provider.url.isEmpty {
                Text(provider.url)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            let filePath = content?.file ?? provider.file
            if !filePath.isEmpty {
                Text(filePath)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private func rulesCard(_ c: RuleProviderContent) -> some View {
        let list = c.rules ?? []
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ToolSectionHeader(title: "Содержимое списка", icon: "list.bullet", tint: accent)
                Spacer(minLength: 4)
                Text("\(c.count ?? list.count) правил")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if c.truncated == true {
                Text("Файл больше 256 КБ — показаны только первые строки.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.orange)
            }
            if list.isEmpty {
                Text("Список пуст.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(list.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 10.5, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }
}

// MARK: - Добавить список GitHub

private struct ClashAddProviderSheet: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    let onDone: (String) -> Void

    @State private var name = ""
    @State private var url = ""
    @State private var intervalText = "86400"
    @State private var working = false
    @State private var error: String?

    private var accent: Color { theme.accent ?? Color(red: 0.62, green: 0.44, blue: 0.98) }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedURL: String { url.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var nameOK: Bool {
        let n = trimmedName
        return n.range(of: "^[A-Za-z0-9_.-]{1,64}$", options: .regularExpression) != nil
    }

    private var urlOK: Bool {
        let u = trimmedURL
        guard u.count <= 300, let comp = URLComponents(string: u),
              comp.scheme == "https", let host = comp.host?.lowercased() else { return false }
        let allowed: Set<String> = ["raw.githubusercontent.com", "cdn.jsdelivr.net",
                                    "testingcf.jsdelivr.net", "fastly.jsdelivr.net"]
        return allowed.contains(host) && comp.user == nil && comp.password == nil && comp.port == nil
    }

    private var intervalValue: Int? {
        Int(intervalText.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private var intervalOK: Bool {
        guard let iv = intervalValue else { return false }
        return iv >= 300 && iv <= 604800
    }

    private var canSubmit: Bool { nameOK && urlOK && intervalOK && !working }

    var body: some View {
        NavigationStack {
            NativeScrollView {
                VStack(spacing: 10) {
                    formCard
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.orange)
                        Text("Новый список скачивается и проверяется, затем OpenClash перезапускается (5–15 с) — с тестом конфига, авто-бэкапом на SSD и откатом при ошибке.")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 4)
                    if let error {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "xmark.octagon.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.red)
                            Text(error)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(10)
                        .glassCard(corner: 14, tint: .red, padding: 0)
                    }
                    submitButton
                }
                .padding(.horizontal, 14)
                .padding(.top, 6)
                .padding(.bottom, 26)
            }
            .auroraNavigationBackground(accent: accent)
            .navigationTitle("Добавить список")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }
    }

    private var formCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            ToolSectionHeader(title: "Список GitHub (RULE-SET)", icon: "globe", tint: accent)

            TextField("Имя списка, например Wink", text: $name)
                .font(.system(size: 12, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(Color.primary.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            TextField("https://raw.githubusercontent.com/…/list", text: $url)
                .font(.system(size: 11, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(Color.primary.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            HStack(spacing: 6) {
                Text("Интервал, сек")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextField("86400", text: $intervalText)
                    .font(.system(size: 12, design: .monospaced))
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .frame(maxWidth: 110)
                    .background(Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Spacer(minLength: 0)
            }
            Text("86400 = сутки. От 300 до 604800 секунд. Хосты ссылки: raw.githubusercontent.com, cdn.jsdelivr.net (и зеркала fastly/testingcf).")
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
            if !name.isEmpty && !nameOK {
                Text("Имя: латиница, цифры, _ . - (до 64 символов).")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.orange)
            }
            if !url.isEmpty && !urlOK {
                Text("Нужна https-ссылка на raw.githubusercontent.com или cdn.jsdelivr.net без порта и логина.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.orange)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private var submitButton: some View {
        Button {
            submit()
        } label: {
            HStack(spacing: 6) {
                if working {
                    ProgressView().scaleEffect(0.8).frame(width: 14, height: 14)
                } else {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                }
                Text(working ? "Добавляю и перезапускаю…" : "Добавить список")
                    .font(.system(size: 13, weight: .bold))
            }
            .foregroundStyle(canSubmit ? accent : Color.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .glassPill(tint: accent, active: canSubmit)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!canSubmit)
    }

    private func submit() {
        guard canSubmit else { return }
        working = true
        error = nil
        Haptics.select()
        let n = trimmedName
        let u = trimmedURL
        let iv = intervalValue
        Task {
            let res = await tools.addRuleProvider(name: n, url: u, interval: iv)
            working = false
            if let res, res.ok != false {
                Haptics.success()
                var msg = "Список \(n) добавлен · \(res.ruleCount ?? 0) правил"
                if let s = res.restartS { msg += String(format: " · перезапуск %.0f с", s) }
                onDone(msg)
                dismiss()
            } else {
                Haptics.error()
                error = res?.failureText ?? tools.lastError ?? "Список не добавился"
            }
        }
    }
}

// MARK: - Форма правила (добавить / изменить)

private struct ClashRuleFormSheet: View {
    enum Mode {
        case add
        case edit(ClashFullRule, [String])
    }

    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    let mode: Mode
    let targets: [String]
    let providers: [String]
    let onDone: (String) -> Void

    @State private var type = "DOMAIN-SUFFIX"
    @State private var payload = ""
    @State private var target = "DIRECT"
    @State private var noResolve = false
    @State private var applyNow = true
    @State private var working = false
    @State private var error: String?
    @State private var loaded = false

    private var accent: Color { theme.accent ?? Color(red: 0.62, green: 0.44, blue: 0.98) }

    private var editingRule: ClashFullRule? {
        if case .edit(let rule, _) = mode { return rule }
        return nil
    }

    private var editingOptions: [String] {
        if case .edit(_, let opts) = mode { return opts }
        return []
    }

    private var isMatch: Bool { type == "MATCH" }
    private var isCIDR: Bool { type == "IP-CIDR" || type == "IP-CIDR6" }
    private var isRuleSet: Bool { type == "RULE-SET" }
    private var title: String { editingRule == nil ? "Новое правило" : "Изменить правило" }

    private var builtRule: String {
        let t = type.uppercased()
        if t == "MATCH" { return "MATCH,\(target)" }
        let p = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        var s = "\(t),\(p),\(target)"
        if noResolve && isCIDR { s += ",no-resolve" }
        return s
    }

    private var canSubmit: Bool {
        guard !working else { return false }
        if target.isEmpty { return false }
        if isMatch { return true }
        let p = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        if p.isEmpty { return false }
        if isRuleSet && !providers.contains(p) { return false }
        return true
    }

    private var payloadPlaceholder: String {
        switch type {
        case "DOMAIN-SUFFIX", "DOMAIN": return "example.com"
        case "DOMAIN-KEYWORD": return "youtube"
        case "DOMAIN-REGEX": return "^ads\\.example\\.com$"
        case "GEOSITE": return "category-ads-all"
        case "GEOIP": return "ru"
        case "IP-CIDR": return "1.2.3.0/24"
        case "IP-CIDR6": return "2001:db8::/32"
        case "SRC-IP-CIDR": return "192.168.8.0/24"
        case "PROCESS-NAME", "PROCESS-PATH": return "Telegram"
        case "SRC-PORT", "DST-PORT": return "443"
        case "NETWORK": return "tcp"
        default: return "значение"
        }
    }

    var body: some View {
        NavigationStack {
            NativeScrollView {
                VStack(spacing: 10) {
                    formCard
                    noteCard
                    if let error {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "xmark.octagon.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.red)
                            Text(error)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(10)
                        .glassCard(corner: 14, tint: .red, padding: 0)
                    }
                    submitButton
                }
                .padding(.horizontal, 14)
                .padding(.top, 6)
                .padding(.bottom, 26)
            }
            .auroraNavigationBackground(accent: accent)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .onAppear { loadInitial() }
        }
    }

    private func loadInitial() {
        guard !loaded else { return }
        loaded = true
        if case .edit(let rule, let opts) = mode {
            type = rule.canonicalType
            payload = rule.payload
            target = rule.target
            noResolve = opts.contains("no-resolve")
        }
    }

    private var formCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let rule = editingRule {
                Text(rule.source == "overwrite"
                     ? "Правило из модуля \(rule.file) (стр. \(rule.line ?? 0)) — правка изменит файл этого модуля."
                     : "Своё правило (openclash_custom_rules.list, стр. \(rule.line ?? 0)).")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Тип правила
            HStack(spacing: 6) {
                Text("Тип")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 6)
                Menu {
                    ForEach(ClashRuleType.allowed, id: \.self) { t in
                        Button(t) {
                            type = t
                            if t == "MATCH" { payload = "" }
                            if t != "IP-CIDR" && t != "IP-CIDR6" { noResolve = false }
                            if t == "RULE-SET", payload.isEmpty, let first = providers.first {
                                payload = first
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(type)
                            .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .foregroundStyle(accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .glassPill(tint: accent, active: false)
                    .contentShape(Capsule())
                }
                .disabled(working)
            }

            // Значение
            if isMatch {
                Text("MATCH ловит всё остальное — это всегда последнее правило; нужна только цель.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if isRuleSet {
                HStack(spacing: 6) {
                    Text("Список")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 6)
                    Menu {
                        if providers.isEmpty {
                            Text("Списков нет")
                        } else {
                            ForEach(providers, id: \.self) { p in
                                Button(p) { payload = p }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(payload.isEmpty ? "Выберите список" : payload)
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8, weight: .bold))
                        }
                        .foregroundStyle(payload.isEmpty ? Color.secondary : accent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .glassPill(tint: accent, active: false)
                        .contentShape(Capsule())
                    }
                    .disabled(working || providers.isEmpty)
                }
            } else {
                TextField(payloadPlaceholder, text: $payload)
                    .font(.system(size: 12, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .background(Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            // Цель — только группы, DIRECT и REJECT
            VStack(alignment: .leading, spacing: 5) {
                Text("Цель (только группа, DIRECT или REJECT)")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(targets, id: \.self) { name in
                            Button {
                                Haptics.select()
                                target = name
                            } label: {
                                Text(name)
                                    .font(.system(size: 10, weight: .bold))
                                    .lineLimit(1)
                                    .foregroundStyle(target == name ? targetTint(name) : Color.secondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .glassPill(tint: targetTint(name), active: target == name)
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(working)
                        }
                    }
                    .padding(.vertical, 1)
                }
            }

            if isCIDR {
                Toggle(isOn: $noResolve) {
                    Text("no-resolve (не спрашивать DNS для IP-правила)")
                        .font(.system(size: 11))
                }
                .tint(accent)
                .controlSize(.mini)
                .disabled(working)
            }

            Toggle(isOn: $applyNow) {
                Text("Применить сразу (перезапуск OpenClash 5–15 с)")
                    .font(.system(size: 11))
            }
            .tint(accent)
            .controlSize(.mini)
            .disabled(working)

            // Итоговая строка правила
            HStack(alignment: .top, spacing: 5) {
                Text("Правило")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text(builtRule)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(accent)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private var noteCard: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: applyNow ? "exclamationmark.triangle.fill" : "info.circle")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(applyNow ? .orange : .secondary)
            Text(applyNow
                 ? "При применении OpenClash перезапускается (5–15 с): сначала тест конфига, авто-бэкап на SSD и откат при ошибке."
                 : "Без применения: правило запишется в файл и войдёт в силу при следующем перезапуске OpenClash.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
    }

    private func targetTint(_ name: String) -> Color {
        let t = name.uppercased()
        if t == "DIRECT" { return .green }
        if t.contains("REJECT") { return .red }
        return .purple
    }

    private var submitButton: some View {
        Button {
            submit()
        } label: {
            HStack(spacing: 6) {
                if working {
                    ProgressView().scaleEffect(0.8).frame(width: 14, height: 14)
                } else {
                    Image(systemName: editingRule == nil ? "plus.circle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                }
                Text(working
                     ? (applyNow ? "Применяю…" : "Записываю…")
                     : (editingRule == nil ? "Добавить правило" : "Сохранить правило"))
                    .font(.system(size: 13, weight: .bold))
            }
            .foregroundStyle(canSubmit ? accent : Color.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .glassPill(tint: accent, active: canSubmit)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!canSubmit)
    }

    private func submit() {
        guard canSubmit else { return }
        let rule = builtRule
        working = true
        error = nil
        Haptics.select()
        let apply = applyNow
        if case .edit(let old, _) = mode {
            guard let line = old.line else {
                working = false
                error = "У этого правила нет номера строки — его нельзя изменить."
                return
            }
            let source = old.source
            let file = old.file
            Task {
                let res = await tools.updateClashRule(source: source, file: file, line: line,
                                                      newRule: rule, apply: apply)
                working = false
                if let res, res.ok != false {
                    Haptics.success()
                    var msg: String
                    if res.already == true {
                        msg = "Такое правило уже есть в этом файле"
                    } else if res.applied == false {
                        msg = "Правило записано (применится при следующем перезапуске)"
                    } else {
                        msg = "Правило изменено"
                        if let s = res.restartS { msg += String(format: " · перезапуск %.0f с", s) }
                    }
                    onDone(msg)
                    dismiss()
                } else {
                    Haptics.error()
                    error = res?.failureText ?? tools.lastError ?? "Правило не изменилось"
                }
            }
        } else {
            Task {
                let res = await tools.addClashRuleV2(rule: rule, beforeLine: nil, apply: apply)
                working = false
                if let res, res.ok != false {
                    Haptics.success()
                    var msg: String
                    if res.already == true {
                        msg = "Такое правило уже есть"
                    } else if res.applied == false {
                        msg = "Правило записано (применится при следующем перезапуске)"
                    } else {
                        msg = "Правило добавлено"
                        if let s = res.restartS { msg += String(format: " · перезапуск %.0f с", s) }
                    }
                    onDone(msg)
                    dismiss()
                } else {
                    Haptics.error()
                    error = res?.failureText ?? tools.lastError ?? "Правило не добавилось"
                }
            }
        }
    }
}

// MARK: - Создать группу прокси

private struct ClashGroupCreateSheet: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    let onDone: (String) -> Void

    @State private var name = ""
    @State private var type = "select"
    @State private var selected: [String] = []
    @State private var url = ""
    @State private var intervalText = ""
    @State private var memberSearch = ""
    @State private var working = false
    @State private var error: String?
    @State private var loaded = false

    private var accent: Color { theme.accent ?? Color(red: 0.62, green: 0.44, blue: 0.98) }

    private let groupTypes: [(id: String, title: String)] = [
        ("select", "select · выбор вручную"),
        ("fallback", "fallback · по очереди"),
        ("url-test", "url-test · самый быстрый"),
    ]

    private struct MemberCandidate: Identifiable {
        let name: String
        let detail: String
        let tint: Color
        var id: String { name }
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isAutoGroup: Bool { type == "fallback" || type == "url-test" }
    private var intervalValue: Int? { Int(intervalText.trimmingCharacters(in: .whitespacesAndNewlines)) }

    private var nameOK: Bool {
        let n = trimmedName
        if n.isEmpty || n.count > 60 { return false }
        if n.contains("\"") || n.contains("\\") || n.contains("\n") || n.contains("\r") { return false }
        let upper = n.uppercased()
        return !["DIRECT", "REJECT", "GLOBAL", "REJECT-DROP", "PASS", "COMPATIBLE"].contains(upper)
    }

    private var urlOK: Bool {
        guard isAutoGroup else { return true }
        let u = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard u.count <= 200, u.hasPrefix("https://") || u.hasPrefix("http://") else { return false }
        return !u.contains(" ") && !u.contains("\"") && !u.contains("\n")
    }

    private var intervalOK: Bool {
        guard isAutoGroup else { return true }
        guard let iv = intervalValue else { return false }
        return iv >= 30 && iv <= 3600
    }

    private var canSubmit: Bool {
        nameOK && !selected.isEmpty && urlOK && intervalOK && !working
    }

    private var candidates: [MemberCandidate] {
        var seen = Set<String>()
        var out: [MemberCandidate] = []
        let current = trimmedName
        for t in (tools.clashAllRules?.targets ?? []) where t.isGroup {
            if !current.isEmpty && t.name == current { continue }
            guard seen.insert(t.name).inserted else { continue }
            out.append(MemberCandidate(name: t.name, detail: "группа · \(t.typeTitle)", tint: .purple))
        }
        if out.isEmpty {
            for g in tools.proxyGroups {
                if !current.isEmpty && g.name == current { continue }
                guard seen.insert(g.name).inserted else { continue }
                out.append(MemberCandidate(name: g.name, detail: "группа · \(g.typeTitle)", tint: .purple))
            }
        }
        for node in tools.availableNodes where !node.name.isEmpty {
            guard seen.insert(node.name).inserted else { continue }
            out.append(MemberCandidate(name: node.name, detail: "узел · \(node.sourceTitle)", tint: .blue))
        }
        for special in ["DIRECT", "REJECT"] where seen.insert(special).inserted {
            out.append(MemberCandidate(name: special, detail: "служебная цель",
                                       tint: special == "DIRECT" ? .green : .red))
        }
        return out
    }

    private var filteredCandidates: [MemberCandidate] {
        let q = memberSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return candidates }
        return candidates.filter { $0.name.lowercased().contains(q) || $0.detail.lowercased().contains(q) }
    }

    var body: some View {
        NavigationStack {
            NativeScrollView {
                VStack(spacing: 10) {
                    nameAndTypeCard
                    membersCard
                    if isAutoGroup { autoOptionsCard }
                    if let error {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "xmark.octagon.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.red)
                            Text(error)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(10)
                        .glassCard(corner: 14, tint: .red, padding: 0)
                    }
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.orange)
                        Text("Создание группы перезапускает OpenClash (5–15 с): сначала тест конфига, авто-бэкап на SSD и откат при ошибке.")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 4)
                    submitButton
                }
                .padding(.horizontal, 14)
                .padding(.top, 6)
                .padding(.bottom, 26)
            }
            .auroraNavigationBackground(accent: accent)
            .navigationTitle("Создать группу")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .task {
                if !loaded {
                    loaded = true
                    defaultsForType()
                }
                if tools.availableNodes.isEmpty { await tools.loadAvailableNodes() }
                if tools.proxyGroups.isEmpty { await tools.loadProxyGroups() }
            }
        }
    }

    private var nameAndTypeCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            ToolSectionHeader(title: "Группа прокси", icon: "square.stack.3d.up", tint: .purple)

            TextField("Имя группы, например My-RU", text: $name)
                .font(.system(size: 12, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(Color.primary.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            Text("Тип группы")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach(groupTypes, id: \.id) { item in
                    Button {
                        Haptics.select()
                        type = item.id
                        defaultsForType()
                    } label: {
                        Text(item.title)
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .foregroundStyle(type == item.id ? .purple : Color.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity)
                            .glassPill(tint: .purple, active: type == item.id)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(working)
                }
            }
            if !name.isEmpty && !nameOK {
                Text("Имя: 1–60 символов, без кавычек и переводов строк; не DIRECT/REJECT/GLOBAL.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.orange)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: .purple, padding: 0)
    }

    private var membersCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ToolSectionHeader(title: "Участники", icon: "checklist", tint: accent)
                Spacer(minLength: 4)
                Text("выбрано \(selected.count)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(selected.isEmpty ? Color.secondary : accent)
            }

            if !selected.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(selected, id: \.self) { member in
                            Button {
                                Haptics.tap()
                                toggle(member)
                            } label: {
                                HStack(spacing: 3) {
                                    Text(member)
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .lineLimit(1)
                                    Image(systemName: "xmark")
                                        .font(.system(size: 7, weight: .bold))
                                }
                                .foregroundStyle(accent)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .glassPill(tint: accent, active: false)
                                .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(working)
                        }
                    }
                    .padding(.vertical, 1)
                }
            }

            V5SearchField(placeholder: "Поиск группы или узла", text: $memberSearch, tint: accent)

            if tools.isLoadingNodes && tools.availableNodes.isEmpty && tools.proxyGroups.isEmpty {
                HStack(spacing: 7) {
                    ProgressView().scaleEffect(0.7)
                    Text("Загружаю группы и узлы…")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            } else if filteredCandidates.isEmpty {
                Text("Ничего не найдено.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            } else {
                LazyVStack(spacing: 2) {
                    ForEach(filteredCandidates) { candidate in
                        memberRow(candidate)
                    }
                }
            }

            Text("Участники: группы и узлы из `/proxies` и провайдеров, плюс DIRECT и REJECT. До 60; себя в список не добавляйте.")
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private func memberRow(_ c: MemberCandidate) -> some View {
        let on = selected.contains(c.name)
        return Button {
            Haptics.select()
            toggle(c.name)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(on ? c.tint : Color.secondary.opacity(0.6))
                VStack(alignment: .leading, spacing: 1) {
                    Text(c.name)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .lineLimit(1)
                    Text(c.detail)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(working)
    }

    private var autoOptionsCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            ToolSectionHeader(title: "Проверка узлов", icon: "waveform.path.ecg", tint: accent)

            Text("URL проверки (http/https)")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            TextField("https://www.gstatic.com/generate_204", text: $url)
                .font(.system(size: 11, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(Color.primary.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            HStack(spacing: 6) {
                Text("Интервал проверки, сек (30–3600)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                TextField(type == "fallback" ? "120" : "300", text: $intervalText)
                    .font(.system(size: 12, design: .monospaced))
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .frame(maxWidth: 90)
                    .background(Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Spacer(minLength: 0)
            }

            if !urlOK {
                Text("URL: http/https, до 200 символов, без пробелов и кавычек.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.orange)
            }
            if !intervalOK {
                Text("Интервал: целое число от 30 до 3600 секунд.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.orange)
            }
            Text(type == "url-test"
                 ? "url-test выбирает самый быстрый живой узел из участников."
                 : "fallback идёт по участникам по очереди: первый живой и выигрывает.")
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private var submitButton: some View {
        Button {
            submit()
        } label: {
            HStack(spacing: 6) {
                if working {
                    ProgressView().scaleEffect(0.8).frame(width: 14, height: 14)
                } else {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                }
                Text(working ? "Создаю и перезапускаю…" : "Создать группу")
                    .font(.system(size: 13, weight: .bold))
            }
            .foregroundStyle(canSubmit ? .purple : Color.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .glassPill(tint: .purple, active: canSubmit)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!canSubmit)
    }

    private func defaultsForType() {
        switch type {
        case "fallback":
            url = "https://www.gstatic.com/generate_204"
            intervalText = "120"
        case "url-test":
            url = "https://www.google.com/generate_204"
            intervalText = "300"
        default:
            url = ""
            intervalText = ""
        }
    }

    private func toggle(_ member: String) {
        if let idx = selected.firstIndex(of: member) {
            selected.remove(at: idx)
        } else if selected.count < 60 {
            selected.append(member)
        }
    }

    private func submit() {
        guard canSubmit else { return }
        working = true
        error = nil
        Haptics.select()
        let n = trimmedName
        let gtype = type
        let members = selected
        let urlText = isAutoGroup ? url.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        let iv = isAutoGroup ? intervalValue : nil
        Task {
            let res = await tools.createProxyGroup(name: n, type: gtype, members: members,
                                                  url: urlText, interval: iv)
            working = false
            if let res, res.ok != false {
                Haptics.success()
                let typeTitle = res.type ?? gtype
                var msg = "Группа \(n) создана (\(typeTitle) · \(res.members?.count ?? members.count) уч.)"
                if let s = res.restartS { msg += String(format: " · перезапуск %.0f с", s) }
                onDone(msg)
                dismiss()
            } else {
                Haptics.error()
                error = res?.failureText ?? tools.lastError ?? "Группа не создалась"
            }
        }
    }
}

// MARK: - Мелкие форматтеры

/// Время из RFC3339Nano (`2026-12-21T14:04:48.239079742Z`) → «21.12 17:04»
/// по местному времени iPhone. Наносекунды ISO8601DateFormatter не всегда
/// переваривает, поэтому берём первые 19 символов и считаем в UTC.
fileprivate func clashTimeText(_ raw: String?) -> String {
    guard let raw, raw.count >= 19 else { return "—" }
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone(identifier: "UTC")
    f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
    guard let date = f.date(from: String(raw.prefix(19))) else { return raw }
    f.timeZone = .current
    f.dateFormat = "dd.MM HH:mm"
    return f.string(from: date)
}

fileprivate func clashBytes(_ bytes: Int?) -> String {
    guard let bytes, bytes > 0 else { return "0 Б" }
    if bytes < 1024 { return "\(bytes) Б" }
    if bytes < 1024 * 1024 { return String(format: "%.1f КБ", Double(bytes) / 1024.0) }
    return String(format: "%.1f МБ", Double(bytes) / 1048576.0)
}

fileprivate func clashIntervalText(_ seconds: Int) -> String {
    if seconds >= 86400 && seconds % 86400 == 0 { return "\(seconds / 86400) сут (\(seconds) с)" }
    if seconds >= 3600 && seconds % 3600 == 0 { return "\(seconds / 3600) ч (\(seconds) с)" }
    if seconds >= 60 && seconds % 60 == 0 { return "\(seconds / 60) мин (\(seconds) с)" }
    return "\(seconds) с"
}

import SwiftUI

// MARK: - v5.2 (build 43): «Узлы и маршруты» в едином стиле V5
//
// В v4.2.4 это был экран «Сервисы и узлы»: карточки групп, проверка домена,
// правила OpenClash. В v5.0–5.1 он открывался шторкой из «Сети» и выглядел
// почти как V5, но жил без пинга, без авто-доктора и с чужими листами.
//
// Здесь всё это в одном месте:
//  * авто-доктор (`ProxyDoctorCard`) — состояние туннеля, проверки и рестарты;
//  * пинг всех серверов (`openclash?action=servers&ping=1`) — живых из скольких;
//  * «как идёт домен» — группа, узел и правила, которые его отправили;
//  * группы сервисов: текущий узел, его задержка, ручной/авто режим;
//  * выбор узла отдельным V5-листом (поиск, пинг, возврат автоподбора);
//  * свои правила OpenClash: добавление (с «применить сразу») и удаление.
//
// Xray остаётся на полном экране «Роутер»: его узлы и подписка живут в
// `RouterView`, и переносить их сюда в этой сборке не стали — честно в отчёте.

struct V5NodesView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var router: RouterClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var domain = ""
    @State private var explain: WhyResult?
    @State private var checking = false
    @State private var sheet: V5NodesSheet?
    @State private var groupsCollapsed = false
    @State private var newRuleType = "DOMAIN-SUFFIX"
    @State private var newRuleValue = ""
    @State private var newRuleTarget = "DIRECT"
    @State private var applyNow = false
    @State private var pendingRule: ClashRule?
    @State private var showNewRule = false
    @State private var toast: String?

    private var accent: Color { theme.accent ?? Color(red: 0.62, green: 0.44, blue: 0.98) }

    private let ruleTypes = ["DOMAIN-SUFFIX", "DOMAIN", "DOMAIN-KEYWORD", "IP-CIDR", "GEOSITE", "GEOIP"]

    private var ruleTargets: [String] {
        var list = ["DIRECT", "REJECT"]
        for group in tools.proxyGroups where !list.contains(group.name) {
            list.append(group.name)
        }
        return list
    }

    var body: some View {
        NavigationStack {
            NativeScrollView {
                LazyVStack(spacing: 10) {
                    pingCard
                    // v5.2: сценарии одного касания («Обычный», «Кино»,
                    // «Максимум защиты») были спрятаны на третьем уровне
                    // внутри «Роутера» — та же карточка, что в «Модулях».
                    PresetsRow()
                    explainCard
                    groupsCard
                    rulesCard
                    ProxyDoctorCard()
                    note
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 26)
            }
            .auroraNavigationBackground(accent: accent)
            .navigationTitle("Узлы и маршруты")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Haptics.tap()
                        Task { await reload(ping: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("Обновить группы и пинг")
                }
            }
            .refreshable { await reload(ping: true) }
            .task { await reload(ping: false) }
            .overlay(alignment: .bottom) {
                if let toast {
                    Text(toast)
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .glassPill(tint: accent, active: true)
                        .padding(.bottom, 18)
                        .transition(.opacity)
                }
            }
            .sheet(item: $sheet) { item in
                switch item {
                case .group(let group):
                    V5GroupNodeSheet(group: group)
                        .environmentObject(tools)
                        .environmentObject(theme)
                case .rules:
                    V5ClashRulesView()
                        .environmentObject(tools)
                        .environmentObject(theme)
                }
            }
            .confirmationDialog("Удалить правило?",
                                isPresented: Binding(
                                    get: { pendingRule != nil },
                                    set: { if !$0 { pendingRule = nil } }),
                                titleVisibility: .visible) {
                Button("Удалить и применить", role: .destructive) {
                    guard let rule = pendingRule else { return }
                    pendingRule = nil
                    Haptics.warning()
                    Task { _ = await tools.deleteRule(rule, apply: true) }
                }
                Button("Только из файла") {
                    guard let rule = pendingRule else { return }
                    pendingRule = nil
                    Task { _ = await tools.deleteRule(rule, apply: false) }
                }
                Button("Отмена", role: .cancel) { pendingRule = nil }
            } message: {
                if let rule = pendingRule {
                    Text(rule.rule)
                }
            }
        }
    }

    // MARK: - Пинг

    private var pingCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent)
                Text("Пинг серверов")
                    .font(.system(size: 12.5, weight: .bold))
                Spacer(minLength: 4)
                if router.isPinging {
                    ProgressView().scaleEffect(0.7)
                } else if router.clashTotal > 0 {
                    Text("\(router.clashAlive) из \(router.clashTotal) живых")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(router.clashAlive > 0 ? Color.green : Color.orange)
                }
            }

            Text(pingCaption)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 7) {
                Button {
                    Haptics.select()
                    Task {
                        await router.loadClashServers(ping: true)
                        await tools.loadProxyGroups()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "bolt.horizontal.circle")
                            .font(.system(size: 10, weight: .semibold))
                        Text(router.isPinging ? "Пингую…" : "Пропинговать все")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .foregroundStyle(accent)
                    .glassPill(tint: accent, active: false)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(router.isPinging)

                if let best = fastestServer {
                    Text("быстрейший: \(best.name) · \(best.delay_ms ?? 0) мс")
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private var fastestServer: OpenClashServers.Server? {
        router.clashServers
            .filter { ($0.delay_ms ?? 0) > 0 }
            .min { ($0.delay_ms ?? 0) < ($1.delay_ms ?? 0) }
    }

    private var pingCaption: String {
        if router.isPinging { return "Спрашиваю задержку у каждого сервера — до 45 секунд." }
        if router.clashTotal > 0 {
            return "Задержка считается с роутера до каждого узла подписки: \(router.clashAlive) отвечают, \(max(0, router.clashTotal - router.clashAlive)) молчат."
        }
        if tools.isLoadingGroups { return "Читаю группы OpenClash…" }
        return "Нажмите «Пропинговать все», чтобы увидеть живые узлы и задержку."
    }

    // MARK: - Как идёт домен

    private var explainCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            ToolSectionHeader(title: "Как идёт домен", icon: "questionmark.circle", tint: accent)
            HStack(spacing: 7) {
                TextField("chatgpt.com", text: $domain)
                    .font(.system(size: 12, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .background(Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                Button {
                    Haptics.tap()
                    check()
                } label: {
                    if checking {
                        ProgressView().scaleEffect(0.7).frame(width: 40, height: 28)
                    } else {
                        Text("Проверить")
                            .font(.system(size: 11.5, weight: .semibold))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .foregroundStyle(accent)
                            .glassPill(tint: accent, active: false)
                            .contentShape(Capsule())
                    }
                }
                .buttonStyle(.plain)
                .disabled(checking || domain.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            if let explain {
                if let group = explain.group, !group.isEmpty {
                    InfoRow(name: "Группа", value: group, tint: accent, mono: true)
                    if let node = explain.node, !node.isEmpty {
                        InfoRow(name: "Узел", value: node, mono: true)
                    }
                    if explain.fallback == true {
                        Text("Отдельного правила нет — домен идёт по общему MATCH.")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("OpenClash не ответил по этому домену.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }

                ForEach(Array((explain.rules ?? []).enumerated()), id: \.offset) { _, rule in
                    HStack(spacing: 5) {
                        Text(rule.type)
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .foregroundStyle(accent)
                            .background(accent.opacity(0.15), in: Capsule())
                        Text(rule.payload.isEmpty ? "всё остальное" : rule.payload)
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(rule.proxy)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(accent)
                            .lineLimit(1)
                    }
                }

                if let groupName = explain.group, !groupName.isEmpty,
                   let group = tools.proxyGroups.first(where: { $0.name == groupName }) {
                    Button {
                        Haptics.tap()
                        sheet = .group(group)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "hand.tap")
                                .font(.system(size: 10, weight: .semibold))
                            Text("Сменить узел у «\(groupName)»")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .foregroundStyle(accent)
                        .glassPill(tint: accent, active: false)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private func check() {
        let value = domain.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        checking = true
        Task {
            explain = await tools.whyBlockedOrRouted(domain: value)
            if tools.proxyGroups.isEmpty { await tools.loadProxyGroups() }
            checking = false
        }
    }

    // MARK: - Группы

    private var groupsCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                ToolSectionHeader(title: "Группы сервисов", icon: "square.stack.3d.up", tint: accent)
                Spacer(minLength: 4)
                Text("\(tools.proxyGroups.count)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                if tools.proxyGroups.count > 6 {
                    Button {
                        Haptics.tap()
                        withAnimation(.easeInOut(duration: 0.2)) { groupsCollapsed.toggle() }
                    } label: {
                        Image(systemName: groupsCollapsed ? "chevron.down" : "chevron.up")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 20)
                            .background(Color.primary.opacity(0.07), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(groupsCollapsed ? "Развернуть группы" : "Свернуть группы")
                }
            }

            if tools.isLoadingGroups && tools.proxyGroups.isEmpty {
                ForEach(0..<3, id: \.self) { _ in
                    SkeletonRow(height: 34)
                }
            } else if tools.proxyGroups.isEmpty {
                Text("Группы не пришли — проверьте OpenClash на роутере.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if groupsCollapsed {
                Text("Свёрнуто: \(tools.proxyGroups.count) групп")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ForEach(tools.proxyGroups) { group in
                    Button {
                        Haptics.tap()
                        sheet = .group(group)
                    } label: {
                        groupRow(group)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private func groupRow(_ group: ProxyGroupInfo) -> some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(accent.opacity(0.13))
                Image(systemName: group.isSelector ? "hand.tap" : "bolt.horizontal.circle")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent)
            }
            .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(group.name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    if group.isManual {
                        Text("ручной")
                            .font(.system(size: 8, weight: .bold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .foregroundStyle(accent)
                            .background(accent.opacity(0.16), in: Capsule())
                    }
                }
                HStack(spacing: 4) {
                    Text(group.typeTitle)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                    Text("·")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                    Text(group.now.isEmpty ? "—" : group.now)
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(accent)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            Text(delayText(for: group))
                .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(delayTint(for: group))
            Text("\(group.count)")
                .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(.secondary)
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    /// Задержка текущего узла — из состава группы (роутер отдаёт её вместе с узлами).
    private func delayText(for group: ProxyGroupInfo) -> String {
        guard let member = group.members.first(where: { $0.name == group.now }) else { return "—" }
        return member.delayText
    }

    private func delayTint(for group: ProxyGroupInfo) -> Color {
        guard let member = group.members.first(where: { $0.name == group.now }) else { return .secondary }
        switch member.delayTint {
        case "green": return .green
        case "orange": return .orange
        case "red": return .red
        default: return .secondary
        }
    }

    // MARK: - Правила

    private var rulesCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                ToolSectionHeader(title: "Свои правила", icon: "list.bullet.indent", tint: .purple)
                Spacer(minLength: 4)
                Text("\(tools.clashRules.count)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                Button {
                    Haptics.tap()
                    withAnimation(.easeInOut(duration: 0.2)) { showNewRule.toggle() }
                } label: {
                    Image(systemName: showNewRule ? "minus.circle" : "plus.circle")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(accent)
                        .frame(width: 24, height: 22)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showNewRule ? "Скрыть форму правила" : "Добавить правило")
            }

            if showNewRule {
                newRuleForm
            }

            if tools.clashRules.isEmpty {
                Text("Своих правил нет: домен или сервис → группа. Работают поверх общих.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ForEach(tools.clashRules.prefix(8)) { rule in
                    HStack(spacing: 6) {
                        Text(rule.friendlyType)
                            .font(.system(size: 8.5, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .foregroundStyle(accent)
                            .background(accent.opacity(0.14), in: Capsule())
                        Text(rule.value)
                            .font(.system(size: 10, design: .monospaced))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(rule.target)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(accent)
                            .lineLimit(1)
                        Button {
                            Haptics.warning()
                            pendingRule = rule
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.red)
                                .frame(width: 22, height: 20)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Удалить правило")
                    }
                    .padding(.vertical, 2)
                }
                if tools.clashRules.count > 8 {
                    Text("и ещё \(tools.clashRules.count - 8)…")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                }
            }

            // v6.11: отдельный экран «Правила и списки» — все правила в боевом
            // порядке, списки GitHub (RULE-SET) и группы прокси. Кнопка видна
            // всегда, даже если своих правил пока мало.
            Button {
                Haptics.tap()
                sheet = .rules
            } label: {
                HStack(spacing: 5) {
                    Text("Все правила и списки")
                        .font(.system(size: 11, weight: .semibold))
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 9, weight: .bold))
                }
                .foregroundStyle(accent)
                .padding(.vertical, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .glassCard(corner: 18, tint: .purple, padding: 0)
    }

    private var newRuleForm: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Menu {
                    ForEach(ruleTypes, id: \.self) { type in
                        Button(type) { newRuleType = type }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text(newRuleType)
                            .font(.system(size: 10, weight: .semibold))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 7.5, weight: .bold))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .foregroundStyle(accent)
                    .glassPill(tint: accent, active: false)
                }

                Menu {
                    ForEach(ruleTargets, id: \.self) { target in
                        Button(target) { newRuleTarget = target }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.triangle.branch")
                            .font(.system(size: 9, weight: .semibold))
                        Text(newRuleTarget)
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 7.5, weight: .bold))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .foregroundStyle(.purple)
                    .glassPill(tint: .purple, active: false)
                }

                Spacer(minLength: 0)
            }

            HStack(spacing: 6) {
                TextField("chatgpt.com", text: $newRuleValue)
                    .font(.system(size: 11, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                Button {
                    addRule()
                } label: {
                    Text("Добавить")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .foregroundStyle(accent)
                        .glassPill(tint: accent, active: false)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(newRuleValue.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            Toggle(isOn: $applyNow) {
                Text("Применить сразу")
                    .font(.system(size: 11))
            }
            .tint(accent)
            .controlSize(.mini)

            Text(applyNow
                 ? "OpenClash перечитает конфиг сразу: 5–15 секунд без VPN."
                 : "Правило запишется в файл и применится при следующем перезапуске OpenClash.")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
        }
        .padding(9)
        .background(Color.primary.opacity(0.03),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func addRule() {
        let value = newRuleValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        let rule = "\(newRuleType),\(value),\(newRuleTarget)"
        newRuleValue = ""
        Haptics.select()
        Task {
            let ok = await tools.addRule(rule, apply: applyNow)
            flash(ok ? "Правило добавлено" : "Не получилось: \(tools.lastError ?? "ошибка")")
        }
    }

    private var note: some View {
        Text("Правило DOMAIN-SUFFIX или DOMAIN попадает в рабочий конфиг OpenClash и свой список: обновление подписки его не сотрёт. Проверка `clash_meta -t` и откат — на роутере.")
            .font(.system(size: 9.5))
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 2)
    }

    private func flash(_ text: String) {
        withAnimation(.easeInOut(duration: 0.2)) { toast = text }
        Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            withAnimation(.easeInOut(duration: 0.3)) { toast = nil }
        }
    }

    // MARK: - Данные

    private func reload(ping: Bool) async {
        // v6.17: четыре независимые загрузки — параллельно.
        let tools = self.tools
        let router = self.router
        let needGroups = tools.proxyGroups.isEmpty
        let needRules = tools.clashRules.isEmpty
        let needDoctor = tools.doctor == nil
        let needServers = ping || router.clashServers.isEmpty
        await withTaskGroup(of: Void.self) { group in
            if needGroups { group.addTask { await tools.loadProxyGroups() } }
            if needRules { group.addTask { await tools.loadRules() } }
            if needDoctor { group.addTask { await tools.loadDoctor() } }
            if needServers { group.addTask { await router.loadClashServers(ping: ping) } }
        }
    }
}

// MARK: - Что открывается из «Узлов»

private enum V5NodesSheet: Identifiable {
    case group(ProxyGroupInfo)
    case rules

    var id: String {
        switch self {
        case .group(let group): return "group-\(group.name)"
        case .rules: return "rules"
        }
    }
}

// MARK: - Выбор узла в стиле V5

struct V5GroupNodeSheet: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    let group: ProxyGroupInfo

    @State private var search = ""
    @State private var restoring = false
    @State private var confirmRestore = false

    private var accent: Color { theme.accent ?? Color(red: 0.62, green: 0.44, blue: 0.98) }

    private var fresh: ProxyGroupInfo {
        tools.proxyGroups.first { $0.name == group.name } ?? group
    }

    private var query: String { search.trimmingCharacters(in: .whitespaces).lowercased() }

    private var members: [ProxyMember] {
        guard !query.isEmpty else { return fresh.members }
        return fresh.members.filter { $0.name.lowercased().contains(query) }
    }

    private var available: [AvailableNode] {
        guard !query.isEmpty else { return tools.availableNodes }
        return tools.availableNodes.filter {
            $0.name.lowercased().contains(query) || $0.provider.lowercased().contains(query)
        }
    }

    private var isManual: Bool { fresh.isManual }

    var body: some View {
        NavigationStack {
            NativeScrollView {
                LazyVStack(spacing: 10) {
                    currentCard
                    membersCard
                    availableCard
                    footerNote
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, 26)
            }
            .auroraNavigationBackground(accent: accent)
            .navigationTitle(group.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Haptics.tap()
                        confirmRestore = true
                    } label: {
                        if restoring || tools.workingNode == group.name {
                            ProgressView().scaleEffect(0.7)
                        } else {
                            Label("Вернуть автоподбор", systemImage: "arrow.uturn.backward")
                                .labelStyle(.iconOnly)
                        }
                    }
                    .disabled(restoring || tools.workingNode != nil)
                }
            }
            // v6.17: обе загрузки — параллельно.
            .task {
                let tools = self.tools
                let needGroups = tools.proxyGroups.isEmpty
                let needNodes = tools.availableNodes.isEmpty
                await withTaskGroup(of: Void.self) { group in
                    if needGroups { group.addTask { await tools.loadProxyGroups() } }
                    if needNodes { group.addTask { await tools.loadAvailableNodes() } }
                }
            }
            .refreshable {
                let tools = self.tools
                await withTaskGroup(of: Void.self) { group in
                    group.addTask { await tools.loadProxyGroups() }
                    group.addTask { await tools.loadAvailableNodes() }
                }
            }
            .confirmationDialog("Вернуть автоподбор в «\(group.name)»?",
                                isPresented: $confirmRestore, titleVisibility: .visible) {
                Button("Вернуть автоподбор") { restore() }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Группа снова начнёт выбирать узел сама. Остальные группы не изменятся.")
            }
        }
    }

    private var currentCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                ZStack {
                    Circle().fill(accent.opacity(0.14)).frame(width: 34, height: 34)
                    Image(systemName: fresh.isSelector ? "hand.tap" : "bolt.horizontal.circle")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(accent)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(fresh.now.isEmpty ? "—" : fresh.now)
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .lineLimit(1)
                    Text("\(fresh.typeTitle) · \(isManual ? "ручной выбор" : "автоподбор")")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Text("\(fresh.count) узлов")
                    .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            V5SearchField(placeholder: "Найти узел или страну", text: $search, tint: accent)
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private var membersCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ToolSectionHeader(title: "Узлы группы (\(members.count))", icon: "square.stack.3d.up", tint: accent)
                if tools.workingNode == group.name {
                    ProgressView().scaleEffect(0.6)
                }
            }
            if members.isEmpty {
                Text(query.isEmpty ? "В группе пока один узел — выберите ниже."
                                   : "Совпадений нет.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                // v6.17 (M5): длинный список узлов — лениво (LazyVStack).
                LazyVStack(spacing: 8) {
                    ForEach(members) { member in
                        Button {
                            pick(member.name)
                        } label: {
                            nodeRow(name: member.name,
                                    detail: member.type,
                                    delay: member.delayText,
                                    tint: tint(for: member.delayTint),
                                    current: member.name == fresh.now)
                        }
                        .buttonStyle(.plain)
                        .disabled(tools.workingNode != nil)
                    }
                }
            }
        }
        .padding(12)
        .glassCard(corner: 18, padding: 0)
    }

    private var availableCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ToolSectionHeader(title: "Все серверы (\(available.count))", icon: "server.rack", tint: .blue)
                if tools.isLoadingNodes {
                    ProgressView().scaleEffect(0.6)
                }
            }
            if tools.isLoadingNodes && tools.availableNodes.isEmpty {
                ForEach(0..<3, id: \.self) { _ in
                    SkeletonRow(height: 30)
                }
            } else if available.isEmpty {
                Text(query.isEmpty ? "Список серверов пуст — потяните экран вниз."
                                   : "Совпадений нет.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                // v6.17 (M5): все серверы подписки — лениво (LazyVStack).
                LazyVStack(spacing: 8) {
                    ForEach(available) { node in
                        Button {
                            pick(node.name)
                        } label: {
                            nodeRow(name: node.name,
                                    detail: node.type.isEmpty ? node.sourceTitle : "\(node.type) · \(node.sourceTitle)",
                                    delay: node.delayText,
                                    tint: tint(for: node.delayTint),
                                    current: node.name == fresh.now)
                        }
                        .buttonStyle(.plain)
                        .disabled(tools.workingNode != nil)
                    }
                }
            }
        }
        .padding(12)
        .glassCard(corner: 18, padding: 0)
    }

    private var footerNote: some View {
        Text(footerText)
            .font(.system(size: 9.5))
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var footerText: String {
        if isManual {
            return "Ручной выбор действует, пока вы не вернёте автоподбор — и только для этой группы."
        }
        if fresh.isSelector {
            return "Выбор вручную: узел будет работать, пока вы его не смените."
        }
        return "Любой сервер отсюда встанет в группу сразу: приложение само переведёт её в ручной режим, проверит конфиг и перечитает его без перезапуска OpenClash."
    }

    private func nodeRow(name: String, detail: String, delay: String,
                         tint: Color, current: Bool) -> some View {
        HStack(spacing: 9) {
            Image(systemName: current ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 13))
                .foregroundStyle(current ? accent : Color.secondary.opacity(0.5))
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .font(.system(size: 12.5, weight: current ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if tools.workingNode == group.name {
                ProgressView().scaleEffect(0.6)
            } else {
                Text(delay)
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(tint)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private func pick(_ node: String) {
        guard tools.workingNode == nil else { return }
        Haptics.select()
        Task {
            let ok = await tools.setAnyGroupNode(group: fresh.name, node: node)
            if ok { dismiss() }
        }
    }

    private func restore() {
        guard tools.workingNode == nil else { return }
        restoring = true
        Task {
            _ = await tools.restoreGroupAuto(fresh.name)
            restoring = false
        }
    }

    private func tint(for name: String) -> Color {
        switch name {
        case "green": return .green
        case "orange": return .orange
        case "red": return .red
        default: return .secondary
        }
    }
}

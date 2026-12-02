import SwiftUI

// MARK: - Сервисы и узлы: группы OpenClash, правила, «почему так»

struct ServiceRoutingView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var editing: ProxyGroupInfo?
    @State private var domain = ""
    @State private var explain: WhyResult?
    @State private var checking = false
    @State private var showRules = false
    @State private var toast: String?
    /// Длинный список групп сервисов можно свернуть, чтобы дойти до правил.
    @AppStorage("routing.groups.collapsed") private var groupsCollapsed = false

    private var accent: Color { theme.accent ?? Color(red: 0.62, green: 0.44, blue: 0.98) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    explainCard
                    groupsSection
                    rulesSection
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 28)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Сервисы и узлы")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Haptics.tap()
                        Task {
                            await tools.loadProxyGroups()
                            await tools.loadRules()
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if let toast {
                    Text(toast)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .glassPill(tint: accent, active: true)
                        .padding(.bottom, 18)
                        .transition(.opacity)
                }
            }
            .sheet(item: $editing) { group in
                GroupNodeSheet(group: group)
                    .environmentObject(tools)
                    .environmentObject(theme)
            }
            .task {
                if tools.proxyGroups.isEmpty { await tools.loadProxyGroups() }
            }
        }
    }

    // MARK: Проверка домена

    private var explainCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            ToolSectionHeader(title: "Как идёт домен", icon: "questionmark.circle", tint: accent)
            HStack(spacing: 8) {
                TextField("chatgpt.com", text: $domain)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .font(.system(size: 13, design: .monospaced))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .background(Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                Button {
                    Haptics.tap()
                    check()
                } label: {
                    if checking {
                        ProgressView().scaleEffect(0.7).frame(width: 34, height: 30)
                    } else {
                        Text("Проверить")
                            .font(.system(size: 12.5, weight: .semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .foregroundStyle(.white)
                            .background(accent.opacity(0.85),
                                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                }
                .buttonStyle(.plain)
                .disabled(checking || domain.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let explain {
                VStack(alignment: .leading, spacing: 5) {
                    if let group = explain.group, !group.isEmpty {
                        InfoRow(name: "Группа", value: group, tint: accent, mono: true)
                        if let node = explain.node, !node.isEmpty {
                            InfoRow(name: "Узел", value: node, mono: true)
                        }
                        if explain.fallback == true {
                            Text("Отдельного правила нет — домен идёт по общему MATCH.")
                                .font(.system(size: 10))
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
                                .font(.system(size: 9.5, weight: .bold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(accent.opacity(0.15), in: Capsule())
                            Text(rule.payload.isEmpty ? "всё остальное" : rule.payload)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer()
                            Text(rule.proxy)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(accent)
                        }
                    }
                    if let g = explain.group, !g.isEmpty,
                       let group = tools.proxyGroups.first(where: { $0.name == g }) {
                        Button {
                            Haptics.tap()
                            editing = group
                        } label: {
                            Text("Сменить узел у «\(g)»")
                                .font(.system(size: 12, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .foregroundStyle(accent)
                                .glassPill(tint: accent)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 2)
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

    // MARK: Группы

    private var groupsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ToolSectionHeader(title: "Группы сервисов", icon: "square.stack.3d.up", tint: accent)
                if tools.proxyGroups.count > 6 {
                    Button {
                        Haptics.tap()
                        withAnimation(.easeInOut(duration: 0.2)) { groupsCollapsed.toggle() }
                    } label: {
                        Image(systemName: groupsCollapsed ? "chevron.down" : "chevron.up")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 26, height: 24)
                            .background(Color.primary.opacity(0.07), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            if groupsCollapsed && !tools.proxyGroups.isEmpty {
                Text("Свёрнуто: \(tools.proxyGroups.count) групп")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            } else if tools.isLoadingGroups && tools.proxyGroups.isEmpty {
                ForEach(0..<3, id: \.self) { _ in
                    SkeletonRow()
                }
            } else if tools.proxyGroups.isEmpty {
                Text("Группы не пришли — проверьте OpenClash.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(tools.proxyGroups) { group in
                    Button {
                        Haptics.tap()
                        editing = group
                    } label: {
                        groupRow(group)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(11)
        .glassCard(corner: 20, padding: 0)
    }

    private func groupRow(_ group: ProxyGroupInfo) -> some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(accent.opacity(0.13))
                    .frame(width: 34, height: 34)
                Image(systemName: group.isSelector ? "hand.tap" : "bolt.horizontal.circle")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(accent)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(group.name)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Text(group.typeTitle)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                    if group.isManual {
                        Text("ручной")
                            .font(.system(size: 8.5, weight: .bold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(accent.opacity(0.16), in: Capsule())
                            .foregroundStyle(accent)
                    }
                    Text("·")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                    Text(group.now.isEmpty ? "—" : group.now)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(accent)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Text("\(group.count)")
                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.primary.opacity(0.06), in: Capsule())
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .glassCard(corner: 14, tint: accent, padding: 0)
    }

    // MARK: Правила

    private var rulesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ToolSectionHeader(title: "Правила маршрутизации",
                                  icon: "list.bullet.indent", tint: accent)
                Spacer()
                Button {
                    Haptics.tap()
                    showRules = true
                } label: {
                    Text("Открыть")
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .foregroundStyle(accent)
                        .glassPill(tint: accent)
                }
                .buttonStyle(.plain)
            }
            Text("Свои правила OpenClash: домен или сервис → группа. Работают поверх общих.")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            if tools.clashRules.isEmpty {
                Text("Своих правил нет.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(tools.clashRules.prefix(4)) { rule in
                    HStack(spacing: 6) {
                        Text(rule.friendlyType)
                            .font(.system(size: 9.5, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(accent.opacity(0.14), in: Capsule())
                        Text(rule.value)
                            .font(.system(size: 10.5, design: .monospaced))
                            .lineLimit(1)
                        Spacer()
                        Text(rule.target)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                }
                if tools.clashRules.count > 4 {
                    Text("и ещё \(tools.clashRules.count - 4)…")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(11)
        .glassCard(corner: 20, padding: 0)
        .sheet(isPresented: $showRules) {
            RulesEditorView()
                .environmentObject(tools)
                .environmentObject(theme)
        }
        .task {
            if tools.clashRules.isEmpty { await tools.loadRules() }
        }
    }
}

// MARK: - Выбор узла в группе

struct GroupNodeSheet: View {
    let group: ProxyGroupInfo
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss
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
            List {
                Section {
                    HStack {
                        Text("Сейчас").foregroundStyle(.secondary)
                        Spacer()
                        Text(fresh.now.isEmpty ? "—" : fresh.now)
                            .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(accent)
                            .lineLimit(1)
                    }
                    HStack {
                        Text("Тип").foregroundStyle(.secondary)
                        Spacer()
                        Text(fresh.typeTitle).font(.system(size: 12))
                    }
                    HStack {
                        Text("Режим").foregroundStyle(.secondary)
                        Spacer()
                        Text(isManual ? "ручной выбор" : "автоподбор")
                            .font(.system(size: 12, weight: isManual ? .semibold : .regular))
                            .foregroundStyle(isManual ? accent : .secondary)
                    }
                } footer: {
                    Text(footerText)
                }

                Section {
                    if members.isEmpty {
                        Text(query.isEmpty ? "В группе пока один узел — выберите ниже."
                                           : "Совпадений нет")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(members) { member in
                        Button {
                            pick(member.name)
                        } label: {
                            row(name: member.name,
                                detail: member.type,
                                delay: member.delayText,
                                tint: color(member.delayTint),
                                current: member.name == fresh.now)
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("Узлы группы (\(members.count))")
                }

                Section {
                    if tools.isLoadingNodes && tools.availableNodes.isEmpty {
                        HStack {
                            ProgressView().scaleEffect(0.8)
                            Text("Собираю серверы…").font(.footnote).foregroundStyle(.secondary)
                        }
                    } else if available.isEmpty {
                        Text(query.isEmpty ? "Список серверов пуст — потяните вниз."
                                           : "Совпадений нет")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(available) { node in
                        Button {
                            pick(node.name)
                        } label: {
                            row(name: node.name,
                                detail: node.type.isEmpty ? node.sourceTitle
                                                          : "\(node.type) · \(node.sourceTitle)",
                                delay: node.delayText,
                                tint: color(node.delayTint),
                                current: node.name == fresh.now)
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    HStack {
                        Text("Все доступные серверы (\(available.count))")
                        Spacer()
                        if tools.isLoadingNodes { ProgressView().scaleEffect(0.6) }
                    }
                } footer: {
                    Text("Любой сервер отсюда встанет в группу сразу: приложение само переведёт её в ручной режим, проверит конфиг и перечитает его без перезапуска OpenClash.")
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $search, prompt: "Найти узел или страну")
            .navigationTitle(group.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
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
            .task {
                if tools.proxyGroups.isEmpty { await tools.loadProxyGroups() }
                if tools.availableNodes.isEmpty { await tools.loadAvailableNodes() }
            }
            .refreshable {
                await tools.loadProxyGroups()
                await tools.loadAvailableNodes()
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

    private var footerText: String {
        if isManual {
            return "Ручной выбор действует, пока вы не вернёте автоподбор — и только для этой группы."
        }
        if fresh.isSelector {
            return "Выбор вручную: узел будет работать, пока вы его не смените."
        }
        return "Группа выбирает узел сама. Ручной выбор включит для неё режим «select» с возможностью вернуть автоподбор."
    }

    private func row(name: String, detail: String, delay: String, tint: Color,
                     current: Bool) -> some View {
        HStack(spacing: 9) {
            Image(systemName: current ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 14))
                .foregroundStyle(current ? accent : Color.secondary.opacity(0.5))
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .font(.system(size: 13, weight: current ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if tools.workingNode == group.name {
                ProgressView().scaleEffect(0.6)
            } else {
                Text(delay)
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(tint)
            }
        }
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

    private func color(_ name: String) -> Color {
        switch name {
        case "green": return .green
        case "orange": return .orange
        case "red": return .red
        default: return .secondary
        }
    }
}

// MARK: - Редактор правил

struct RulesEditorView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var type = "DOMAIN-SUFFIX"
    @State private var value = ""
    @State private var target = "DIRECT"
    @State private var addNow = false
    @State private var working = false
    @State private var pendingDelete: ClashRule?

    private let types = ["DOMAIN-SUFFIX", "DOMAIN", "DOMAIN-KEYWORD", "IP-CIDR",
                         "GEOSITE", "GEOIP"]

    private var accent: Color { theme.accent ?? Color(red: 0.62, green: 0.44, blue: 0.98) }

    private var targets: [String] {
        var list = ["DIRECT", "REJECT"]
        list.append(contentsOf: tools.proxyGroups.map { $0.name })
        for rule in tools.clashRules where !list.contains(rule.target) {
            list.append(rule.target)
        }
        return list
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Тип", selection: $type) {
                        ForEach(types, id: \.self) { t in
                            Text(t).tag(t)
                        }
                    }
                    TextField("chatgpt.com / openai", text: $value)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(size: 13, design: .monospaced))
                    Picker("Группа", selection: $target) {
                        ForEach(targets, id: \.self) { t in
                            Text(t).tag(t)
                        }
                    }
                    Toggle("Применить сразу", isOn: $addNow)
                    Button {
                        Haptics.select()
                        Task { await addRule() }
                    } label: {
                        HStack {
                            Spacer()
                            if working {
                                ProgressView()
                            } else {
                                Label("Добавить правило", systemImage: "plus.circle.fill")
                                    .font(.system(size: 13.5, weight: .semibold))
                            }
                            Spacer()
                        }
                    }
                    .disabled(working || value.trimmingCharacters(in: .whitespaces).isEmpty)
                } header: {
                    Text("Новое правило")
                } footer: {
                    Text(addNow
                         ? "OpenClash перезапустится сразу: 5–15 секунд без VPN."
                         : "Правило запишется в файл и применится при следующем перезапуске OpenClash.")
                }

                Section("Свои правила (\(tools.clashRules.count))") {
                    if tools.clashRules.isEmpty {
                        Text("Пусто").font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(tools.clashRules) { rule in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(rule.friendlyType)
                                    .font(.system(size: 9.5, weight: .bold))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(accent.opacity(0.14), in: Capsule())
                                Spacer()
                                Text(rule.target)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(accent)
                            }
                            Text(rule.rule)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        .swipeActions(edge: .trailing) {
                            Button("Удалить", role: .destructive) {
                                Haptics.warning()
                                pendingDelete = rule
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Правила OpenClash")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .task {
                if tools.clashRules.isEmpty { await tools.loadRules() }
            }
            .confirmationDialog("Удалить правило?",
                                isPresented: Binding(
                                    get: { pendingDelete != nil },
                                    set: { if !$0 { pendingDelete = nil } }),
                                titleVisibility: .visible) {
                Button("Удалить и применить", role: .destructive) {
                    guard let rule = pendingDelete else { return }
                    pendingDelete = nil
                    Task { _ = await tools.deleteRule(rule, apply: true) }
                }
                Button("Только из файла") {
                    guard let rule = pendingDelete else { return }
                    pendingDelete = nil
                    Task { _ = await tools.deleteRule(rule, apply: false) }
                }
                Button("Отмена", role: .cancel) { pendingDelete = nil }
            } message: {
                if let rule = pendingDelete {
                    Text(rule.rule)
                }
            }
        }
    }

    private func addRule() async {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return }
        working = true
        let rule = "\(type),\(v),\(target)"
        _ = await tools.addRule(rule, apply: addNow)
        working = false
        value = ""
    }
}

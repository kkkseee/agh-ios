import SwiftUI

// MARK: - DNS-перезаписи AdGuard Home

struct RewritesView: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var domain = ""
    @State private var answer = ""
    @State private var pendingDelete: AGHRewrite?
    @State private var busy = false

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("printer.home", text: $domain)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .font(.system(size: 13, design: .monospaced))
                    TextField("192.168.8.50", text: $answer)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .font(.system(size: 13, design: .monospaced))
                    Button {
                        Haptics.select()
                        add()
                    } label: {
                        HStack {
                            Spacer()
                            if busy {
                                ProgressView()
                            } else {
                                Label("Добавить перезапись", systemImage: "plus.circle.fill")
                                    .font(.system(size: 13.5, weight: .semibold))
                            }
                            Spacer()
                        }
                    }
                    .disabled(busy || domain.isEmpty || answer.isEmpty)
                } header: {
                    Text("Новая перезапись")
                } footer: {
                    Text("AdGuard Home ответит указанным адресом вместо настоящего. Нужно для своей техники: принтер, NAS, умный дом.")
                }

                Section("Перезаписи (\(client.rewrites.count))") {
                    if client.rewrites.isEmpty {
                        Text("Пока пусто").font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(client.rewrites) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.domain)
                                .font(.system(size: 13, weight: .medium, design: .monospaced))
                            Text(item.answer)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        .swipeActions(edge: .trailing) {
                            Button("Удалить", role: .destructive) {
                                Haptics.warning()
                                pendingDelete = item
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("DNS-перезаписи")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .task { await client.loadRewrites() }
            .refreshable { await client.loadRewrites() }
            .confirmationDialog("Удалить перезапись?", isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }), titleVisibility: .visible) {
                Button("Удалить", role: .destructive) {
                    guard let item = pendingDelete else { return }
                    pendingDelete = nil
                    Task { _ = await client.deleteRewrite(item) }
                }
                Button("Отмена", role: .cancel) { pendingDelete = nil }
            } message: {
                if let item = pendingDelete {
                    Text("\(item.domain) → \(item.answer)")
                }
            }
        }
    }

    private func add() {
        busy = true
        Task {
            _ = await client.addRewrite(domain: domain, answer: answer)
            busy = false
            domain = ""
            answer = ""
        }
    }
}

// MARK: - «Почему заблокировало?»

struct WhyBlockedSheet: View {
    let domain: String
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var explain: AGHExplain?
    @State private var why: WhyResult?
    @State private var loading = true

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    verdictCard
                    routingCard
                    actionsCard
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 24)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Почему так?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .task {
                explain = await client.explain(domain: domain)
                why = await tools.whyBlockedOrRouted(domain: domain)
                loading = false
            }
        }
    }

    private var verdictCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                Image(systemName: explain?.blocked == true ? "hand.raised.fill" : "checkmark.shield.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(explain?.blocked == true ? Color.red : Color.green)
                VStack(alignment: .leading, spacing: 1) {
                    Text(domain)
                        .font(.system(size: 14, weight: .semibold, design: .monospaced))
                        .lineLimit(2)
                    Text(loading ? "Проверяю AdGuard Home…"
                                 : (explain?.blocked == true ? "Домен блокируется" : "Домен не заблокирован"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            if let explain, !loading {
                InfoRow(name: "Причина", value: reasonText(explain.reason))
                if let filter = explain.filterName {
                    InfoRow(name: "Список", value: filter, tint: .red)
                }
                if let rule = explain.ruleText, !rule.isEmpty {
                    InfoRow(name: "Правило", value: rule, mono: true)
                }
                if !explain.clients.isEmpty {
                    InfoRow(name: "Кто спрашивал", value: explain.clients.prefix(3).joined(separator: ", "))
                }
                if !explain.answers.isEmpty {
                    InfoRow(name: "Ответ", value: explain.answers.prefix(2).joined(separator: ", "), mono: true)
                }
            }
            if loading { SkeletonRow(height: 30) }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private func reasonText(_ reason: String) -> String {
        switch reason {
        case "FilteredBlackList": return "правило списка блокировки"
        case "FilteredSafeBrowsing": return "Safe Browsing"
        case "FilteredParental": return "родительский контроль"
        case "FilteredSafeSearch": return "безопасный поиск"
        case "FilteredBlockedService": return "заблокированный сервис"
        case "Rewrite": return "DNS-перезапись"
        case "NotFilteredNotFound": return "домена нет (NXDOMAIN)"
        case "NotFilteredWhiteList": return "разрешён белым списком"
        case "NotFilteredError": return "ошибка резолвера"
        default: return reason
        }
    }

    private var routingCard: some View {
        GlassSection(title: "Маршрут в OpenClash", icon: "arrow.triangle.branch", tint: .purple) {
            if let why, let group = why.group, !group.isEmpty {
                InfoRow(name: "Группа", value: group, tint: .purple, mono: true)
                if let node = why.node, !node.isEmpty {
                    InfoRow(name: "Узел", value: node, mono: true)
                }
                if why.fallback == true {
                    Text("Отдельного правила нет — трафик идёт по общему MATCH.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                ForEach(Array((why.rules ?? []).enumerated()), id: \.offset) { _, rule in
                    HStack(spacing: 5) {
                        Text(rule.type)
                            .font(.system(size: 9.5, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.purple.opacity(0.14), in: Capsule())
                        Text(rule.payload.isEmpty ? "всё остальное" : rule.payload)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer()
                        Text(rule.proxy)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.purple)
                    }
                }
            } else if loading {
                SkeletonRow(height: 28)
            } else {
                Text("OpenClash не ответил — возможно, выключен.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var actionsCard: some View {
        VStack(spacing: 8) {
            if explain?.blocked == true {
                Text("Временно разрешить")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 7) {
                    ForEach([15, 60, 360], id: \.self) { minutes in
                        Button {
                            Haptics.select()
                            Task {
                                _ = await client.allowTemporarily(domain, minutes: minutes)
                                dismiss()
                            }
                        } label: {
                            Text(minutes < 60 ? "\(minutes) мин" : "\(minutes / 60) ч")
                                .font(.system(size: 12, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .foregroundStyle(.green)
                                .glassPill(tint: .green)
                        }
                        .buttonStyle(.plain)
                    }
                }
                Button {
                    Haptics.warning()
                    Task {
                        await client.toggleBlockDomain(domain, block: false)
                        dismiss()
                    }
                } label: {
                    Text("Разрешить навсегда")
                        .font(.system(size: 12.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .foregroundStyle(.white)
                        .background(Color.green.opacity(0.82),
                                    in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    Haptics.warning()
                    Task {
                        await client.toggleBlockDomain(domain, block: true)
                        dismiss()
                    }
                } label: {
                    Text("Заблокировать домен")
                        .font(.system(size: 12.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .foregroundStyle(.white)
                        .background(Color.red.opacity(0.82),
                                    in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            Text("Временное разрешение добавляет правило @@||домен^ и снимает его автоматически по таймеру — или сразу, в списке ниже.")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .glassCard(corner: 18, padding: 0)
    }
}

// MARK: - Временные разрешения (карточка на экране управления)

struct TempAllowListCard: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var theme: ThemeSettings

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    var body: some View {
        if !client.tempRules.isEmpty {
            GlassSection(title: "Временные разрешения", icon: "clock.badge.checkmark", tint: .green) {
                ForEach(client.tempRules) { item in
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.shield")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.green)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.domain)
                                .font(.system(size: 12, weight: .medium, design: .monospaced))
                                .lineLimit(1)
                            Text("осталось \(item.leftText)")
                                .font(.system(size: 9.5).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            Haptics.warning()
                            Task { _ = await client.cancelTempRule(item) }
                        } label: {
                            Text("Снять")
                                .font(.system(size: 10, weight: .bold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .foregroundStyle(.red)
                                .glassPill(tint: .red)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 2)
                }
            }
            .task { client.loadTempRulesIfNeeded() }
        }
    }
}

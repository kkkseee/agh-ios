import SwiftUI

// MARK: - v5.2 (build 43): «Маршрут домена» в стиле V5
//
// В v4.2.4 «Маршрут в 1 тап» открывал `DomainRouteSheet` — обычный `List`
// с секциями «Готовые направления» / «Все группы OpenClash». Действие то же
// (правило DOMAIN-SUFFIX в рабочий конфиг), но окно читалось как чужое.
//
// Здесь тот же выбор в виде V5: домен и текущий маршрут сверху, быстрые
// направления чипами (напрямую, свои группы, блокировка), ниже — все группы
// OpenClash с их текущим узлом. «Убрать свой маршрут» — там же, где появился.
// Старый `DomainRouteSheet` остался для классического интерфейса.

struct V5DomainRouteSheet: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    let domain: String

    @State private var confirmBlock = false

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }
    private var saved: DomainRouteEntry? { tools.savedRoute(for: domain) }

    private var groups: [DomainTargetOption] {
        guard let list = tools.domainTargets?.targets else { return [] }
        return list.filter { $0.type != nil }
    }

    private struct QuickTarget: Identifiable {
        let name: String
        let title: String
        let tint: Color
        var id: String { name }
    }

    private var quick: [QuickTarget] {
        var rows: [QuickTarget] = [QuickTarget(name: "DIRECT", title: "Напрямую", tint: .green)]
        for name in ["X-Twitter", "YouTube", "Torrent-Group", "Tunnel-AWG"] {
            if groups.contains(where: { $0.name == name }) {
                rows.append(QuickTarget(name: name, title: name, tint: .blue))
            }
        }
        return rows
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    headerCard
                    quickCard
                    groupsCard
                    if saved != nil {
                        removeCard
                    }
                    note
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, 26)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Маршрут домена")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .task {
                if tools.domainTargets == nil { await tools.loadDomainTargets() }
            }
            .confirmationDialog("Заблокировать \(domain)?",
                                isPresented: $confirmBlock, titleVisibility: .visible) {
                Button("В REJECT", role: .destructive) { apply("REJECT") }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Домен перестанет открываться на всех устройствах дома и в VPN.")
            }
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 9) {
                DomainIconView(domain: domain, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(domain)
                        .font(.system(size: 13.5, weight: .bold, design: .monospaced))
                        .lineLimit(2)
                    if let saved {
                        Text("сейчас: \(saved.target)")
                            .font(.system(size: 10))
                            .foregroundStyle(accent)
                    } else {
                        Text("своего правила нет — работает общий маршрут")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 4)
            }
            if let saved {
                Text(saved.rule)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private var quickCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            ToolSectionHeader(title: "Готовые направления", icon: "arrow.triangle.branch", tint: accent)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(quick) { item in
                        targetChip(name: item.name, title: item.title, tint: item.tint,
                                   icon: item.name == "DIRECT" ? "arrow.right.circle.fill" : "arrow.triangle.branch")
                    }
                    targetChip(name: "REJECT", title: "Заблокировать", tint: .red,
                               icon: "hand.raised.fill") {
                        confirmBlock = true
                    }
                }
                .padding(.vertical, 1)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private func targetChip(name: String, title: String, tint: Color, icon: String,
                            action: (() -> Void)? = nil) -> some View {
        Button {
            Haptics.select()
            if let action {
                action()
            } else {
                apply(name)
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                if saved?.target == name {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8.5, weight: .bold))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .foregroundStyle(tint)
            .glassPill(tint: tint, active: saved?.target == name)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var groupsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ToolSectionHeader(title: "Все группы OpenClash", icon: "square.stack.3d.up", tint: .blue)
                Spacer(minLength: 4)
                Text("\(groups.count)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if tools.isLoadingDomainTargets && groups.isEmpty {
                HStack(spacing: 6) {
                    ProgressView().scaleEffect(0.65)
                    Text("Читаю группы с роутера…")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            } else if groups.isEmpty {
                Text("Группы не пришли — проверьте OpenClash на роутере.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(groups) { group in
                    Button {
                        apply(group.name)
                    } label: {
                        HStack(spacing: 7) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(group.name)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                if let now = group.now, !now.isEmpty {
                                    Text("сейчас: \(now)")
                                        .font(.system(size: 9, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 4)
                            if saved?.target == group.name {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 12))
                                    .foregroundStyle(accent)
                            }
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: .blue, padding: 0)
    }

    private var removeCard: some View {
        Button {
            Haptics.warning()
            Task {
                let ok = await tools.removeDomainRoute(domain)
                if ok { dismiss() }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "trash")
                    .font(.system(size: 11, weight: .semibold))
                Text("Убрать свой маршрут")
                    .font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .foregroundStyle(.red)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .glassCard(corner: 16, tint: .red, padding: 0)
    }

    private var note: some View {
        Text("Правило DOMAIN-SUFFIX попадёт в рабочий конфиг и свой список: обновление подписки его не сотрёт. Проверка clash_meta и откат — на роутере.")
            .font(.system(size: 9.5))
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 2)
    }

    private func apply(_ target: String) {
        Haptics.select()
        Task {
            let ok = await tools.routeDomain(domain, target: target)
            if ok { dismiss() }
        }
    }
}

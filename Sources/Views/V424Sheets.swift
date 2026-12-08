import SwiftUI

// MARK: - v4.2.4: маршрут домена в один тап

/// Лист «куда отправить домен»: свои группы OpenClash, DIRECT и блокировка.
struct DomainRouteSheet: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    let domain: String

    @State private var picked: String?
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
            List {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(domain)
                            .font(.system(size: 15, weight: .bold))
                        if let saved {
                            Text("сейчас: \(saved.target)")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        } else {
                            Text("своего правила нет — работает общий маршрут")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }

                Section("Готовые направления") {
                    ForEach(quick) { item in
                        Button {
                            apply(item.name)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: item.name == "DIRECT"
                                      ? "arrow.right.circle.fill" : "arrow.triangle.branch")
                                    .foregroundStyle(item.tint)
                                Text(item.title).foregroundStyle(.primary)
                                Spacer()
                                if saved?.target == item.name {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(item.tint)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    Button {
                        confirmBlock = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "hand.raised.fill").foregroundStyle(.red)
                            Text("Заблокировать").foregroundStyle(.primary)
                            Spacer()
                            if saved?.target == "REJECT" {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.red)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Section("Все группы OpenClash") {
                    if tools.isLoadingDomainTargets && groups.isEmpty {
                        HStack(spacing: 6) {
                            ProgressView().scaleEffect(0.6)
                            Text("Читаю группы с роутера…")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                    ForEach(groups) { group in
                        Button {
                            apply(group.name)
                        } label: {
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(group.name).foregroundStyle(.primary)
                                    if let now = group.now, !now.isEmpty {
                                        Text("сейчас: \(now)")
                                            .font(.system(size: 9.5))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                                if saved?.target == group.name {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(accent)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }

                if saved != nil {
                    Section {
                        Button(role: .destructive) {
                            Task {
                                let ok = await tools.removeDomainRoute(domain)
                                if ok { dismiss() }
                            }
                        } label: {
                            Label("Убрать свой маршрут", systemImage: "trash")
                        }
                    }
                }

                Section {
                    Text("Правило DOMAIN-SUFFIX попадёт в рабочий конфиг и свой список: обновление подписки его не сотрёт. Проверка clash_meta и откат — на роутере.")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                }
            }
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
            .confirmationDialog("Заблокировать \(domain)?", isPresented: $confirmBlock,
                                titleVisibility: .visible) {
                Button("В REJECT", role: .destructive) { apply("REJECT") }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Домен перестанет открываться на всех устройствах дома и в VPN.")
            }
        }
    }

    private func apply(_ target: String) {
        Haptics.select()
        Task {
            let ok = await tools.routeDomain(domain, target: target)
            if ok { dismiss() }
        }
    }
}

// MARK: - Таймер сна из быстрой плитки

struct SleepTimerSheet: View {
    @ObservedObject private var player = MediaPlayer.shared
    @Environment(\.dismiss) private var dismiss

    private let options: [(String, MediaPlayer.SleepOption?)] = [
        ("15 минут", .minutes(15)),
        ("30 минут", .minutes(30)),
        ("45 минут", .minutes(45)),
        ("60 минут", .minutes(60)),
        ("До конца трека", .endOfTrack),
        ("Выключить", nil)
    ]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let text = player.sleepText {
                        Label("Осталось: \(text)", systemImage: "moon.zzz.fill")
                            .foregroundStyle(.indigo)
                    } else {
                        Text("Таймер сна выключен")
                            .foregroundStyle(.secondary)
                    }
                }
                Section("Когда остановить музыку") {
                    ForEach(Array(options.enumerated()), id: \.offset) { _, pair in
                        let title = pair.0
                        let option = pair.1
                        Button {
                            player.setSleep(option)
                            dismiss()
                        } label: {
                            HStack {
                                Text(title).foregroundStyle(.primary)
                                Spacer()
                                if option == nil, player.sleepActive == false {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle("Таймер сна")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Режим отъезда и авто-доктор листами (из быстрых плиток)

struct TravelModeSheet: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    TravelModeCard()
                        .environmentObject(tools)
                        .environmentObject(theme)
                    knownCard
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .background(AuroraBackground(accent: .teal).opacity(0.9))
            .navigationTitle("Режим отъезда")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .task { await tools.loadTravel() }
        }
    }

    private var known: [TravelKnown] {
        guard let list = tools.travel?.known else { return [] }
        return list
    }

    private var knownCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "checkmark.shield")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.green)
                Text("Доверенные устройства")
                    .font(.system(size: 12, weight: .bold))
                Spacer()
                Text("\(tools.travel?.known?.count ?? 0)")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(known.prefix(30))) { item in
                HStack(spacing: 8) {
                    Image(systemName: "wifi")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .frame(width: 14)
                    Text(item.name?.isEmpty == false ? (item.name ?? "") : item.mac)
                        .font(.system(size: 11))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(item.ip ?? "")
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundStyle(.tertiary)
                    Button {
                        Haptics.warning()
                        Task { await tools.blockTravelDevice(item.mac) }
                    } label: {
                        Image(systemName: "hand.raised")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.orange)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 2)
            }
            if known.isEmpty {
                Text("Список пуст: включите режим, когда все устройства дома.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
        .glassCard(corner: 16)
    }
}

struct DoctorSheet: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    ProxyDoctorCard()
                        .environmentObject(tools)
                        .environmentObject(theme)
                    groupsCard
                    restartsCard
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .background(AuroraBackground(accent: .green).opacity(0.9))
            .navigationTitle("Авто-доктор")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .task { await tools.loadDoctor() }
        }
    }

    private var groups: [DoctorGroup] {
        guard let list = tools.doctor?.groups else { return [] }
        return list
    }

    private var restarts: [DoctorRestart] {
        guard let list = tools.doctor?.restarts else { return [] }
        return list
    }

    private var groupsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Группы OpenClash сейчас")
                .font(.system(size: 11.5, weight: .bold))
            ForEach(groups) { group in
                HStack(spacing: 8) {
                    Circle()
                        .fill((group.ok ?? false) ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                    Text(group.name)
                        .font(.system(size: 11.5))
                    Spacer()
                    Text(group.delay.map { "\($0) мс" } ?? (group.error ?? "нет ответа"))
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle((group.ok ?? false) ? Color.secondary : Color.orange)
                }
                .padding(.vertical, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(corner: 16)
    }

    private var restartsCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("История перезапусков")
                .font(.system(size: 11.5, weight: .bold))
            let list = restarts
            if list.isEmpty {
                Text("За сутки перезапусков не было.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(list.reversed()) { item in
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 9))
                            .foregroundStyle(.orange)
                        Text(item.reason ?? "—")
                            .font(.system(size: 10.5))
                        Spacer()
                        Text(timeText(item.ts))
                            .font(.system(size: 9.5).monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(corner: 16)
    }

    private func timeText(_ ts: Int) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(ts))
        let fmt = DateFormatter()
        fmt.dateFormat = "dd.MM HH:mm"
        return fmt.string(from: date)
    }
}

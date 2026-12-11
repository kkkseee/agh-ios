import SwiftUI

// MARK: - v5.0.2: настоящий Wi-Fi-журнал с роутера
//
// Build 40 сделал серверную часть: `/cgi-bin/wifi_events` отдаёт «кто в Wi-Fi»
// (снимок hostapd через ubus) и ленту событий connect / disconnect / deauth.
// Здесь только экран: снимок клиентов, лента, поллинг с `since` и честные
// пустые состояния. Ничего не выдумываем: чего роутер не прислал — того нет.

struct WiFiJournalV5View: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss

    @State private var showInitial = false
    @State private var lastLoadedAt: Date?
    @State private var refreshBusy = false

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }
    private var journal: WifiJournalResponse? { tools.wifiJournal }

    /// Лента: без первичного снимка (`src:"init"`) и без дублей одного события.
    private var feed: [WifiJournalEvent] {
        let all = journal?.events ?? []
        let real = all.filter { showInitial || !$0.isInitialSnapshot }
        return ToolsClient.uniqueEvents(real)
    }

    private var hiddenInitialCount: Int {
        (journal?.events ?? []).filter { $0.isInitialSnapshot }.count
    }

    private var clients: [WifiJournalClient] {
        (journal?.clients ?? []).sorted {
            $0.shownName.localizedCaseInsensitiveCompare($1.shownName) == .orderedAscending
        }
    }

    private var collectorDate: Date? {
        guard let updated = journal?.updated, updated > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(updated))
    }

    /// Сборщик молчит больше трёх минут — журнал не пополняется.
    private var collectorStale: Bool {
        guard let collectorDate else { return false }
        return Date().timeIntervalSince(collectorDate) > 180
    }

    var body: some View {
        NavigationStack {
            List {
                clientsSection
                feedSection
                footerSection
            }
            .miniPlayerInset()
            .glassListBackground()
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .refreshable { await refresh(full: true) }
            .task(id: scenePhase) { await pollLoop() }
            .navigationTitle("Журнал Wi-Fi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }
    }

    // MARK: - Кто в Wi-Fi

    @ViewBuilder
    private var clientsSection: some View {
        Section {
            if clients.isEmpty {
                emptyRow(icon: "wifi.slash",
                         title: tools.isLoadingWifiJournal ? "Спрашиваю роутер…" : "Роутер не отдал список клиентов",
                         text: journal?.pollOk == false
                            ? "hostapd не ответил на опрос — список может быть неполным. Повторите через минуту."
                            : "Никого нет в Wi-Fi или снимок ещё не собрался.")
            } else {
                ForEach(clients) { client in
                    clientRow(client)
                }
            }
        } header: {
            HStack(spacing: 6) {
                Image(systemName: "wifi")
                Text("Кто в Wi-Fi · \(clients.count)")
            }
        } footer: {
            if let journal, journal.pollOk == false {
                Text("Опрос hostapd не удался — список мог остаться с прошлой минуты.")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        }
    }

    private func clientRow(_ client: WifiJournalClient) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(client.shownName)
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(1)

                HStack(spacing: 5) {
                    if !client.bandLabel.isEmpty { BandBadge(band: client.bandLabel) }
                    if let ssid = client.ssid, !ssid.isEmpty {
                        Text(ssid)
                            .font(.system(size: 10.5, weight: .medium))
                            .lineLimit(1)
                    }
                    if let ip = client.ip, !ip.isEmpty {
                        Text(ip)
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 4) {
                    Text(client.mac.lowercased())
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                    if let forLabel = client.connectedFor {
                        Text("· подключён \(forLabel)")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            Spacer(minLength: 6)

            VStack(alignment: .trailing, spacing: 3) {
                SignalBars(dbm: client.signal.map(Double.init))
                if let signal = client.signal {
                    Text("\(signal) dBm")
                        .font(.system(size: 9, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 1)
        .contextMenu {
            Button {
                UIPasteboard.general.string = client.mac
                Haptics.success()
            } label: {
                Label("Скопировать MAC", systemImage: "doc.on.doc")
            }
            if let ip = client.ip, !ip.isEmpty {
                Button {
                    UIPasteboard.general.string = ip
                    Haptics.success()
                } label: {
                    Label("Скопировать IP", systemImage: "number")
                }
            }
        }
    }

    // MARK: - Лента событий

    @ViewBuilder
    private var feedSection: some View {
        Section {
            if feed.isEmpty {
                emptyRow(icon: "clock.badge.questionmark",
                         title: "Журнал пока пуст",
                         text: hiddenInitialCount > 0
                            ? "Это не ошибка: при первом запуске журнал записал \(hiddenInitialCount) устройств, которые уже были подключены. Настоящие события появятся при первом подключении или отключении."
                            : "Сборщик на роутере запускается раз в минуту. Как только кто-то подключится или отключится, событие появится здесь.")
            } else {
                ForEach(feed) { event in
                    feedRow(event)
                }
            }
        } header: {
            HStack(spacing: 6) {
                Image(systemName: "list.bullet")
                Text("События · \(feed.count)")
                Spacer(minLength: 0)
                if hiddenInitialCount > 0 {
                    Button {
                        Haptics.tap()
                        showInitial.toggle()
                    } label: {
                        Text(showInitial ? "скрыть снимок" : "показать снимок")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(accent)
                    .textCase(nil)
                }
            }
        }
    }

    private func feedRow(_ event: WifiJournalEvent) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: event.icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(color(for: event))
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(event.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(color(for: event))
                    if event.isInitialSnapshot {
                        Text("снимок")
                            .font(.system(size: 8.5, weight: .bold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.secondary.opacity(0.15), in: Capsule())
                            .foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 5) {
                    Text(event.shownName)
                        .font(.system(size: 11.5))
                        .lineLimit(1)
                    if !event.bandLabel.isEmpty { BandBadge(band: event.bandLabel) }
                    if let from = event.fromIface, !from.isEmpty, let to = event.iface {
                        Text("\(ifaceLabel(from)) → \(ifaceLabel(to))")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                    }
                }
                if event.event == "deauth", let reason = event.reason, !reason.isEmpty {
                    Text(reason)
                        .font(.system(size: 10))
                        .foregroundStyle(.red.opacity(0.85))
                        .lineLimit(2)
                }
                HStack(spacing: 5) {
                    if let date = event.date {
                        Text(ToolFormat.dayTime(date))
                            .font(.system(size: 9.5).monospacedDigit())
                    }
                    if let ip = event.ip, !ip.isEmpty {
                        Text(ip)
                            .font(.system(size: 9.5, design: .monospaced))
                    }
                }
                .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
            if let signal = event.signal {
                SignalBars(dbm: Double(signal))
                    .padding(.top, 2)
            }
        }
        .padding(.vertical, 1)
    }

    private func color(for event: WifiJournalEvent) -> Color {
        switch event.event {
        case "connect": return .green
        case "disconnect": return .orange
        case "deauth": return .red
        default: return .teal
        }
    }

    private func ifaceLabel(_ iface: String) -> String {
        switch iface {
        case "ra0": return "2.4G"
        case "rai0": return "5G"
        case "rax0": return "6G"
        default: return iface
        }
    }

    // MARK: - Подвал и состояния

    private var footerSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                if collectorStale, let collectorDate {
                    Label("Журнал не обновляется с \(ToolFormat.time(collectorDate)) — сборщик на роутере молчит.",
                          systemImage: "exclamationmark.triangle")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.orange)
                }
                if journal?.updated == 0 {
                    Label("Сборщик журнала ещё ни разу не запускался.",
                          systemImage: "hourglass")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 6) {
                    if refreshBusy || tools.isLoadingWifiJournal {
                        ProgressView().controlSize(.mini)
                    }
                    Text(updatedLabel)
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button {
                        Haptics.tap()
                        Task { await refresh(full: true) }
                    } label: {
                        Text("Обновить")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                    .buttonStyle(.plain)
                }
                Text("Роутер сам собирает журнал раз в минуту: hostapd через ubus плюс строки его лога. Экран догружает только новое (since) каждые 20 секунд. Пока журнал работает — это история подключений, отключений и причин, по которым роутер выкинул устройство.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 2)
        }
    }

    private var updatedLabel: String {
        if let lastLoadedAt {
            return "обновлено \(ToolFormat.time(lastLoadedAt))"
        }
        return "ещё не обновлялось"
    }

    private func emptyRow(icon: String, title: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(text)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
    }

    // MARK: - Опрос

    private func refresh(full: Bool) async {
        refreshBusy = true
        defer { refreshBusy = false }
        let ok = await tools.loadWifiJournal(since: full ? nil : tools.wifiJournalLastEpoch,
                                            limit: 200)
        if ok { lastLoadedAt = Date() }
    }

    /// Первая загрузка и дальше каждые 20 секунд «только новое» (`since`).
    /// В фоне (scenePhase != .active) запросов нет.
    private func pollLoop() async {
        guard scenePhase == .active else { return }
        if journal == nil {
            await refresh(full: true)
        }
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            if Task.isCancelled { break }
            await refresh(full: false)
        }
    }
}

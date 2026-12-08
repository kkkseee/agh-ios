import SwiftUI

// MARK: - v4.2.4: полноценный экран qBittorrent

/// Список раздач с прогрессом и скоростью, пауза/старт, удаление с файлами и без,
/// общий лимит скорости и пауза всех раздач — без WebUI в браузере.
struct QbitBoardView: View {
    @EnvironmentObject var router: RouterClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var deleteTarget: QbitList.Torrent?
    @State private var showLimits = false
    @State private var user = ""
    @State private var pass = ""
    @State private var loggingIn = false

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }
    private var list: QbitList? { router.torrents }
    private var torrents: [QbitList.Torrent] {
        guard let list, let rows = list.torrents else { return [] }
        return rows
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    if router.qbitAuthRequired {
                        loginCard
                    }
                    summaryCard
                    speedCard
                    if !router.qbitBanned && !router.qbitAuthRequired {
                        torrentsCard
                    }
                    if let msg = router.message {
                        Text(msg)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 26)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("qBittorrent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            Task { await router.torrentAll(paused: true) }
                        } label: { Label("Все на паузу", systemImage: "pause.fill") }
                        Button {
                            Task { await router.torrentAll(paused: false) }
                        } label: { Label("Запустить все", systemImage: "play.fill") }
                        Divider()
                        Button {
                            Task { await router.torrentCleanup(deleteFiles: false) }
                        } label: { Label("Убрать завершённые", systemImage: "checkmark.circle") }
                        Button {
                            Task { await router.loadTorrents() }
                        } label: { Label("Обновить", systemImage: "arrow.clockwise") }
                    } label: {
                        if router.isLoadingTorrents {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "ellipsis.circle")
                        }
                    }
                }
            }
            .task {
                if router.torrents == nil { await router.loadTorrents() }
            }
            .refreshable { await router.loadTorrents() }
            .confirmationDialog("Удалить раздачу?",
                                isPresented: Binding(get: { deleteTarget != nil },
                                                     set: { if !$0 { deleteTarget = nil } }),
                                titleVisibility: .visible) {
                if let torrent = deleteTarget {
                    Button("Удалить с файлами", role: .destructive) {
                        let hash = torrent.hash
                        deleteTarget = nil
                        Task { await router.torrentAction("delete", hash: hash, deleteFiles: true) }
                    }
                    Button("Убрать из списка") {
                        let hash = torrent.hash
                        deleteTarget = nil
                        Task { await router.torrentAction("delete", hash: hash, deleteFiles: false) }
                    }
                }
                Button("Отмена", role: .cancel) { deleteTarget = nil }
            } message: {
                Text("«С файлами» освободит место на SSD, «из списка» оставит скачанное.")
            }
            .sheet(isPresented: $showLimits) {
                QbitLimitsSheet()
                    .environmentObject(router)
                    .presentationDetents([.height(260)])
            }
        }
    }

    // MARK: - вход

    private var loginCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Вход в qBittorrent WebUI", systemImage: "key.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.orange)
            Text("Пароль придуман в qBittorrent (порт 8090). Он хранится на роутере, на телефон пароль не попадает.")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField("Логин", text: $user)
                .textFieldStyle(.roundedBorder)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            SecureField("Пароль", text: $pass)
                .textFieldStyle(.roundedBorder)
            Button {
                loggingIn = true
                Task {
                    _ = await router.qbitLogin(username: user, password: pass)
                    pass = ""
                    loggingIn = false
                }
            } label: {
                HStack(spacing: 6) {
                    if loggingIn { ProgressView().tint(.white).controlSize(.small) }
                    Text("Войти").font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(accent.gradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(user.isEmpty || pass.isEmpty || loggingIn)
            if let err = router.qbitLoginError {
                Text(err).font(.system(size: 10)).foregroundStyle(.red)
            }
        }
        .glassCard(tint: .orange)
    }

    // MARK: - сводка

    private var summaryCard: some View {
        let down = list?.dl_speed ?? 0
        let up = list?.up_speed ?? 0
        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Раздач")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                    Text("\(list?.count ?? torrents.count)")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.down").font(.system(size: 9, weight: .bold))
                        Text(rate(down)).font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                    }
                    .foregroundStyle(.blue)
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up").font(.system(size: 9, weight: .bold))
                        Text(rate(up)).font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                    }
                    .foregroundStyle(.green)
                }
            }
            HStack(spacing: 6) {
                Circle()
                    .fill((list?.connection_status ?? "") == "connected" ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)
                Text(connectionText)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                Spacer()
                if let dl = list?.dl_limit, dl > 0 {
                    Text("лимит \(rate(dl))")
                        .font(.system(size: 9).monospacedDigit())
                        .foregroundStyle(.orange)
                }
            }
        }
        .glassCard(tint: accent)
    }

    private var connectionText: String {
        if router.qbitBanned { return "IP забанен qBittorrent — подождите 15 минут" }
        if router.qbitAuthRequired { return "нужен вход в WebUI" }
        switch list?.connection_status ?? "" {
        case "connected": return "сеть подключена"
        case "firewalled": return "за файрволом (DHT может работать медленнее)"
        case "disconnected": return "нет подключения"
        default: return "нет данных"
        }
    }

    // MARK: - лимит скорости

    private var speedCard: some View {
        HStack(spacing: 10) {
            Image(systemName: "speedometer")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text("Лимит скорости")
                    .font(.system(size: 12, weight: .semibold))
                Text(list?.speed_mode == true ? "включён" : "выключен — полная скорость")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button {
                Haptics.tap()
                showLimits = true
            } label: {
                Text("Свои")
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .foregroundStyle(.orange)
                    .glassPill(tint: .orange, active: false)
            }
            .buttonStyle(.plain)
            Toggle("", isOn: Binding(
                get: { list?.speed_mode ?? false },
                set: { value in Task { await router.setQbitSpeedMode(value) } }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
            .tint(.orange)
        }
        .glassCard(corner: 16)
    }

    // MARK: - список

    private var torrentsCard: some View {
        VStack(spacing: 0) {
            if torrents.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 20))
                        .foregroundStyle(.secondary)
                    Text(router.isLoadingTorrents ? "Читаю раздачи…" : "Раздач нет")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 22)
            } else {
                ForEach(torrents) { torrent in
                    row(torrent)
                    if torrent.id != torrents.last?.id {
                        Divider().opacity(0.25).padding(.leading, 12)
                    }
                }
            }
        }
        .glassCard(corner: 18, padding: 0)
    }

    private func row(_ torrent: QbitList.Torrent) -> some View {
        let state = torrent.state ?? ""
        let paused = state.lowercased().contains("paused") || state.lowercased().contains("stopped")
        let working = router.workingTorrent == torrent.hash
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(torrent.name)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(2)
                    .foregroundStyle(.primary)
                Spacer(minLength: 4)
                if working {
                    ProgressView().scaleEffect(0.55).frame(width: 14, height: 14)
                } else {
                    Menu {
                        Button {
                            Task {
                                await router.torrentAction(paused ? "resume" : "pause",
                                                           hash: torrent.hash)
                            }
                        } label: {
                            Label(paused ? "Запустить" : "Пауза",
                                  systemImage: paused ? "play.fill" : "pause.fill")
                        }
                        Button {
                            UIPasteboard.general.string = torrent.hash
                            Haptics.success()
                        } label: { Label("Скопировать хэш", systemImage: "doc.on.doc") }
                        Divider()
                        Button(role: .destructive) {
                            deleteTarget = torrent
                        } label: { Label("Удалить", systemImage: "trash") }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 22)
                    }
                }
            }
            ProgressView(value: min(1, max(0, (torrent.progress ?? 0) / 100)))
                .tint(progressColor(torrent))
                .scaleEffect(x: 1, y: 0.7, anchor: .center)
            HStack(spacing: 8) {
                Text(list?.states_ru?[torrent.hash]
                     ?? (state.isEmpty ? "—" : state))
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(progressColor(torrent))
                    .lineLimit(1)
                Text(String(format: "%.1f%%", torrent.progress ?? 0))
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundStyle(.secondary)
                if (torrent.dlspeed ?? 0) > 0 {
                    Text("↓ " + rate(torrent.dlspeed ?? 0))
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundStyle(.blue)
                }
                if (torrent.upspeed ?? 0) > 0 {
                    Text("↑ " + rate(torrent.upspeed ?? 0))
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundStyle(.green)
                }
                Spacer(minLength: 2)
                Text(etaText(torrent))
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private func progressColor(_ torrent: QbitList.Torrent) -> Color {
        if (torrent.progress ?? 0) >= 100 { return .green }
        let state = (torrent.state ?? "").lowercased()
        if state.contains("paused") { return .secondary }
        if state.contains("error") || state.contains("missing") { return .red }
        return accent
    }

    private func etaText(_ torrent: QbitList.Torrent) -> String {
        let eta = Int(torrent.eta ?? 0)
        if (torrent.progress ?? 0) >= 100 { return size(torrent.size ?? 0) }
        if eta <= 0 || eta >= 8640000 { return size(torrent.size ?? 0) }
        let h = eta / 3600
        let m = (eta % 3600) / 60
        if h > 0 { return "\(h) ч \(m) мин" }
        return "\(max(1, m)) мин"
    }

    private func size(_ bytes: Double) -> String {
        var value = bytes
        for unit in ["Б", "КБ", "МБ", "ГБ", "ТБ"] {
            if value < 1024 || unit == "ТБ" {
                return unit == "Б" ? String(format: "%.0f Б", value) : String(format: "%.1f %@", value, unit)
            }
            value /= 1024
        }
        return "—"
    }

    private func rate(_ bytesPerSecond: Double) -> String {
        size(bytesPerSecond) + "/с"
    }
}

// MARK: - Свои лимиты скорости

struct QbitLimitsSheet: View {
    @EnvironmentObject var router: RouterClient
    @Environment(\.dismiss) private var dismiss

    @State private var download = 0.0
    @State private var upload = 0.0

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                slider(title: "Скачивание", value: $download, tint: .blue)
                slider(title: "Раздача", value: $upload, tint: .green)
                Text("0 — без ограничения. Лимит вступает в силу сразу и живёт в qBittorrent.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    Task {
                        let ok = await router.setQbitLimits(downloadKB: Int(download),
                                                            uploadKB: Int(upload))
                        if ok { dismiss() }
                    }
                } label: {
                    Text("Применить")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(Color.orange.gradient,
                                    in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(16)
            .navigationTitle("Лимит скорости")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .onAppear {
                download = Double((router.torrents?.dl_limit ?? 0) / 1024)
                upload = Double((router.torrents?.up_limit ?? 0) / 1024)
            }
        }
    }

    private func slider(title: String, value: Binding<Double>, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.system(size: 11, weight: .semibold))
                Spacer()
                Text(value.wrappedValue <= 0 ? "без лимита"
                     : "\(Int(value.wrappedValue)) КБ/с")
                    .font(.system(size: 11, weight: .bold).monospacedDigit())
                    .foregroundStyle(tint)
            }
            Slider(value: value, in: 0...20480, step: 256)
                .tint(tint)
        }
    }
}

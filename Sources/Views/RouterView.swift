import SwiftUI
import UIKit

enum RouterNodeFilter: String, CaseIterable, Identifiable {
    case all
    case torrent
    case xhttp
    case hysteria

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "Все"
        case .torrent: return "Torrent"
        case .xhttp: return "XHTTP"
        case .hysteria: return "Hysteria2"
        }
    }

    func matches(_ node: XraySubs.Node) -> Bool {
        let name = node.name.lowercased()
        switch self {
        case .all:
            return true
        case .torrent:
            return name.contains("torrent")
        case .xhttp:
            return (node.transport ?? "").lowercased() == "xhttp" || name.contains("xhttp")
        case .hysteria:
            return (node.proto ?? "").lowercased().contains("hysteria") || name.contains("hy2")
        }
    }
}

enum RouterSection: String, CaseIterable, Identifiable {
    case status
    case openclash
    case xray
    case torrents

    var id: String { rawValue }

    var title: String {
        switch self {
        case .status: return "Роутер"
        case .openclash: return "OpenClash"
        case .xray: return "Xray"
        case .torrents: return "Торренты"
        }
    }

    var icon: String {
        switch self {
        case .status: return "wifi.router.fill"
        case .openclash: return "shield.lefthalf.filled"
        case .xray: return "network"
        case .torrents: return "arrow.down.circle"
        }
    }
}

struct RouterView: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var router: RouterClient
    @EnvironmentObject var theme: ThemeSettings
    @EnvironmentObject var tools: ToolsClient
    @AppStorage("router_node_filter") private var filterRaw: String = RouterNodeFilter.all.rawValue
    /// Длинные списки узлов: состояние «свернуть/развернуть» помнится между запусками.
    @AppStorage("router.openclash.collapsed") private var clashCollapsed = false
    @AppStorage("router.xray.collapsed") private var xrayCollapsed = true
    @AppStorage("router.wifi.collapsed") private var wifiCollapsed = false
    @State private var section: RouterSection = .status
    /// v6.39: прокрутка к секции в нативном списке (`SmoothListHost.scrollToID`).
    @State private var scrollTarget: String?
    @State private var scrollToken = 0

    // выбор времени для сервера OpenClash
    @State private var timerNode: String?
    @State private var timerKind: String = "clash"        // "clash" | "xray"
    @State private var showTimeDialog = false
    @State private var showCustomMinutes = false
    @State private var customMinutes = "45"
    @State private var showTempSheet = false
    @State private var tempTab: String = "clash"

    // подтверждения
    @State private var confirmReboot = false
    @State private var confirmNavidromeRescan = false
    @State private var confirmTorrRestart = false
    @State private var deleteCandidate: QbitList.Torrent?
    @State private var confirmCleanup = false
    // вход в qBittorrent WebUI
    @State private var showQbitLogin = false
    @State private var qbitUser = ""
    @State private var qbitPass = ""
    @State private var showQbitPass = false
    @State private var toolSheet: ToolSheet?
    @State private var showMagnet = false
    @State private var magnetText = ""
    // v3.3
    @State private var showSiteFix = false
    @State private var showTorrentSearch = false

    private var base: String {
        RouteManager.shared.base(for: client.config?.routerURL)
    }

    private var filter: RouterNodeFilter {
        RouterNodeFilter(rawValue: filterRaw) ?? .all
    }

    private var accent: Color {
        theme.accent ?? Color(red: 0.62, green: 0.44, blue: 0.98)
    }

    var body: some View {
        NavigationStack {
                VStack(spacing: 0) {
                    tempServerBar
                    sectionSwitcher

                    SmoothListHost(groups: routerGroups,
                                   bottomExtra: 6,
                                   scrollToID: scrollTarget,
                                   scrollToken: scrollToken)
                    .refreshable {
                        router.baseURL = base
                        await router.refreshAll()
                    }
                }
                .auroraNavigationBackground(accent: accent)
                .navigationTitle("Роутер")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            Haptics.tap()
                            Task {
                                router.baseURL = base
                                await router.refreshAll()
                            }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                }
                .task {
                    router.baseURL = base
                    tools.baseURL = base
                    if router.status == nil {
                        await router.refreshAll()
                    } else {
                        // v6.38: статус уже загружен другой вкладкой (например «Домом») —
                        // раньше из-за этого loadWifi() не вызывался вообще и «Кто сейчас в Wi-Fi»
                        // показывало 0 при 11 устройствах. Догружаем недостающие секции.
                        await router.refreshMissing()
                    }
                    if tools.devices.isEmpty {
                        await tools.loadDevices()
                        await tools.loadGuest()
                        await tools.loadPresets()
                    }
                }
                .confirmationDialog(
                    "На сколько включить сервер?",
                    isPresented: $showTimeDialog,
                    titleVisibility: .visible
                ) {
                    Button("15 минут") { applyTimer(15) }
                    Button("30 минут") { applyTimer(30) }
                    Button("1 час") { applyTimer(60) }
                    Button("3 часа") { applyTimer(180) }
                    Button("Своё время…") {
                        customMinutes = "45"
                        showCustomMinutes = true
                    }
                    Button("Навсегда") { applyTimer(0) }
                    Button("Отмена", role: .cancel) { timerNode = nil }
                } message: {
                    Text(timerNode ?? "")
                }
                .alert("Своё время (минуты)", isPresented: $showCustomMinutes) {
                    TextField("45", text: $customMinutes)
                        .keyboardType(.numberPad)
                    Button("Включить") {
                        let value = Int(customMinutes.trimmingCharacters(in: .whitespaces)) ?? 0
                        applyTimer(max(1, value))
                    }
                    Button("Отмена", role: .cancel) { timerNode = nil }
                }
                .alert("Перезагрузить роутер?", isPresented: $confirmReboot) {
                    Button("Перезагрузить", role: .destructive) {
                        Haptics.warning()
                        Task { await router.rebootRouter() }
                    }
                    Button("Отмена", role: .cancel) {}
                } message: {
                    Text("Интернет и все службы Flint 4 (AdGuard Home, OpenClash, Tailscale) пропадут на 1–2 минуты.")
                }
                .confirmationDialog("Убрать завершённые раздачи?",
                                    isPresented: $confirmCleanup,
                                    titleVisibility: .visible) {
                    Button("Убрать из списка (файлы остаются)") {
                        Haptics.warning()
                        Task { _ = await router.torrentCleanup(deleteFiles: false) }
                    }
                    Button("Убрать вместе с файлами", role: .destructive) {
                        Haptics.warning()
                        Task { _ = await router.torrentCleanup(deleteFiles: true) }
                    }
                    Button("Отмена", role: .cancel) {}
                } message: {
                    Text("Завершённые раздачи исчезнут из qBittorrent. Файлы на SSD можно оставить — тогда раздача просто уйдёт из списка.")
                }
                .confirmationDialog("Удалить торрент?",
                                    isPresented: Binding(
                                        get: { deleteCandidate != nil },
                                        set: { if !$0 { deleteCandidate = nil } }
                                    ),
                                    titleVisibility: .visible) {
                    Button("Только из списка", role: nil) {
                        if let t = deleteCandidate {
                            Haptics.warning()
                            Task { await router.torrentAction("delete", hash: t.hash, deleteFiles: false) }
                        }
                        deleteCandidate = nil
                    }
                    Button("Вместе с файлами", role: .destructive) {
                        if let t = deleteCandidate {
                            Haptics.warning()
                            Task { await router.torrentAction("delete", hash: t.hash, deleteFiles: true) }
                        }
                        deleteCandidate = nil
                    }
                    Button("Отмена", role: .cancel) { deleteCandidate = nil }
                } message: {
                    Text(deleteCandidate?.name ?? "")
                }
                .alert("Navidrome: пересканировать библиотеку?", isPresented: $confirmNavidromeRescan) {
                    Button("Пересканировать", role: nil) {
                        Haptics.select()
                        Task { await router.rescanNavidrome() }
                    }
                    Button("Отмена", role: .cancel) {}
                } message: {
                    Text("Navidrome перезапустится и просканирует папки на SSD — музыка на пару секунд прервётся.")
                }
                .alert("Перезапустить TorrServer?", isPresented: $confirmTorrRestart) {
                    Button("Перезапустить", role: nil) {
                        Haptics.select()
                        Task { await router.restartTorrServer() }
                    }
                    Button("Отмена", role: .cancel) {}
                } message: {
                    Text("Текущие загрузки в TorrServer остановятся.")
                }
                .sheet(isPresented: $showQbitLogin) {
                    qbitLoginSheet
                }
                .sheet(isPresented: $showTempSheet) {
                    tempServerSheet
                        .environmentObject(router)
                }
                .toolSheets($toolSheet)
                .sheet(isPresented: $showMagnet) {
                    magnetSheet
                }
                .sheet(isPresented: $showSiteFix) {
                    SiteFixView()
                }
                .sheet(isPresented: $showTorrentSearch) {
                    TorrentSearchView()
                        .environmentObject(router)
                }
        }
    }

    // MARK: - v6.39: «Роутер» на нативном UIKit-списке (как «Журнал»)

    /// Карточки «Роутера» — строки нативного `UITableView` (`SmoothListHost`):
    /// ячейки переиспользуются, высоты кэшируются, а переключатель секций
    /// прокручивает таблицу к нужной строке (`scrollToID`/`scrollToken`).
    ///
    /// v6.40: у каждой строки — реальная дешёвая `version` (состояние тех данных,
    /// что показывает карточка). Пока версия та же, `UITableView` не трогает
    /// ячейку (0 вызовов `UIHostingConfiguration` на пустые тики `@Published`).
    /// Карточки-структуры (`HomeScenariosCard`, `ModulesHubCard`, `SqmCard`,
    /// `PresetsRow`) сами наблюдают окружение и обновляются внутри ячейки.
    private var routerGroups: [SmoothGroup] {
        var rows: [SmoothRow] = []
        if let err = router.lastError, !err.isEmpty {
            rows.append(routerRow(id: "banner.err", version: "err|\(err)") {
                glassBanner(text: err, color: .red, icon: "exclamationmark.triangle.fill")
            })
        }
        if let msg = router.message, !msg.isEmpty {
            rows.append(routerRow(id: "banner.msg", version: "msg|\(msg)") {
                glassBanner(text: msg, color: .blue, icon: "info.circle.fill")
            })
        }
        if router.onReserve {
            rows.append(routerRow(id: "banner.reserve", version: "reserve|\(router.clashPrimary)|\(router.clashAuto)") { reserveBanner })
        }
        rows.append(routerRow(id: RouterSection.status.rawValue, version: statusVersion) { statusCard })
        rows.append(routerRow(id: "siteFix", version: "siteFix") { siteFixCard })
        rows.append(routerRow(id: "scenarios", version: "scenarios") { HomeScenariosCard() })
        rows.append(routerRow(id: "externalIP", version: externalIPVersion) { externalIPCard })
        rows.append(routerRow(id: "wifi", version: wifiVersion) { wifiCard })
        rows.append(routerRow(id: "modules", version: "modules") { ModulesHubCard(sheet: $toolSheet) })
        rows.append(routerRow(id: "sqm", version: "sqm") { SqmCard() })
        rows.append(routerRow(id: "presets", version: "presets") { PresetsRow() })
        rows.append(routerRow(id: "media", version: mediaVersion) { mediaBlock })
        rows.append(routerRow(id: "danger", version: dangerVersion) { dangerCard })
        rows.append(routerRow(id: RouterSection.openclash.rawValue, version: openClashVersion) { openClashCard })
        rows.append(routerRow(id: RouterSection.xray.rawValue, version: xrayVersion) { xrayCard })
        rows.append(routerRow(id: RouterSection.torrents.rawValue, version: torrentsVersion) { torrentsCard })
        return [SmoothGroup(id: "router", rows: rows, spacing: 14, bottomSpacing: 24)]
    }

    private func routerRow<Content: View>(id: String, version: String, @ViewBuilder content: @escaping () -> Content) -> SmoothRow {
        SmoothRow(id: id, version: version) {
            content().padding(.horizontal, 14)
        }
    }

    // MARK: v6.40: дешёвые версии карточек «Роутера»

    private var statusVersion: String {
        let s = router.status
        let services = (s?.services ?? []).map { "\($0.id)=\($0.running == true)" }.joined(separator: ",")
        return [
            "status",
            "\(router.isLoadingStatus)",
            "\(s?.router_temp_c ?? -999)",
            "\(s?.pc_online == true)",
            "\(s?.pc_temp_c ?? -999)",
            "\(s?.pc_temp_age_sec ?? -1)",
            "\(s?.router_uptime_sec ?? -1)",
            "\(s?.uptime_s ?? -1)",
            "\(s?.mem?.available_mb ?? -1)",
            "\(s?.mem?.total_mb ?? -1)",
            "\(s?.mem?.swap_free_mb ?? -1)",
            "\(s?.cpu?.percent ?? -1)",
            services,
            "\(accent)"
        ].joined(separator: "|")
    }

    private var externalIPVersion: String {
        let e = router.extIP
        return [
            "extIP", "\(router.isLoadingExtIP)",
            e?.ip ?? "", e?.country ?? "", e?.colo ?? "", e?.warp ?? "",
            "\(e?.ping_cloudflare_ms ?? -1)", "\(e?.ping_google_ms ?? -1)", "\(accent)"
        ].joined(separator: "|")
    }

    private var wifiVersion: String {
        let clients = router.wifi?.clients ?? []
        let sig = clients.map { "\($0.id):\($0.shownName):\($0.ip):\($0.band ?? ""):\($0.signal_dbm ?? 0):\($0.wired == true)" }.joined(separator: ";")
        return [
            "wifi", "\(router.isLoadingWifi)", "\(wifiCollapsed)", countsText,
            router.wifi == nil ? "nil" : "ok", router.lastError ?? "", sig
        ].joined(separator: "|")
    }

    private var mediaVersion: String {
        let navi = router.media?.navidrome
        let torr = router.media?.torrserver
        let titles = (torr?.torrents ?? []).prefix(5).map { "\($0.title ?? "")=\($0.size ?? 0)" }.joined(separator: ";")
        return [
            "media", "\(router.isLoadingMedia)", router.restartingMedia ?? "",
            "\(navi?.running == true):\(navi?.tracks ?? 0):\(navi?.albums ?? 0):\(navi?.artists ?? 0)",
            "\(torr?.running == true):\(torr?.count ?? 0):\(titles)", "\(accent)"
        ].joined(separator: "|")
    }

    private var dangerVersion: String {
        let restartable = router.status?.services?.first(where: { $0.restartable == true })
        return "danger|\(router.restartingService ?? "")|\(restartable?.id ?? "")|\(restartable?.name ?? "")"
    }

    private var openClashVersion: String {
        let servers = router.clashServers.map { "\($0.name)=\($0.delay_ms ?? 0)" }.joined(separator: ";")
        return [
            "clash", "\(router.isLoadingClash)", router.clashActive, router.clashPrimary,
            router.clash?.auto_now ?? "", "\(router.clash?.pinned == true)",
            "\(router.timerEnd?.timeIntervalSince1970 ?? 0)", router.timerNode ?? "",
            "\(router.isPinging)", "\(router.isLoadingSpeed)", "\(router.clashSpeedMbps ?? -1)",
            router.updatingSubscription ?? "", "\(router.clashAlive)", "\(router.clashTotal)",
            "\(clashCollapsed)", router.switchingNode ?? "", servers, "\(accent)"
        ].joined(separator: "|")
    }

    private var xrayVersion: String {
        let nodes = filteredNodes
        let sig = nodes.map { "\($0.name)|\($0.proto ?? "")|\($0.transport ?? "")|\($0.security ?? "")|\($0.ping_ms ?? -1)" }.joined(separator: ";")
        let speeds = router.speed.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ";")
        let s = router.subs
        return [
            "xray", "\(router.isLoadingNodes)",
            "\(s?.used_gb ?? -1)", s?.expire_label ?? "", "\(s?.online ?? -1)", "\(s?.total ?? -1)",
            filterRaw, "\(xrayCollapsed)", router.activeNode,
            router.testingNode ?? "", router.switchingNode ?? "", router.updatingSubscription ?? "",
            sig, speeds, "\(accent)"
        ].joined(separator: "|")
    }

    private var torrentsVersion: String {
        let list = router.torrents
        let items = list?.torrents ?? []
        let sig = items.map { "\($0.hash):\($0.name):\($0.progress ?? 0):\($0.dlspeed ?? 0):\($0.upspeed ?? 0):\($0.state ?? "")" }.joined(separator: ";")
        let states = (list?.states_ru ?? [:]).sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ";")
        return [
            "torrents", "\(router.isLoadingTorrents)", "\(router.qbitAuthRequired)", "\(router.qbitBanned)",
            list?.ok == true ? "ok" : "no", "\(list?.auth_required == true)", "\(list?.count ?? 0)",
            "\(list?.dl_speed ?? 0)", "\(list?.up_speed ?? 0)", router.workingTorrent ?? "",
            states, sig, "\(accent)"
        ].joined(separator: "|")
    }

    // MARK: - Вход в qBittorrent

    private var qbitLoginSheet: some View {
        NavigationStack {
            NativeScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 9) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(Color(red: 0.36, green: 0.62, blue: 0.98))
                        VStack(alignment: .leading, spacing: 1) {
                            Text("qBittorrent · VueTorrent")
                                .font(.system(size: 14, weight: .semibold))
                            Text("WebUI на роутере, порт 8090")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                    }

                    qbitField("Логин WebUI", text: $qbitUser, secure: false)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Пароль WebUI")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            Group {
                                if showQbitPass {
                                    TextField("Пароль", text: $qbitPass)
                                } else {
                                    SecureField("Пароль", text: $qbitPass)
                                }
                            }
                            .font(.system(size: 13, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(.horizontal, 10)
                            .padding(.vertical, 9)
                            .background(Color.primary.opacity(0.07),
                                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.16), lineWidth: 1))
                            Button {
                                showQbitPass.toggle()
                                Haptics.tap()
                            } label: {
                                Image(systemName: showQbitPass ? "eye.slash" : "eye")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 34, height: 34)
                                    .background(Color.primary.opacity(0.07),
                                                in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if let err = router.qbitLoginError {
                        Text(err)
                            .font(.system(size: 11))
                            .foregroundStyle(.red)
                    }

                    Button {
                        Haptics.select()
                        Task {
                            let ok = await router.qbitLogin(username: qbitUser, password: qbitPass)
                            if ok {
                                qbitPass = ""
                                showQbitLogin = false
                            }
                        }
                    } label: {
                        Text("Войти")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .foregroundStyle(.white)
                            .background(Color(red: 0.36, green: 0.62, blue: 0.98)
                                .opacity(qbitUser.isEmpty || qbitPass.isEmpty ? 0.4 : 1),
                                in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(qbitUser.trimmingCharacters(in: .whitespaces).isEmpty || qbitPass.isEmpty)

                    Text("Логин и пароль проверяются на роутере и хранятся только там (/root/qbit_creds.json) — в приложении они не сохраняются.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                .padding(16)
            }
            .navigationTitle("Вход в qBittorrent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Закрыть") { showQbitLogin = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func qbitField(_ title: String, text: Binding<String>, secure: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
            Group {
                if secure {
                    SecureField(title, text: text)
                } else {
                    TextField(title, text: text)
                }
            }
            .font(.system(size: 13))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(Color.primary.opacity(0.07),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.16), lineWidth: 1))
        }
    }

    private func applyTimer(_ minutes: Int) {
        guard let node = timerNode else { return }
        Haptics.select()
        if timerKind == "xray" {
            Task { await router.switchNode(node, minutes: minutes) }
        } else {
            Task { await router.selectClashNode(node, minutes: minutes) }
        }
        timerNode = nil
    }

    private func askTime(for node: String, kind: String) {
        timerNode = node
        timerKind = kind
        showTimeDialog = true
    }

    // MARK: - Плашка «Временный сервер»

    private var clashTimerActive: Bool {
        router.timerEnd != nil || router.clash?.pinned == true
    }

    private var xrayTimerActive: Bool {
        router.xrayTimerEnd != nil || (router.xrayTimerNode?.isEmpty == false)
    }

    private var tempServerBar: some View {
        Group {
            if clashTimerActive || xrayTimerActive {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    HStack(spacing: 8) {
                        Image(systemName: "timer")
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(activeTempTitle)
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                            Text(activeTempSubtitle(now: context.date))
                                .font(.system(size: 10, weight: .medium).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        Button {
                            Haptics.warning()
                            if clashTimerActive && xrayTimerActive {
                                Task {
                                    await router.revertClash()
                                    await router.revertXray()
                                }
                            } else if xrayTimerActive {
                                Task { await router.revertXray() }
                            } else {
                                Task { await router.revertClash() }
                            }
                        } label: {
                            Text("Вернуть сейчас")
                                .font(.system(size: 11, weight: .bold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .foregroundStyle(.orange)
                                .glassPill(tint: .orange, active: true)
                        }
                        .buttonStyle(.plain)
                        Button {
                            Haptics.tap()
                            showTempSheet = true
                        } label: {
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.orange)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .glassCard(corner: 16, tint: .orange, padding: 0)
                }
                .padding(.horizontal, 14)
                .padding(.top, 6)
            } else {
                Button {
                    Haptics.tap()
                    showTempSheet = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "timer").foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Временный сервер").font(.system(size: 12, weight: .semibold))
                            Text("Взять узел OpenClash или Xray на 15 мин · 30 мин · 1 ч · 3 ч")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .glassCard(corner: 16, tint: .orange, padding: 0)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 14)
                .padding(.top, 6)
            }
        }
    }

    private var activeTempTitle: String {
        if clashTimerActive, xrayTimerActive {
            return "OpenClash: \(router.timerNode ?? router.clashActive) · Xray: \(router.xrayTimerNode ?? router.activeNode)"
        }
        if xrayTimerActive {
            return "Xray: \(router.xrayTimerNode ?? router.activeNode)"
        }
        return "OpenClash: \(router.timerNode ?? router.clashActive)"
    }

    private func activeTempSubtitle(now: Date) -> String {
        var parts: [String] = []
        if let end = router.timerEnd {
            let left = max(0, Int(end.timeIntervalSince(now)))
            parts.append("OpenClash: " + (left > 0 ? "вернётся через " + clock(left) : "возвращается…"))
        } else if clashTimerActive {
            parts.append("OpenClash: выбран вручную")
        }
        if let end = router.xrayTimerEnd {
            let left = max(0, Int(end.timeIntervalSince(now)))
            parts.append("Xray: " + (left > 0 ? "вернётся через " + clock(left) : "возвращается…"))
        } else if xrayTimerActive {
            parts.append("Xray: выбран вручную")
        }
        return parts.isEmpty ? "временное переключение" : parts.joined(separator: " · ")
    }

    // MARK: - Лист выбора временного сервера

    private var tempServerSheet: some View {
        NavigationStack {
            VStack(spacing: 10) {
                Picker("Сервис", selection: $tempTab) {
                    Text("OpenClash").tag("clash")
                    Text("Xray").tag("xray")
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 14)

                NativeScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if tempTab == "clash" {
                            clashTempList
                        } else {
                            xrayTempList
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 20)
                }
            }
            .auroraNavigationBackground(accent: accent)
            .navigationTitle("⏱ Временный сервер")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Проверить пинги") {
                        Haptics.tap()
                        Task {
                            await router.loadClashServers(ping: true)
                            await router.loadActiveNode()
                        }
                    }
                    .font(.caption.weight(.semibold))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Закрыть") { showTempSheet = false }
                }
            }
            .task {
                if router.clashServers.isEmpty {
                    await router.loadClashServers(ping: true)
                }
                if router.subs == nil {
                    await router.loadNodes()
                }
            }
        }
    }

    private var clashTempList: some View {
        let alive = router.clashServers.filter { ($0.delay_ms ?? 0) > 0 }
        return Group {
            HStack {
                Text("OpenClash · живые по пингу")
                    .font(.caption.weight(.semibold))
                Spacer()
                if router.isPinging { ProgressView().controlSize(.small) }
            }
            if alive.isEmpty {
                Text("Живых нод нет — нажми «Проверить пинги».")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(alive) { server in
                    Button {
                        Haptics.tap()
                        showTempSheet = false
                        askTime(for: server.name, kind: "clash")
                    } label: {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(server.name == router.clashActive ? Color.green : Color.secondary.opacity(0.35))
                                .frame(width: 7, height: 7)
                            Text(server.name)
                                .font(.system(size: 12.5))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text("\(server.delay_ms ?? 0) мс")
                                .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(pingColor(Double(server.delay_ms ?? 0)))
                            Image(systemName: "timer")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 7)
                        .padding(.horizontal, 10)
                        .contentShape(Rectangle())
                        .glassCard(corner: 12, tint: nil, padding: 0)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var xrayTempList: some View {
        let nodes = (router.subs?.nodes ?? [])
            .filter { $0.ping_ms != nil }
            .sorted { ($0.ping_ms ?? 9999) < ($1.ping_ms ?? 9999) }
        return Group {
            HStack {
                Text("Xray · по пингу")
                    .font(.caption.weight(.semibold))
                Spacer()
                Text("\(nodes.count) узлов")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            if nodes.isEmpty {
                Text("Узлы Xray ещё загружаются…")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(nodes) { node in
                    Button {
                        Haptics.tap()
                        showTempSheet = false
                        askTime(for: node.name, kind: "xray")
                    } label: {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(node.name == router.activeNode ? Color.green : Color.secondary.opacity(0.35))
                                .frame(width: 7, height: 7)
                            Text(node.name)
                                .font(.system(size: 12.5))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text(node.ping_ms != nil ? "\(Int(node.ping_ms!)) мс" : "—")
                                .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(pingColor(node.ping_ms))
                            Image(systemName: "timer")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 7)
                        .padding(.horizontal, 10)
                        .contentShape(Rectangle())
                        .glassCard(corner: 12, tint: nil, padding: 0)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Переключатель секций

    private var sectionSwitcher: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(RouterSection.allCases) { item in
                    let active = section == item
                    Button {
                        Haptics.tap()
                        section = item
                        scrollTarget = item.rawValue
                        scrollToken += 1
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: item.icon)
                                .font(.system(size: 11, weight: .semibold))
                            Text(item.title)
                                .font(.system(size: 12, weight: active ? .semibold : .regular))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .foregroundStyle(active ? accent : Color.primary.opacity(0.8))
                        .glassPill(tint: accent, active: active)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    Haptics.success()
                    router.baseURL = base
                    Task { await router.checkEverything() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "bolt.horizontal.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Проверить всё")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .foregroundStyle(accent)
                    .glassPill(tint: accent, active: true)
                }
                .buttonStyle(.plain)
                .disabled(router.isPinging)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
    }

    // MARK: - Баннеры

    private func glassBanner(text: String, color: Color, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
            Text(text).font(.footnote)
            Spacer(minLength: 0)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .glassCard(corner: 14, tint: color, padding: 0)
    }

    private var reserveBanner: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 17))
            VStack(alignment: .leading, spacing: 2) {
                Text("Работает резерв")
                    .font(.subheadline.weight(.bold))
                Text("\(router.clashPrimary.isEmpty ? "SE #1" : router.clashPrimary) недоступен — трафик идёт через \(router.clashAuto).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(Color(red: 0.93, green: 0.60, blue: 0.10))
        .padding(12)
        .glassCard(corner: 18, tint: Color(red: 0.95, green: 0.66, blue: 0.18), padding: 0)
    }

    // MARK: - Роутер

    private var siteFixCard: some View {
        Button {
            Haptics.tap()
            showSiteFix = true
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(Color.green.opacity(0.16)).frame(width: 36, height: 36)
                    Image(systemName: "wrench.and.screwdriver.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.green)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("Починить сайт")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("домен → AGH, NextDNS и маршрут OpenClash: исправление в 1 тап")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .glassCard(corner: 16, tint: .green, padding: 0)
        }
        .buttonStyle(.plain)
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "wifi.router.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(accent)
                Text("Flint 4").font(.headline)
                Spacer()
                if router.isLoadingStatus { ProgressView().controlSize(.small) }
            }

            ServiceDotRow(items: serviceItems)

            Divider().opacity(0.35)

            HStack(spacing: 8) {
                tempChip(title: "CPU роутера", value: temp(router.status?.router_temp_c),
                         color: tempColor(router.status?.router_temp_c), icon: "cpu")
                tempChip(title: "ПК", value: pcTempText,
                         color: (router.status?.pc_online ?? false) ? tempColor(router.status?.pc_temp_c) : .secondary,
                         icon: (router.status?.pc_online ?? false) ? "desktopcomputer" : "desktopcomputer.and.arrow.down")
                tempChip(title: "Uptime", value: uptimeShort,
                         color: .secondary, icon: "clock")
            }

            HStack(spacing: 8) {
                metric(title: "Свободно RAM", value: mb(router.status?.mem?.available_mb),
                       sub: "из \(mb(router.status?.mem?.total_mb))", color: .green)
                metric(title: "Загрузка CPU", value: pct(router.status?.cpu?.percent),
                       sub: "сейчас", color: cpuColor(router.status?.cpu?.percent))
                metric(title: "Swap", value: mb(router.status?.mem?.swap_free_mb),
                       sub: "свободно", color: .teal)
            }
        }
        .glassCard(tint: accent)
    }

    private var serviceItems: [ServiceDotRow.Item] {
        let order = ["openclash": "OpenClash", "xray": "Xray", "adguardhome": "AGH",
                     "tailscale": "Tailscale", "navidrome": "Navidrome"]
        let raw = router.status?.services ?? []
        var items: [ServiceDotRow.Item] = []
        for (key, title) in order {
            if let svc = raw.first(where: { $0.id == key }) {
                items.append(.init(id: key, name: title, running: svc.running == true))
            }
        }
        return items
    }

    private var pcTempText: String {
        guard let st = router.status else { return "—" }
        if st.pc_online == true, let temp = st.pc_temp_c {
            return tempText(temp)
        }
        if let age = st.pc_temp_age_sec, age > 0 {
            return "офлайн · \(ageText(age))"
        }
        return "офлайн"
    }

    private func ageText(_ seconds: Double) -> String {
        let s = Int(seconds)
        if s < 60 { return "\(s) с назад" }
        if s < 3600 { return "\(s / 60) мин назад" }
        return "\(s / 3600) ч назад"
    }

    private var uptimeShort: String {
        let secs = router.status?.router_uptime_sec ?? router.status?.uptime_s
        guard let secs else { return "—" }
        let total = Int(secs)
        let days = total / 86400
        let hours = (total % 86400) / 3600
        if days > 0 { return "\(days) д \(hours) ч" }
        return "\(hours) ч \((total % 3600) / 60) мин"
    }

    private var uptimeText: String {
        let secs = router.status?.router_uptime_sec ?? router.status?.uptime_s
        guard let secs else { return "Статус роутера" }
        let total = Int(secs)
        let days = total / 86400
        let hours = (total % 86400) / 3600
        let mins = (total % 3600) / 60
        if days > 0 { return "Работает \(days) д \(hours) ч" }
        if hours > 0 { return "Работает \(hours) ч \(mins) мин" }
        return "Работает \(mins) мин"
    }

    private func tempChip(title: String, value: String, color: Color, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 10, weight: .semibold))
                Text(title).font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 14, weight: .semibold, design: .rounded))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .glassCard(corner: 13, tint: color.opacity(0.7), padding: 0)
    }

    private func metric(title: String, value: String, sub: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.system(size: 15, weight: .bold, design: .rounded)).foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(sub).font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
        .glassCard(corner: 12, tint: color.opacity(0.5), padding: 0)
    }

    // MARK: - Внешний IP

    private var externalIPCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("Внешний IP и пинг", systemImage: "globe.europe.africa.fill")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button {
                    Haptics.tap()
                    Task { await router.loadExternalIP() }
                } label: {
                    if router.isLoadingExtIP {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(router.extIP == nil ? "Проверить" : "Обновить")
                            .font(.caption.weight(.semibold))
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(accent)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .glassPill(tint: accent, active: false)
                .disabled(router.isLoadingExtIP)
            }

            if let info = router.extIP {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(info.ip ?? "—")
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                        Text(countryText(info))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    pingBadge("1.1.1.1", info.ping_cloudflare_ms)
                    pingBadge("Google", info.ping_google_ms)
                }
            } else {
                Text("Нажми «Проверить»: узнаем страну выхода и задержку до Cloudflare и Google.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .glassCard(tint: .blue)
    }

    private func countryText(_ info: ExternalIPInfo) -> String {
        var parts: [String] = []
        if let c = info.country, !c.isEmpty { parts.append(flag(c) + " " + c) }
        if let colo = info.colo, !colo.isEmpty { parts.append("Cloudflare \(colo)") }
        if let warp = info.warp, !warp.isEmpty { parts.append("WARP \(warp)") }
        return parts.isEmpty ? "страна неизвестна" : parts.joined(separator: " · ")
    }

    private func flag(_ code: String) -> String {
        let base: UInt32 = 127397
        var out = ""
        for scalar in code.uppercased().unicodeScalars {
            if let value = UnicodeScalar(base + scalar.value) {
                out.unicodeScalars.append(value)
            }
        }
        return out
    }

    private func pingBadge(_ title: String, _ ms: Double?) -> some View {
        VStack(spacing: 1) {
            Text(title).font(.system(size: 9)).foregroundStyle(.secondary)
            Text(ms != nil ? "\(Int(ms!)) мс" : "—")
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(pingColor(ms))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .glassCard(corner: 10, tint: pingColor(ms).opacity(0.6), padding: 0)
    }

    // MARK: - Кто сейчас в Wi-Fi

    private var wifiCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("Кто сейчас в Wi-Fi", systemImage: "dot.radiowaves.left.and.right")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if router.isLoadingWifi {
                    ProgressView().controlSize(.small)
                } else {
                    Text(countsText)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                collapseButton(collapsed: $wifiCollapsed)
            }

            let clients = router.wifi?.clients ?? []
            if wifiCollapsed {
                collapsedHint("Устройства в сети — \(clients.count)", tint: .cyan)
            } else if clients.isEmpty {
                if router.wifi == nil && (router.isLoadingWifi || router.lastError == nil) {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Загружаю список устройств…")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Text("Список пуст — обнови экран.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(clients) { item in
                        wifiRow(item)
                        if item.id != clients.last?.id {
                            Divider().opacity(0.35)
                        }
                    }
                }
            }
        }
        .glassCard(tint: .cyan)
    }

    private var countsText: String {
        guard let counts = router.wifi?.counts else { return "" }
        let parts = ["2.4G", "5G", "6G", "LAN"].compactMap { key -> String? in
            guard let value = counts[key], value > 0 else { return nil }
            return "\(key) \(value)"
        }
        return parts.joined(separator: " · ")
    }

    private func wifiRow(_ item: WifiClientsResponse.Client) -> some View {
        HStack(spacing: 8) {
            Image(systemName: item.wired == true ? "cable.connector" : "wifi")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.shownName)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Text(item.ip)
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if let dbm = item.signal_dbm {
                SignalBars(dbm: dbm)
                Text("\(Int(dbm))")
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            BandBadge(band: item.band ?? "LAN")
        }
        .padding(.vertical, 1)
    }

    // MARK: - OpenClash

    private var openClashCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 19))
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("OpenClash").font(.headline)
                    Text(clashSubtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if router.isLoadingClash { ProgressView().controlSize(.small) }
                collapseButton(collapsed: $clashCollapsed)
            }

            HStack(spacing: 6) {
                infoPill("Сейчас", router.clashActive.isEmpty ? "—" : router.clashActive, .green)
                infoPill("Основной", router.clashPrimary.isEmpty ? "—" : router.clashPrimary, .gray)
            }

            if let end = router.timerEnd, end.timeIntervalSinceNow > 0 {
                timerStrip(end: end)
            }

            // одна аккуратная панель действий
            HStack(spacing: 6) {
                actionButton(title: router.isPinging ? "Проверяю…" : "Пинги",
                             icon: "waveform.path.ecg", busy: router.isPinging) {
                    Haptics.tap()
                    Task { await router.loadClashServers(ping: true) }
                }
                actionButton(title: router.isLoadingSpeed ? "Замер…" : "Скорость",
                             icon: "speedometer", busy: router.isLoadingSpeed, tint: .green) {
                    Haptics.tap()
                    Task { await router.clashSpeed() }
                }
                actionButton(title: "Подписка", icon: "arrow.triangle.2.circlepath",
                             busy: router.updatingSubscription == "openclash", tint: .purple) {
                    Haptics.select()
                    Task { await router.updateSubscription("openclash") }
                }
                Spacer(minLength: 0)
                if let mbps = router.clashSpeedMbps {
                    Text(String(format: "%.1f", mbps) + " Мбит/с")
                        .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.green)
                        .lineLimit(1)
                }
            }

            HStack(spacing: 6) {
                Text("Живые \(router.clashAlive) из \(router.clashTotal) · по пингу")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if router.timerEnd == nil, router.clash?.pinned == true {
                    actionButton(title: "Вернуть сейчас", icon: "arrow.uturn.backward",
                                 busy: false, tint: .orange) {
                        Haptics.warning()
                        Task { await router.revertClash() }
                    }
                }
            }

            let alive = router.clashServers.filter { ($0.delay_ms ?? 0) > 0 }
            if clashCollapsed {
                collapsedHint("Показать \(alive.count) живых узлов", tint: .green)
            } else if alive.isEmpty {
                Text(router.isPinging ? "Проверяю задержки…" : "Живых нод нет — нажми «Проверить пинги».")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                // v6.38: до ~100 серверов OpenClash — ленивый список с устойчивым id.
                LazyVStack(spacing: 0) {
                    ForEach(alive) { server in
                        clashServerRow(server)
                        if server.id != alive.last?.id { Divider().opacity(0.35) }
                    }
                }
            }
        }
        .glassCard(tint: .green)
    }

    private var clashSubtitle: String {
        var parts: [String] = []
        if let auto = router.clash?.auto_now, !auto.isEmpty { parts.append("резерв: \(auto)") }
        if router.clash?.pinned == true { parts.append("выбран вручную") }
        return parts.isEmpty ? "Ноды подписки и WireGuard" : parts.joined(separator: " · ")
    }

    private func infoPill(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 9)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .glassCard(corner: 10, tint: color.opacity(0.5), padding: 0)
    }

    private func timerStrip(end: Date) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let left = max(0, Int(end.timeIntervalSince(context.date)))
            HStack(spacing: 8) {
                Image(systemName: "timer").foregroundStyle(.orange)
                Text(router.timerNode ?? "Временный сервер")
                    .font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 4)
                Text(clock(left))
                    .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.orange)
                Button("Вернуть") {
                    Haptics.warning()
                    Task { await router.revertClash() }
                }
                .font(.system(size: 11, weight: .bold))
                .buttonStyle(.plain)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .glassPill(tint: .orange, active: true)
            }
            .padding(9)
            .glassCard(corner: 13, tint: .orange, padding: 0)
        }
    }

    private func clock(_ seconds: Int) -> String {
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        let s = seconds % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%02d:%02d", m, s)
    }

    private func clashServerRow(_ server: OpenClashServers.Server) -> some View {
        let active = server.name == router.clashActive
        let switching = router.switchingNode == server.name
        return Button {
            Haptics.tap()
            askTime(for: server.name, kind: "clash")
        } label: {
            HStack(spacing: 8) {
                Circle()
                    .fill(active ? Color.green : Color.secondary.opacity(0.35))
                    .frame(width: 7, height: 7)
                Text(server.name)
                    .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("\(server.delay_ms ?? 0) мс")
                    .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(pingColor(Double(server.delay_ms ?? 0)))
                if switching {
                    ProgressView().controlSize(.small)
                } else if active {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.green)
                } else {
                    Image(systemName: "timer")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, 2)
    }

    // MARK: - Xray

    private var xrayCard: some View {
        let nodes = filteredNodes
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "network")
                    .font(.system(size: 18))
                    .foregroundStyle(.purple)
                VStack(alignment: .leading, spacing: 2) {
                    Text("VPN-узлы Xray (xfizz.cc)").font(.headline)
                    Text(subsSubtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if router.isLoadingNodes { ProgressView().controlSize(.small) }
                collapseButton(collapsed: $xrayCollapsed)
            }

            actionButton(title: "Обновить подписку Xray", icon: "arrow.triangle.2.circlepath",
                         busy: router.updatingSubscription == "xray", tint: .purple) {
                Haptics.select()
                Task { await router.updateSubscription("xray") }
            }

            Picker("Фильтр", selection: Binding(
                get: { filter },
                set: { filterRaw = $0.rawValue }
            )) {
                ForEach(RouterNodeFilter.allCases) { f in
                    Text(f.title).tag(f)
                }
            }
            .pickerStyle(.segmented)

            if let now = currentActive(), !now.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "bolt.horizontal.circle.fill").foregroundStyle(.green)
                    Text("Активен: \(now)").font(.caption).lineLimit(1)
                }
            }

            if xrayCollapsed {
                collapsedHint("Показать \(nodes.count) узлов", tint: .purple)
            } else if nodes.isEmpty {
                Text(router.isLoadingNodes ? "Загружаю узлы…" : "Узлы не загрузились — потяни вниз")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                // v6.38: сотни узлов Xray — лениво, с устойчивым id (имя узла).
                LazyVStack(spacing: 0) {
                    ForEach(nodes) { node in
                        nodeRow(node)
                            .id(node.id)
                        if node.id != nodes.last?.id { Divider().opacity(0.35) }
                    }
                }
            }
        }
        .glassCard(tint: .purple)
    }

    // MARK: - Сворачивание длинных карточек

    /// Кнопка-шеврон в шапке карточки: прячет длинный список узлов,
    /// оставляя активный узел, пинги и подписку на виду.
    private func collapseButton(collapsed: Binding<Bool>) -> some View {
        CollapseChevron(collapsed: collapsed)
    }

    private func collapsedHint(_ text: String, tint: Color) -> some View {
        CollapsedHint(text: text, tint: tint)
    }

    // MARK: - Медиа: торренты, Navidrome, TorrServer

    private var hostURL: String {
        base.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private var mediaBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Image(systemName: "externaldrive.connected.to.line.below")
                    .font(.system(size: 17))
                    .foregroundStyle(accent)
                Text("Медиа").font(.headline)
                Spacer()
                if router.isLoadingMedia {
                    ProgressView().controlSize(.small)
                }
            }

            navidromeBlock

            Divider().opacity(0.35)

            torrServerBlock
        }
        .glassCard(tint: accent)
    }

    // MARK: - Торренты (отдельная секция)

    private var torrentsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Торренты").font(.headline)
                    Text(speedSummary).font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if router.isLoadingTorrents { ProgressView().controlSize(.small) }
                Button {
                    Haptics.tap()
                    showTorrentSearch = true
                } label: {
                    Label("Поиск", systemImage: "magnifyingglass")
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .foregroundStyle(.purple)
                        .glassPill(tint: .purple, active: false)
                }
                .buttonStyle(.plain)
                Button {
                    Haptics.tap()
                    magnetText = UIPasteboard.general.string ?? ""
                    showMagnet = true
                } label: {
                    Label("Торрент", systemImage: "plus")
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .foregroundStyle(.blue)
                        .glassPill(tint: .blue, active: false)
                }
                .buttonStyle(.plain)
                Button {
                    Haptics.tap()
                    confirmCleanup = true
                } label: {
                    Text("Очистить")
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .foregroundStyle(.orange)
                        .glassPill(tint: .orange, active: false)
                }
                .buttonStyle(.plain)
                Button {
                    Haptics.tap()
                    openURL(hostURL + ":8090")
                } label: {
                    Text("Открыть VueTorrent")
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .foregroundStyle(.blue)
                        .glassPill(tint: .blue, active: false)
                }
                .buttonStyle(.plain)
            }

            torrentsBlock
        }
        .glassCard(tint: .blue)
    }

    private var speedSummary: String {
        guard let list = router.torrents, list.ok == true else {
            return router.qbitAuthRequired ? "нужен вход в WebUI" : "qBittorrent · :8090"
        }
        return "↓ \(speedText(list.dl_speed ?? 0)) · ↑ \(speedText(list.up_speed ?? 0)) · \(list.count ?? 0) шт."
    }

    // MARK: qBittorrent

    private var torrentsBlock: some View {
        let list = router.torrents
        let items = list?.torrents ?? []
        let needAuth = router.qbitAuthRequired || (list?.auth_required == true)
        return VStack(alignment: .leading, spacing: 8) {
            if needAuth {
                VStack(alignment: .leading, spacing: 6) {
                    Text(router.qbitBanned
                         ? "qBittorrent временно заблокировал вход после неудачных попыток — попробуй позже."
                         : "qBittorrent просит вход в WebUI (:8090). Войди один раз — логин и пароль останутся на роутере.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        Haptics.tap()
                        router.qbitLoginError = nil
                        showQbitLogin = true
                    } label: {
                        Label("Войти в qBittorrent", systemImage: "person.crop.circle.badge.key")
                            .font(.system(size: 11.5, weight: .semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .foregroundStyle(.blue)
                            .glassPill(tint: .blue, active: true)
                    }
                    .buttonStyle(.plain)
                }
            } else if items.isEmpty {
                Text(router.isLoadingTorrents ? "Загружаю список…" : "Торрентов нет.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                // v6.38: список раздач — лениво, чтобы десятки строк не строились сразу.
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(items) { torrent in
                        torrentRow(torrent)
                        if torrent.id != items.last?.id { Divider().opacity(0.3) }
                    }
                }
            }
        }
    }

    private func torrentRow(_ t: QbitList.Torrent) -> some View {
        let progress = (t.progress ?? 0) / 100
        let stateText = router.torrents?.states_ru?[t.hash] ?? (t.state ?? "")
        let isPaused = (t.state ?? "").lowercased().contains("paused")
            || (t.state ?? "").lowercased().contains("stopped")
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(t.name)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(2)
                Spacer(minLength: 4)
                if router.workingTorrent == t.hash {
                    ProgressView().controlSize(.small)
                } else {
                    Button {
                        Haptics.tap()
                        Task {
                            await router.torrentAction(isPaused ? "resume" : "pause", hash: t.hash)
                        }
                    } label: {
                        Image(systemName: isPaused ? "play.circle" : "pause.circle")
                            .font(.system(size: 16))
                            .foregroundStyle(isPaused ? .green : .orange)
                    }
                    .buttonStyle(.plain)
                    Button {
                        Haptics.warning()
                        deleteCandidate = t
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 14))
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(.plain)
                }
            }
            // v6.38: без GeometryReader на каждую строку торрента — лёгкий нативный
            // линейный индикатор (сотни GeometryReader в прокрутке давали лишние layout-проходы).
            ProgressView(value: min(max(progress, 0), 1))
                .progressViewStyle(.linear)
                .tint(progress >= 0.999 ? .green : .blue)
            HStack(spacing: 6) {
                Text(String(format: "%.1f%%", t.progress ?? 0))
                    .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                Text("·").font(.system(size: 9)).foregroundStyle(.tertiary)
                Text(stateText)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 2)
                Text("↓ \(speedText(t.dlspeed ?? 0)) ↑ \(speedText(t.upspeed ?? 0))")
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundStyle(.secondary)
                Text(sizeText(t.size ?? 0))
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 1)
    }

    // MARK: Navidrome

    private var navidromeBlock: some View {
        let navi = router.media?.navidrome
        let running = navi?.running ?? false
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "music.note.list")
                    .font(.system(size: 13))
                    .foregroundStyle(.pink)
                Text("Navidrome").font(.subheadline.weight(.semibold))
                Circle()
                    .fill(running ? Color.green : Color.red)
                    .frame(width: 6, height: 6)
                Spacer()
                Button {
                    Haptics.tap()
                    openURL(hostURL + ":4533")
                } label: {
                    Text("Открыть")
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .foregroundStyle(.pink)
                        .glassPill(tint: .pink, active: false)
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: 10) {
                statChip("Треки", "\(navi?.tracks ?? 0)")
                statChip("Альбомы", "\(navi?.albums ?? 0)")
                statChip("Исполнители", "\(navi?.artists ?? 0)")
            }
            Button {
                Haptics.tap()
                confirmNavidromeRescan = true
            } label: {
                HStack(spacing: 5) {
                    if router.restartingMedia == "navidrome" {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    Text("Пересканировать библиотеку")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .foregroundStyle(.pink)
                .glassPill(tint: .pink, active: false)
            }
            .buttonStyle(.plain)
            .disabled(router.restartingMedia != nil)
        }
    }

    // MARK: TorrServer

    private var torrServerBlock: some View {
        let torr = router.media?.torrserver
        let running = torr?.running ?? false
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "play.tv")
                    .font(.system(size: 13))
                    .foregroundStyle(.teal)
                Text("TorrServer").font(.subheadline.weight(.semibold))
                Circle()
                    .fill(running ? Color.green : Color.red)
                    .frame(width: 6, height: 6)
                Text("\(torr?.count ?? 0) в памяти")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    Haptics.tap()
                    openURL(hostURL + ":8091")
                } label: {
                    Text("Открыть")
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .foregroundStyle(.teal)
                        .glassPill(tint: .teal, active: false)
                }
                .buttonStyle(.plain)
                Button {
                    Haptics.tap()
                    confirmTorrRestart = true
                } label: {
                    if router.restartingMedia == "torrserver" {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.teal)
                    }
                }
                .buttonStyle(.plain)
                .disabled(router.restartingMedia != nil)
            }
            if let items = torr?.torrents, !items.isEmpty {
                ForEach(items.prefix(5)) { item in
                    HStack(spacing: 6) {
                        Text(item.title ?? "—")
                            .font(.system(size: 11))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(sizeText(item.size ?? 0))
                            .font(.system(size: 9.5).monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }
            } else if running {
                Text("В памяти пусто — открой TorrServer, чтобы добавить фильм.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func statChip(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 9)).foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .glassCard(corner: 10, tint: nil, padding: 0)
    }

    private func speedText(_ bps: Double) -> String {
        if bps <= 0 { return "0 КБ/с" }
        let kb = bps / 1024
        if kb < 1024 { return String(format: "%.0f КБ/с", kb) }
        return String(format: "%.1f МБ/с", kb / 1024)
    }

    private func sizeText(_ bytes: Double) -> String {
        let gb = bytes / 1024 / 1024 / 1024
        if gb >= 1 { return String(format: "%.1f ГБ", gb) }
        return String(format: "%.0f МБ", bytes / 1024 / 1024)
    }

    private func openURL(_ string: String) {
        guard let url = URL(string: string) else { return }
        UIApplication.shared.open(url)
    }

    private var dangerCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Роутер").font(.subheadline.weight(.semibold))
            Button(role: .destructive) {
                Haptics.warning()
                confirmReboot = true
            } label: {
                HStack {
                    Image(systemName: "power")
                    Text("Перезагрузить роутер")
                    Spacer()
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.red)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .glassCard(corner: 13, tint: .red, padding: 0)
            }
            .buttonStyle(.plain)
            if let item = router.status?.services?.first(where: { $0.restartable == true }) {
                let id = item.id
                Button {
                    Haptics.tap()
                    Task { await router.restart(service: id) }
                } label: {
                    HStack {
                        Image(systemName: "arrow.triangle.2.circlepath")
                        Text(router.restartingService == id ? "Перезапускаю \(item.name)…" : "Перезапустить \(item.name)")
                        Spacer()
                    }
                    .font(.subheadline)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .glassCard(corner: 13, tint: .teal, padding: 0)
                }
                .buttonStyle(.plain)
                .disabled(router.restartingService != nil)
            }
        }
        .glassCard(tint: .red)
    }

    private var subsSubtitle: String {
        guard let subs = router.subs else { return "Список узлов" }
        var parts: [String] = []
        if let used = subs.used_gb { parts.append(String(format: "%.1f ГБ трафика", used)) }
        if let label = subs.expire_label, !label.isEmpty { parts.append("до \(label)") }
        if let online = subs.online, let total = subs.total {
            parts.append("\(Int(online))/\(Int(total)) онлайн")
        }
        return parts.isEmpty ? "Список узлов" : parts.joined(separator: " · ")
    }

    private var filteredNodes: [XraySubs.Node] {
        (router.subs?.nodes ?? []).filter { filter.matches($0) }
    }

    private func currentActive() -> String? {
        router.activeNode.isEmpty ? nil : router.activeNode
    }

    private func nodeRow(_ node: XraySubs.Node) -> some View {
        let isActive = node.name == router.activeNode
        let isTesting = router.testingNode == node.name
        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(node.name)
                    .font(.system(size: 12.5, weight: isActive ? .semibold : .regular))
                    .lineLimit(2)
                HStack(spacing: 4) {
                    tag(node.proto ?? "—", color: .purple)
                    if let tr = node.transport, !tr.isEmpty { tag(tr, color: .gray) }
                    if let sec = node.security, !sec.isEmpty, sec != "none" { tag(sec, color: .blue) }
                }
                if let spd = router.speed[node.name] {
                    Text(String(format: "%.1f Мбит/с", spd))
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.green)
                }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 6) {
                Text(pingText(node.ping_ms))
                    .font(.system(size: 11, weight: .bold).monospacedDigit())
                    .foregroundStyle(pingColor(node.ping_ms))
                HStack(spacing: 8) {
                    if isTesting {
                        ProgressView().controlSize(.small)
                    } else {
                        Button {
                            Haptics.tap()
                            Task { await router.testSpeed(node.name) }
                        } label: {
                            Image(systemName: "speedometer").font(.caption)
                        }
                        .buttonStyle(.borderless)
                        .disabled(router.testingNode != nil)
                    }
                    if isActive {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    } else if router.switchingNode == node.name {
                        ProgressView().controlSize(.small)
                    } else {
                        Button {
                            Haptics.select()
                            Task { await router.switchNode(node.name) }
                        } label: {
                            Image(systemName: "arrow.left.arrow.right").font(.caption)
                        }
                        .buttonStyle(.borderless)
                        .disabled(router.switchingNode != nil)
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if router.switchingNode == nil {
                Haptics.select()
                askTime(for: node.name, kind: "xray")
            }
        }
    }

    private func tag(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .semibold))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color)
    }

    private func actionButton(title: String, icon: String, busy: Bool,
                              tint: Color = .accentColor,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if busy {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                }
                Text(title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .foregroundStyle(tint)
            .glassPill(tint: tint, active: false)
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }

    // MARK: - Форматирование

    private func pingText(_ ms: Double?) -> String {
        guard let ms = ms else { return "offline" }
        return "\(Int(ms)) мс"
    }

    private func pingColor(_ ms: Double?) -> Color {
        guard let ms = ms else { return .secondary }
        if ms < 100 { return .green }
        if ms < 180 { return .green.opacity(0.85) }
        if ms < 300 { return .orange }
        return .red
    }

    private func temp(_ value: Double?) -> String {
        guard let value else { return "—" }
        return tempText(value)
    }

    private func tempText(_ value: Double) -> String {
        String(format: "%.0f °C", value)
    }

    private func tempColor(_ value: Double?) -> Color {
        guard let value else { return .secondary }
        if value >= 85 { return .red }
        if value >= 70 { return .orange }
        return .green
    }

    private func mb(_ value: Double?) -> String {
        guard let value else { return "—" }
        return "\(Int(value)) МБ"
    }

    private func pct(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "%.0f%%", value)
    }

    private func cpuColor(_ value: Double?) -> Color {
        guard let value else { return .secondary }
        if value > 80 { return .red }
        if value > 50 { return .orange }
        return .green
    }

    // MARK: - Magnet-ссылка

    private var magnetSheet: some View {
        NavigationStack {
            NativeScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnet")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.blue)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Добавить торрент").font(.system(size: 14, weight: .semibold))
                            Text("magnet-ссылка уйдёт в qBittorrent на роутере")
                                .font(.system(size: 10)).foregroundStyle(.secondary)
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Magnet-ссылка")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        TextEditor(text: $magnetText)
                            .font(.system(size: 10.5, design: .monospaced))
                            .frame(height: 110)
                            .scrollContentBackground(.hidden)
                            .padding(6)
                            .background(Color.primary.opacity(0.07),
                                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.16), lineWidth: 1))
                    }
                    HStack(spacing: 8) {
                        Button {
                            magnetText = UIPasteboard.general.string ?? magnetText
                            Haptics.tap()
                        } label: {
                            Text("Вставить из буфера")
                                .font(.system(size: 12, weight: .semibold))
                                .padding(.horizontal, 11).padding(.vertical, 7)
                                .foregroundStyle(.blue).glassPill(tint: .blue)
                        }
                        .buttonStyle(.plain)
                        Spacer()
                    }
                    Button {
                        let text = magnetText
                        showMagnet = false
                        Task { _ = await router.addMagnet(text) }
                    } label: {
                        Text("Добавить в qBittorrent")
                            .font(.system(size: 13.5, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .foregroundStyle(.white)
                            .background(Color.blue.opacity(magnetText.hasPrefix("magnet:?") ? 0.9 : 0.4),
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(!magnetText.hasPrefix("magnet:?"))
                    Text("Проверка формата идёт на роутере: принимается только строка, начинающаяся с magnet:?")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                .padding(16)
            }
            .navigationTitle("Новый торрент")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Закрыть") { showMagnet = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }}

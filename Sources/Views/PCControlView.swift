import SwiftUI
import UIKit

// MARK: - Пульт ноутбука

struct PCControlView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var confirmAction: String?
    /// Удалённый рабочий стол: живой экран ноутбука с мышью и клавиатурой.
    @State private var showRemote = false

    private var accent: Color { theme.accent ?? Color(red: 0.42, green: 0.52, blue: 0.86) }

    // v3.3: буфер iPhone ↔ ПК
    @State private var clipText = ""
    @State private var clipFetched = ""
    @State private var clipBusy = false
    @State private var clipNote: String?

    private var stats: PCStats? { tools.pc?.stats }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    statusCard
                    rescueCard
                    agentAccessCard
                    remoteScreenCard
                    metricsGrid
                    servicesCard
                    clipboardCard
                    processesCard
                    sshdCard
                    commandsCard
                    footer
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 26)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Пульт ПК")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Закрыть") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await tools.loadPC() }
                    } label: { Image(systemName: "arrow.clockwise") }
                }
            }
            .task {
                if clipText.isEmpty { clipText = UIPasteboard.general.string ?? "" }
                async let pcLoad: Void = tools.loadPC()
                async let clipLoad: Void = tools.loadPCClipboard()
                async let rescueLoad: Void = tools.loadPCRescue()
                async let agentLoad: Void = tools.loadAgentKillSwitch()
                async let servicesLoad: Void = tools.loadPCServices()
                _ = await (pcLoad, clipLoad, rescueLoad, agentLoad, servicesLoad)
            }
            .refreshable {
                await tools.loadPC()
                await tools.loadPCRescue()
                await tools.loadAgentKillSwitch()
                await tools.loadPCServices()
            }
            // Плитки CPU/RAM не должны замирать на цифре из момента открытия:
            // ПК пишет отчёт раз в минуту, поэтому 30 секунд — с запасом.
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 30_000_000_000)
                    if Task.isCancelled { break }
                    await tools.loadPC()
                }
            }
            .fullScreenCover(isPresented: $showRemote) {
                PCRemoteScreenView()
                    .environmentObject(theme)
            }
            .alert(item: Binding(
                get: { confirmAction.map { IdentifiedString(value: $0) } },
                set: { if $0 == nil { confirmAction = nil } }
            )) { item in
                Alert(title: Text(title(item.value)),
                      message: Text(explain(item.value)),
                      primaryButton: .destructive(Text(buttonTitle(item.value))) {
                          Task { _ = await tools.pcCommand(item.value) }
                      },
                      secondaryButton: .cancel(Text("Отмена")))
            }
        }
    }

    private struct IdentifiedString: Identifiable {
        let value: String
        var id: String { value }
    }

    private func title(_ action: String) -> String {
        switch action {
        case "memreduct": return "Очистить RAM на ПК?"
        case "reboot": return "Перезагрузить ПК?"
        case "shutdown": return "Выключить ПК?"
        default: return action
        }
    }

    private func explain(_ action: String) -> String {
        switch action {
        case "memreduct":
            return "MemReduct освободит рабочие наборы процессов. Открытые программы останутся, но пару секунд ПК может подтормаживать."
        case "reboot":
            return "Windows перезагрузится в течение минуты. Мост к ПК и Z: пропадут на время загрузки — это нормально."
        case "shutdown":
            return "ПК выключится. Включить его удалённо нельзя — только кнопкой."
        default:
            return ""
        }
    }

    private func buttonTitle(_ action: String) -> String {
        switch action {
        case "memreduct": return "Очистить"
        case "reboot": return "Перезагрузить"
        case "shutdown": return "Выключить"
        default: return "Выполнить"
        }
    }

    // MARK: Экран ПК (VNC)

    private var remoteScreenCard: some View {
        Button {
            Haptics.select()
            showRemote = true
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.indigo.opacity(0.16))
                        .frame(width: 42, height: 42)
                    Image(systemName: "display.and.arrow.down")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.indigo)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Экран ПК")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("Живой рабочий стол: мышь, клавиатура, зум")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .padding(11)
            .glassCard(corner: 16, padding: 0)
        }
        .buttonStyle(.plain)
    }

    // MARK: Аварийный рестарт служб ПК

    /// UltraVNC и PickleBridge — те две службы, без которых iPhone теряет ПК.
    /// Если экран ПК чёрный или мост молчит, здесь их можно поднять в один тап,
    /// не заходя на ноутбук руками.
    private var rescueCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                ToolSectionHeader(title: "Аварийный рестарт", icon: "cross.case.fill", tint: .red)
                if tools.rescueWorking != nil {
                    ProgressView().scaleEffect(0.6)
                }
            }
            rescueRow(title: "UltraVNC",
                      subtitle: "Удалённый экран ПК (:5900)",
                      value: tools.pcRescue?.vnc,
                      action: "restart_vnc",
                      icon: "display",
                      tint: .indigo,
                      confirm: "UltraVNC перезапустится на ПК. Если вы смотрите экран ПК прямо сейчас, картинка на пару секунд пропадёт и вернётся.")
            Divider().opacity(0.3)
            rescueRow(title: "PickleBridge",
                      subtitle: "Мост к ПК и его статистика",
                      value: tools.pcRescue?.bridge,
                      action: "restart_bridge",
                      icon: "link",
                      tint: .teal,
                      confirm: "Мост PickleBridge перезапустится на ПК. Статистика ПК и буфер обмена не будут отвечать несколько секунд, потом вернутся.")
            if tools.pcRescue == nil {
                Text("Статусы появятся, когда роутер отдаст /cgi-bin/pc_rescue.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: .red, padding: 0)
    }

    private func rescueRow(title: String, subtitle: String, value: String?,
                           action: String, icon: String, tint: Color,
                           confirm: String) -> some View {
        let running = PCRescue.isRunning(value)
        let stopped = PCRescue.isStopped(value)
        let busy = tools.rescueWorking == action
        return HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill((running ? Color.green : (stopped ? Color.red : Color.secondary)).opacity(0.14))
                    .frame(width: 32, height: 32)
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(running ? Color.green : (stopped ? Color.red : Color.secondary))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                HStack(spacing: 5) {
                    Circle()
                        .fill(running ? Color.green : (stopped ? Color.red : Color.secondary))
                        .frame(width: 6, height: 6)
                    Text(PCRescue.title(value))
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("· \(subtitle)")
                        .font(.system(size: 8.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            HintedButton(title: "Перезапустить \(title)?",
                         explain: confirm,
                         confirmTitle: "Перезапустить") {
                Task { _ = await tools.restartPCRescue(action) }
            } label: {
                HStack(spacing: 4) {
                    if busy {
                        ProgressView().scaleEffect(0.55)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 10, weight: .bold))
                    }
                    Text(busy ? "…" : "Рестарт")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .foregroundStyle(tint)
                .glassPill(tint: tint, active: busy)
            }
            .buttonStyle(.plain)
            .disabled(tools.rescueWorking != nil)
        }
    }

    // MARK: Доступ агентов к ПК (рубильник)

    /// Одна страховка на два доступа: мост Pickle к ПК и SSH-доступ Muse.
    /// Работает даже когда мост молчит — команду исполняет роутер
    /// через `/cgi-bin/agent_killswitch`.
    private var agentAccessCard: some View {
        let state = tools.agentAccess
        let known = state != nil
        let busy = tools.agentAccessWorking != nil
        let anyOff = state.map { !$0.isPickleOn || !$0.isMuseOn } ?? false
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                ToolSectionHeader(title: "Доступ агентов к ПК", icon: "hand.raised.fill", tint: .orange)
                if tools.isLoadingAgentAccess || (busy && tools.agentAccessWorking != "all") {
                    ProgressView().scaleEffect(0.6)
                }
                Spacer(minLength: 0)
            }
            agentSwitchRow(target: "pickle",
                           title: "Pickle (доступ к ПК)",
                           subtitle: "Мост PickleBridge и облачный туннель",
                           on: state?.isPickleOn ?? true,
                           icon: "externaldrive.connected.to.line.below",
                           tint: .teal)
            Divider().opacity(0.3)
            agentSwitchRow(target: "muse",
                           title: "Muse (SSH доступ)",
                           subtitle: "Служба sshd на ПК по SSH-ключу",
                           on: state?.isMuseOn ?? true,
                           icon: "terminal",
                           tint: .indigo)
            agentMasterButton(state)
            Text(anyOff
                 ? "Облачный доступ агентов отключается на ПК. Повторное нажатие вернёт всё обратно"
                 : "Оба агента могут заходить на ПК. Рубильник работает и тогда, когда мост молчит.")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !known {
                Text("Рубильник не ответил — обновите экран или проверьте, что роутер отвечает.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: .orange, padding: 0)
    }

    private func agentSwitchRow(target: String, title: String, subtitle: String,
                                on: Bool, icon: String, tint: Color) -> some View {
        let busy = tools.agentAccessWorking == target || tools.agentAccessWorking == "all"
        let locked = tools.agentAccess == nil || tools.agentAccessWorking != nil
        return HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill((on ? Color.green : Color.red).opacity(0.13))
                    .frame(width: 32, height: 32)
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(on ? Color.green : Color.red)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                HStack(spacing: 5) {
                    Circle()
                        .fill(on ? Color.green : Color.red)
                        .frame(width: 6, height: 6)
                    Text(on ? "включён" : "отключён")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("· \(subtitle)")
                        .font(.system(size: 8.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if busy {
                ProgressView()
                    .scaleEffect(0.7)
                    .frame(width: 51, height: 31)
            } else {
                Toggle("", isOn: Binding(
                    get: { on },
                    set: { newValue in
                        Haptics.tap()
                        Task { _ = await tools.setAgentAccess(target: target, enabled: newValue) }
                    }))
                    .labelsHidden()
                    .tint(.green)
                    .disabled(locked)
            }
        }
    }

    /// Одна красная кнопка, когда хоть что-то включено, и зелёная, когда
    /// выключено всё. Второй тап во время запроса не уходит на роутер.
    private func agentMasterButton(_ state: AgentKillSwitchState?) -> some View {
        let allOff = state?.allOff ?? false
        let busy = tools.agentAccessWorking == "all"
        let tint: Color = allOff ? .green : .red
        let label = allOff ? "Включить всех" : "Отключить всех агентов"
        return Button {
            guard tools.agentAccessWorking == nil, state != nil else { return }
            if allOff { Haptics.success() } else { Haptics.warning() }
            Task { _ = await tools.setAgentAccess(target: "all", enabled: allOff) }
        } label: {
            HStack(spacing: 7) {
                if busy {
                    ProgressView().scaleEffect(0.65)
                } else {
                    Image(systemName: allOff ? "bolt.horizontal.circle.fill" : "power")
                        .font(.system(size: 12, weight: .bold))
                }
                Text(busy ? "Применяю…" : label)
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer(minLength: 0)
            }
            .foregroundStyle(state == nil ? Color.secondary : tint)
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity)
            .glassPill(tint: tint, active: busy)
        }
        .buttonStyle(.plain)
        .disabled(tools.agentAccessWorking != nil || state == nil)
        .opacity(state == nil ? 0.55 : 1)
    }

    private var statusCard: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill((tools.pc?.online == true ? Color.green : Color.secondary).opacity(0.15))
                    .frame(width: 40, height: 40)
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(tools.pc?.online == true ? Color.green : Color.secondary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("DESKTOP-25QDF5U")
                    .font(.system(size: 13.5, weight: .semibold))
                Text(tools.pc?.online == true
                     ? "в сети · статистика \(tools.pc?.ageSec ?? 0) с назад"
                     : (tools.pc?.hint ?? "ПК не отвечает"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if tools.isLoadingPC { ProgressView() }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private var metricsGrid: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                StatTile(title: "CPU", value: String(format: "%.0f%%", stats?.cpuPct ?? 0),
                         caption: cpuCaption, tint: accent, icon: "cpu")
                StatTile(title: "RAM", value: String(format: "%.0f%%", stats?.ramPct ?? 0),
                         caption: String(format: "%.1f из %.1f ГБ",
                                        stats?.ramUsedGb ?? 0, stats?.ramTotalGb ?? 0),
                         tint: .orange, icon: "memorychip")
            }
            HStack(spacing: 8) {
                StatTile(title: "Температура",
                         value: tools.pc?.tempC.map { String(format: "%.0f°C", $0) } ?? "—",
                         caption: (tools.pc?.tempC ?? 0) >= 80 ? "горячо" : "норма",
                         tint: (tools.pc?.tempC ?? 0) >= 80 ? .red : .green,
                         icon: "thermometer.medium")
                StatTile(title: "Uptime", value: uptimeText,
                         caption: stats?.user ?? "", tint: .blue, icon: "clock")
            }
        }
    }

    private var cpuCaption: String {
        guard let stats, let processes = stats.processes, !processes.isEmpty else {
            return stats?.host ?? ""
        }
        return processes.count.description + " процессов в топе"
    }

    private var uptimeText: String {
        let seconds = stats?.uptimeS ?? 0
        let days = seconds / 86400
        let hours = (seconds % 86400) / 3600
        return days > 0 ? "\(days) д \(hours) ч" : "\(hours) ч"
    }

    private var processesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "Топ процессов", icon: "list.bullet", tint: accent)
            if let processes = stats?.processes, !processes.isEmpty {
                ForEach(processes.prefix(6)) { process in
                    HStack(spacing: 8) {
                        Text(process.name)
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                        Spacer()
                        Text(String(format: "%.0f%%", process.cpu ?? 0))
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle((process.cpu ?? 0) > 25 ? Color.orange : Color.secondary)
                        Text(String(format: "%.0f МБ", process.ramMb ?? 0))
                            .font(.system(size: 10.5, design: .rounded))
                            .foregroundStyle(.secondary)
                            .frame(width: 66, alignment: .trailing)
                    }
                }
            } else {
                Text("Статистика появится, когда агент на ПК пришлёт первый отчёт (раз в минуту).")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .glassCard(corner: 18, padding: 0)
    }

    private var sshdCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            ToolSectionHeader(title: "Доступ Muse к ПК (SSH)", icon: "key.horizontal", tint: .indigo)
            HStack(spacing: 8) {
                Circle()
                    .fill(tools.pc?.sshd == "Running" ? Color.green : Color.secondary)
                    .frame(width: 8, height: 8)
                Text(tools.pc?.sshd == "Running" ? "sshd запущен — Muse может заходить по ключу"
                                                : (tools.pc?.sshd ?? "нет данных"))
                    .font(.system(size: 11.5, weight: .medium))
                Spacer()
                Text(tools.pc?.sshd ?? "—")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            Text("Muse ходит на ПК через ssh.kisa.dpdns.org → служба sshd (порт 22). Наш мост PickleBridge работает отдельно и от sshd не зависит.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            HStack(spacing: 7) {
                HintedButton(title: "Включить sshd",
                             explain: "Служба sshd запустится: Muse снова сможет заходить на ПК по SSH-ключу. Мост PickleBridge и синхронизация температуры работают отдельно и не затрагиваются.",
                             confirmTitle: "Запустить") {
                    Task { _ = await tools.pcCommand("sshd_on") }
                } label: {
                    Text("Включить").font(.system(size: 12, weight: .semibold))
                        .frame(maxWidth: .infinity).padding(.vertical, 7)
                        .foregroundStyle(.indigo).glassPill(tint: .indigo)
                }
                .buttonStyle(.plain)
                HintedButton(title: "Выключить sshd",
                             explain: "Служба sshd остановится: Muse потеряет SSH-доступ к ПК, пока вы не включите её снова. PickleBridge (мост к ПК) и PickleTempSync продолжат работать — они не используют sshd.",
                             danger: true, confirmTitle: "Остановить") {
                    Task { _ = await tools.pcCommand("sshd_off") }
                } label: {
                    Text("Выключить").font(.system(size: 12, weight: .semibold))
                        .frame(maxWidth: .infinity).padding(.vertical, 7)
                        .foregroundStyle(.red).glassPill(tint: .red)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: .indigo, padding: 0)
    }

    // MARK: - v4.2.4: живые службы ПК

    private var servicesCard: some View {
        let info = tools.pcServices
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: "gearshape.2.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent)
                Text("Службы ПК")
                    .font(.system(size: 12, weight: .bold))
                if tools.isLoadingPCServices {
                    ProgressView().scaleEffect(0.5).frame(width: 10, height: 10)
                }
                Spacer(minLength: 4)
                if let ms = info?.bridgeMs {
                    Text("мост \(ms) мс")
                        .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(ms < 300 ? Color.green : Color.orange)
                } else if info != nil {
                    Text("мост не отвечает")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.orange)
                }
            }
            let rows = serviceRows(info)
            if rows.isEmpty {
                Text(tools.isLoadingPCServices ? "Спрашиваю ПК по SSH…"
                                               : (info?.error ?? "нет данных"))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                    ForEach(rows) { row in
                        HStack(spacing: 5) {
                            Circle()
                                .fill(row.isRunning ? Color.green : Color.orange)
                                .frame(width: 6, height: 6)
                            Text(row.name)
                                .font(.system(size: 10, weight: .medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            Spacer(minLength: 0)
                            Text(row.isRunning ? "ок" : "нет")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(row.isRunning ? Color.green : Color.orange)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 5)
                        .background(Color.primary.opacity(0.04),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
                Text("Опрос идёт по SSH с роутера, поэтому виден даже когда мост лежит.")
                    .font(.system(size: 8.5))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(corner: 18, tint: accent)
    }

    private func serviceRows(_ info: PCServices?) -> [PCServiceRow] {
        guard let list = info?.services else { return [] }
        return list
    }

    // MARK: - Буфер iPhone ↔ ПК

    private var clipboardCard: some View {
        let looksLikeURL = clipText.lowercased().hasPrefix("http://")
            || clipText.lowercased().hasPrefix("https://")
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(accent)
                Text("Буфер и ссылки на ПК")
                    .font(.system(size: 11, weight: .bold))
                Spacer()
                Button {
                    Haptics.tap()
                    clipText = UIPasteboard.general.string ?? ""
                    clipNote = clipText.isEmpty ? "Буфер iPhone пуст" : "Взято из буфера iPhone"
                } label: {
                    Label("Из буфера", systemImage: "arrow.down.doc")
                        .font(.system(size: 9.5, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .foregroundStyle(.secondary)
                        .glassPill(tint: accent)
                }
                .buttonStyle(.plain)
            }
            ZStack(alignment: .topLeading) {
                TextEditor(text: $clipText)
                    .font(.system(size: 11.5, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 62, maxHeight: 110)
                    .padding(4)
                if clipText.isEmpty {
                    Text("Текст или ссылка для ПК…")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .padding(.top, 10)
                        .padding(.leading, 9)
                        .allowsHitTesting(false)
                }
            }
            .background(Color.primary.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous))

            HStack(spacing: 6) {
                clipButton(title: "В буфер ПК", icon: "doc.on.clipboard.fill", tint: .blue) {
                    await sendClip()
                }
                clipButton(title: "В Brave", icon: "safari.fill", tint: .green,
                           enabled: looksLikeURL) {
                    await openOnPC()
                }
                clipButton(title: "С ПК", icon: "arrow.down.to.line", tint: .orange) {
                    await fetchClip()
                }
                if clipBusy { ProgressView().scaleEffect(0.6) }
                Spacer(minLength: 0)
            }

            if !clipFetched.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Буфер с ПК")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                    Text(clipFetched)
                        .font(.system(size: 10.5, design: .monospaced))
                        .lineLimit(4)
                        .textSelection(.enabled)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.10),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            if let clipNote {
                Text(clipNote)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("ПК забирает команды раз в минуту — буфер применится и ответ придёт в течение этого времени.")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private func clipButton(title: String, icon: String, tint: Color,
                            enabled: Bool = true,
                            action: @escaping () async -> Void) -> some View {
        Button {
            Haptics.tap()
            Task { await action() }
        } label: {
            Label(title, systemImage: icon)
                .font(.system(size: 10, weight: .semibold))
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .foregroundStyle(enabled ? tint : Color.secondary.opacity(0.6))
                .glassPill(tint: tint, active: false)
        }
        .buttonStyle(.plain)
        .disabled(!enabled || clipBusy)
    }

    private func sendClip() async {
        clipBusy = true
        let error = await tools.pcClipboardSet(clipText)
        clipBusy = false
        clipNote = error ?? "Отправлено: на ПК нажмите Ctrl+V"
    }

    private func openOnPC() async {
        clipBusy = true
        let error = await tools.pcOpenURL(clipText)
        clipBusy = false
        clipNote = error ?? "Ссылка откроется в браузере ПК"
    }

    private func fetchClip() async {
        clipBusy = true
        clipNote = "Жду ответ ПК (до минуты)…"
        let text = await tools.pcClipboardFetch(previousId: tools.pcClip?.id)
        clipBusy = false
        if let text, !text.isEmpty {
            clipFetched = text
            UIPasteboard.general.string = text
            Haptics.success()
            clipNote = "Буфер ПК скопирован в iPhone"
        } else {
            Haptics.error()
            clipNote = "ПК не ответил — проверьте, что он включён"
        }
    }

    private var commandsCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            ToolSectionHeader(title: "Управление", icon: "button.programmable", tint: .red)
            HintedButton(title: "Очистить RAM",
                         explain: "На ПК запустится MemReduct и освободит память. Открытые программы не закроются.") {
                confirmAction = "memreduct"
            } label: {
                actionLabel("Очистить RAM", icon: "memorychip", tint: .blue)
            }
            .buttonStyle(.plain)
            HintedButton(title: "Перезагрузить ПК",
                         explain: "Windows перезагрузится. Это необратимо, пока ПК снова не загрузится.",
                         danger: true, confirmTitle: "Перезагрузить") {
                confirmAction = "reboot"
            } label: {
                actionLabel("Перезагрузить", icon: "arrow.clockwise.circle", tint: .orange)
            }
            .buttonStyle(.plain)
            HintedButton(title: "Выключить ПК",
                         explain: "ПК выключится, и включить его удалённо не получится.",
                         danger: true, confirmTitle: "Выключить") {
                confirmAction = "shutdown"
            } label: {
                actionLabel("Выключить", icon: "power", tint: .red)
            }
            .buttonStyle(.plain)
            if let ack = tools.pc?.ack {
                Text("Последняя команда: \(ack.cmd ?? "") — \(ack.ok == true ? "выполнена" : "ошибка")")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            if let pending = tools.pc?.pending, pending.cmd != nil {
                Text("Ждёт выполнения: \(pending.cmd ?? "")")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: .red, padding: 0)
    }

    private func actionLabel(_ text: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold))
            Text(text).font(.system(size: 13, weight: .semibold))
            Spacer()
            if tools.pcWorking { ProgressView().scaleEffect(0.7) }
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity)
        .glassPill(tint: tint)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 5) {
            ToolSectionHeader(title: "Как это работает", icon: "lock.shield", tint: .secondary)
            Text("ПК раз в минуту пишет отчёт в шару Music, а команды читает оттуда же. Разрешены только три: очистка RAM, перезагрузка, выключение. Произвольные команды с шары не выполняются.")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .glassCard(corner: 18, padding: 0)
    }
}

// MARK: - Радар соединений OpenClash

struct ConnectionsRadarView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var search = ""
    @State private var live = true
    @State private var confirmCloseAll = false

    private var accent: Color { theme.colorScheme == .dark ? .purple : Color(red: 0.55, green: 0.36, blue: 0.92) }

    private var rows: [ConnectionRow] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return tools.connections }
        return tools.connections.filter {
            $0.host.lowercased().contains(q) || $0.destination.contains(q)
                || $0.source.contains(q) || $0.chain.lowercased().contains(q)
                || $0.rule.lowercased().contains(q)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 8) {
                    totals
                    ForEach(rows) { row in
                        connectionCard(row)
                    }
                    if rows.isEmpty {
                        Text(tools.isLoadingConnections ? "Опрашиваю OpenClash…" : "Соединений нет")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.top, 26)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 24)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Радар соединений")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: "Домен, IP или правило")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 12) {
                        Button {
                            live.toggle()
                            Haptics.tap()
                        } label: {
                            Image(systemName: live ? "pause.circle" : "play.circle")
                        }
                        Button(role: .destructive) {
                            confirmCloseAll = true
                        } label: {
                            Image(systemName: "xmark.circle")
                        }
                    }
                }
            }
            .task {
                // опрос только пока открыт экран: 2,5 секунды
                await tools.loadConnections()
                while !Task.isCancelled && live {
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    if Task.isCancelled || !live { break }
                    await tools.loadConnections()
                }
            }
            .alert("Разорвать все соединения?", isPresented: $confirmCloseAll) {
                Button("Разорвать", role: .destructive) {
                    Task { _ = await tools.closeConnection(nil) }
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Все активные соединения через OpenClash закроются. Приложения переподключатся сами.")
            }
        }
    }

    private var totals: some View {
        HStack(spacing: 8) {
            StatTile(title: "Соединений", value: "\(tools.connections.count)",
                     caption: live ? "живой опрос 2,5 с" : "пауза", tint: accent, icon: "antenna.radiowaves.left.and.right")
            StatTile(title: "Скачано", value: ToolFormat.bytes(tools.connTotals.down),
                     tint: .green, icon: "arrow.down")
            StatTile(title: "Отдано", value: ToolFormat.bytes(tools.connTotals.up),
                     tint: .orange, icon: "arrow.up")
        }
    }

    private func connectionCard(_ row: ConnectionRow) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(row.host.isEmpty ? row.destination : row.host)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    if let name = tools.aghNameResolver?(row.source), !name.isEmpty {
                        Text("\(name) · \(row.source)")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                if !row.port.isEmpty {
                    Text(":" + row.port)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if !row.host.isEmpty {
                    Menu {
                        Button {
                            Haptics.warning()
                            Task { await client.toggleBlockDomain(row.host, block: true) }
                        } label: {
                            Label("Заблокировать \(row.host) в AGH", systemImage: "hand.raised.fill")
                        }
                        Button {
                            UIPasteboard.general.string = row.host
                            Haptics.success()
                        } label: {
                            Label("Скопировать домен", systemImage: "doc.on.doc")
                        }
                        Button {
                            Haptics.warning()
                            Task {
                                _ = await tools.closeConnection(row.id)
                                await tools.loadConnections()
                            }
                        } label: {
                            Label("Закрыть соединение", systemImage: "scissors")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                Button {
                    Haptics.warning()
                    Task {
                        _ = await tools.closeConnection(row.id)
                        await tools.loadConnections()
                    }
                } label: {
                    Image(systemName: "scissors")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.red.opacity(0.8))
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: 6) {
                chip(row.source.isEmpty ? "—" : row.source, tint: .blue)
                if !row.chain.isEmpty { chip(row.chain, tint: accent) }
                if !row.rule.isEmpty { chip(row.rule, tint: .secondary) }
            }
            HStack(spacing: 10) {
                Label(ToolFormat.bytes(row.download), systemImage: "arrow.down")
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(.green)
                Label(ToolFormat.bytes(row.upload), systemImage: "arrow.up")
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(.orange)
                if !row.network.isEmpty {
                    Text(row.network.uppercased())
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .glassCard(corner: 14, padding: 0)
    }

    private func chip(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(tint)
            .background(tint.opacity(0.13), in: Capsule())
    }
}

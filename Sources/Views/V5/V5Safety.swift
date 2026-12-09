import SwiftUI
import LocalAuthentication

// MARK: - v5.0.2: «Слепки» — точки сохранения конфигов и откат
//
// Сервер: `/root/safety/snapshot.sh` снимает конфиги перед изменениями,
// `/root/safety/rollback.sh <ts>` возвращает их, `/root/safety/verify.sh`
// проверяет, что дом жив. Приложение говорит с ними через новый CGI
// `/cgi-bin/safety` (только чтение списка, проверка сумм и запуск откатa в фоне).
//
// Откат не выполняется из приложения напрямую: CGI отрывает `rollback.sh` в фон
// и сразу отвечает. Поэтому экран после нажатия честно ждёт роутер, а не «делает
// вид», что всё уже вернулось.

struct SafetySnapshotsView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var confirmTarget: SafetySnapshot?
    @State private var phase: SafetyPhase = .idle
    @State private var failedStates: [SafetySnapshot]?
    @State private var note: String?
    @State private var pollMisses = 0

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }
    private var list: SafetyListResponse? { tools.safetyList }
    private var snapshots: [SafetySnapshot] { list?.items ?? [] }

    enum SafetyPhase: Equatable {
        case idle
        /// Откат запущен, ждём, пока роутер перезапустит сервисы.
        case waiting
        /// Роутер не отвечает — скорее всего перезагружается.
        case away
    }

    var body: some View {
        NavigationStack {
            List {
                statusSection
                snapshotsSection
                failedSection
                aboutSection
            }
            .glassListBackground()
            .navigationTitle("Слепки")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Haptics.tap()
                        Task { await tools.loadSafety() }
                    } label: {
                        if tools.isLoadingSafety {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(tools.isLoadingSafety)
                }
            }
            .refreshable {
                await tools.loadSafety()
                failedStates = await tools.loadSafetyFailed()
            }
            .task {
                if tools.safetyList == nil { await tools.loadSafety() }
                if failedStates == nil { failedStates = await tools.loadSafetyFailed() }
            }
            .task(id: phase) { await watchRestore() }
            .sheet(item: $confirmTarget) { target in
                SafetyRestoreConfirmSheet(snapshot: target) { code in
                    confirmTarget = nil
                    Task { await startRestore(target, code: code) }
                }
                .environmentObject(tools)
                .environmentObject(theme)
            }
        }
    }

    // MARK: - Состояние

    @ViewBuilder
    private var statusSection: some View {
        Section {
            if phase == .waiting {
                banner(icon: "arrow.triangle.2.circlepath",
                       tint: .orange,
                       title: "Откат пошёл",
                       text: "Роутер раскладывает конфиги и перезапускает сервисы. Связь может пропасть на 1–3 минуты — вернись чуть позже, приложение само подхватит роутер, когда он ответит.")
            }
            if phase == .away {
                banner(icon: "wifi.exclamationmark",
                       tint: .orange,
                       title: "Роутер перезагружается",
                       text: "CGI не отвечает — это нормально после откатa: rollback.sh сам перезагружает роутер, если проверка не прошла. Подожди 1–3 минуты и нажми «Попробовать снова».")
                Button {
                    Haptics.tap()
                    phase = .waiting
                } label: {
                    Label("Попробовать снова", systemImage: "arrow.clockwise")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(accent)
                }
            }
            if list?.restore?.busy == true, phase == .idle {
                banner(icon: "lock.fill",
                       tint: .orange,
                       title: "Откат уже идёт",
                       text: "На роутере занят замок восстановления. Второй откат поверх первого не запустится — дождись окончания.")
            }
            if let note {
                Text(note)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Label("Память роутера", systemImage: "memorychip")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text(memLabel)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(memTint)
            }
            if let error = tools.lastError, !error.isEmpty, phase == .idle {
                Text(error)
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
            }
        }
    }

    private var memLabel: String {
        guard let mb = list?.memAvailableMb else { return "—" }
        return "\(mb) МБ свободно"
    }

    private var memTint: Color {
        guard let mb = list?.memAvailableMb else { return .secondary }
        if mb < 300 { return .red }
        if mb < 450 { return .orange }
        return .green
    }

    private func banner(icon: String, tint: Color, title: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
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

    // MARK: - Список слепков

    @ViewBuilder
    private var snapshotsSection: some View {
        Section {
            if snapshots.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text(tools.isLoadingSafety ? "Читаю слепки…" : "Слепков пока нет")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("Слепок снимается на роутере перед изменениями: `snapshot.sh \"причина\"`. После этого он появится здесь.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 3)
            } else {
                ForEach(snapshots) { item in
                    snapshotRow(item)
                }
            }
        } header: {
            HStack {
                Text("Слепки · \(snapshots.count)")
                Spacer(minLength: 0)
                if snapshots.count > 1 {
                    Button {
                        Haptics.tap()
                        Task { await verifyAll() }
                    } label: {
                        Text("Проверить все")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(accent)
                    .textCase(nil)
                }
            }
        } footer: {
            Text("Слепок — это config.tar.gz с /etc/config, AdGuard Home, OpenClash, xray_sr, cron и www_apps (без тяжёлых .ipa и баз), плюс uci, iptables и crontab текстом и манифест SHA256. Восстановление по умолчанию не трогает данные AGH и qBittorrent.")
                .font(.caption2)
        }
    }

    private func snapshotRow(_ item: SafetySnapshot) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.dateLabel)
                        .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                    Text(item.reasonLabel)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(item.sizeLabel)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    verifyBadge(item)
                }
            }

            HStack(spacing: 8) {
                Button {
                    Haptics.tap()
                    Task { await tools.verifySafety(item.ts) }
                } label: {
                    HStack(spacing: 4) {
                        if tools.safetyWorkingTs == item.ts {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "checkmark.seal")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        Text("Проверить")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(accent)
                }
                .buttonStyle(.plain)
                .disabled(tools.safetyWorkingTs != nil || phase != .idle)

                Spacer(minLength: 0)

                Button {
                    Haptics.warning()
                    confirmTarget = item
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.uturn.backward.circle")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Восстановить")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
                .disabled(phase != .idle || item.hasConfig == false)
            }
            if let verify = tools.safetyVerify[item.ts], verify.ok == false,
               let detail = verify.detail?.first {
                Text(detail)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.red.opacity(0.85))
            }
        }
        .padding(.vertical, 2)
    }

    private func verifyBadge(_ item: SafetySnapshot) -> some View {
        let status: SafetyVerifyStatus = {
            if let fresh = tools.safetyVerify[item.ts] {
                return fresh.ok == true ? .ok : .fail
            }
            return item.verifyStatus
        }()
        let color: Color = {
            switch status {
            case .ok: return .green
            case .fail: return .red
            case .unchecked: return .secondary
            }
        }()
        return Text(status.title)
            .font(.system(size: 8.5, weight: .bold))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }

    // MARK: - Сломанные состояния

    @ViewBuilder
    private var failedSection: some View {
        Section {
            if let failedStates, !failedStates.isEmpty {
                ForEach(failedStates) { item in
                    HStack(spacing: 8) {
                        Image(systemName: "clock.badge.exclamationmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.orange)
                            .frame(width: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.dateLabel)
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                            Text("состояние до отката")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        Text(item.sizeLabel)
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Text("Пока пусто — здесь появятся состояния, которые сохранятся автоматически перед каждым откатом.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Сохранённые сломанные состояния")
        } footer: {
            Text("Только просмотр: перед откатом rollback.sh складывает текущие конфиги в snap/failed-<время>, чтобы можно было разобраться, что именно сломалось.")
                .font(.caption2)
        }
    }

    private var aboutSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 5) {
                Text("Что делает «Восстановить»")
                    .font(.system(size: 12, weight: .semibold))
                Text("Роутер разложит файлы слепка обратно: /etc/config (сеть, Wi-Fi, фаервол), cron, /www_apps с CGI, AdGuard Home, OpenClash и xray. Затем перезапустит сеть, фаервол, DNS, фильтр и туннель, проверит, что дом жив, и перезагрузится, если проверка не прошла.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Text("Текущее состояние (возможно, сломанное) сохраняется в «failed» — его видно выше. Данные AdGuard Home и торрентов не откатываются.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
        }
    }

    // MARK: - Действия

    private func verifyAll() async {
        for item in snapshots {
            if tools.safetyWorkingTs != nil { break }
            _ = await tools.verifySafety(item.ts)
        }
        note = "Проверка сумм: \(snapshots.count) слепков проверено."
    }

    private func startRestore(_ target: SafetySnapshot, code: String) async {
        note = nil
        phase = .waiting
        pollMisses = 0
        let res = await tools.restoreSafety(target.ts, code: code)
        if res?.ok != true {
            phase = .idle
            switch res?.code {
            case "bad_code":
                note = "Код не подошёл — откат не запущен. Проверь последние 8 символов ключа восстановления."
            case "busy":
                note = "Откат уже идёт — второй раз не запускаю."
            case "low_mem":
                note = "На роутере мало памяти — откат не запущен. Попробуй через минуту."
            default:
                note = res?.error ?? tools.lastError ?? "откат не запустился"
            }
        }
    }

    /// Пока идёт phases .waiting — тихо спрашиваем список каждые 3 секунды.
    /// Если роутер молчит (перезагружается) — переходим в .away без «ошибки».
    private func watchRestore() async {
        guard phase == .waiting else { return }
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if Task.isCancelled { break }
            let ok = await tools.loadSafety(silent: true)
            if ok {
                pollMisses = 0
                if tools.safetyList?.restore?.busy != true {
                    phase = .idle
                    note = "Роутер отвечает — откат закончен. Проверь журнал и связь с улицы."
                    failedStates = await tools.loadSafetyFailed()
                    break
                }
            } else {
                pollMisses += 1
                if pollMisses >= 3 {
                    phase = .away
                    break
                }
            }
        }
    }
}

// MARK: - Подтверждение откатa

/// Подтверждение сделано не «свайпом», а кодом из 8 символов (последние 8 символов
/// ключа восстановления) плюс Face ID, если он есть: откат перезапускает сервисы
/// и может перезагрузить роутер, случайный тап недопустим.
/// Сервер сверяет sha256 введённого кода со своей второй строкой в
/// `/root/safety/restore_confirm.hash` и без верного кода ничего не запускает.
struct SafetyRestoreConfirmSheet: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    let snapshot: SafetySnapshot
    let onConfirm: (String) -> Void

    @State private var code = ""
    @State private var authNote: String?
    @State private var working = false

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }
    private var clean: String {
        code.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
    }
    private var ready: Bool { clean.count == 8 }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    InfoRow(name: "Слепок", value: snapshot.dateLabel)
                    InfoRow(name: "Размер", value: snapshot.sizeLabel)
                    InfoRow(name: "Причина", value: snapshot.reasonLabel)
                    InfoRow(name: "Проверка", value: snapshot.verifyStatus.title,
                            tint: snapshot.verifyStatus == .ok ? .green
                                  : (snapshot.verifyStatus == .fail ? .red : .secondary))
                } header: {
                    Text("Вернётся из слепка")
                } footer: {
                    Text("Если слепок не проверялся, нажми «Проверить» в списке: восстановление лучше делать из слепка, у которого суммы сходятся.")
                        .font(.caption2)
                }

                Section {
                    bullet("Конфиги роутера: сеть, Wi-Fi, фаервол, DHCP", "network")
                    bullet("Cron и расписания", "clock")
                    bullet("/www_apps: CGI и приложения", "shippingbox")
                    bullet("AdGuard Home и его правила", "shield.lefthalf.filled")
                    bullet("OpenClash и xray_sr", "arrow.triangle.branch")
                } header: {
                    Text("Что именно вернётся")
                }

                Section {
                    Label("Сервисы перезапустятся, связь может пропасть на 1–3 минуты.", systemImage: "wifi.exclamationmark")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.orange)
                    Label("Текущее (возможно, сломанное) состояние сохранится в «failed».", systemImage: "clock.badge.exclamationmark")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Label("Если проверка не пройдёт, роутер перезагрузится сам.", systemImage: "power")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Что будет во время откатa")
                }

                Section {
                    TextField("8 символов", text: $code)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .textContentType(.password)
                        .font(.system(size: 15, weight: .semibold, design: .monospaced))
                        .onChange(of: code) { _, value in
                            // Только буквы и цифры, не больше восьми — код не прощает мусора.
                            let filtered = value.uppercased()
                                .filter { $0.isLetter || $0.isNumber }
                            let clipped = String(filtered.prefix(8))
                            if clipped != value { code = clipped }
                        }
                } header: {
                    Text("Код восстановления")
                } footer: {
                    Text("Код — последние 8 символов ключа восстановления. Он лежит в „Паролях“ как Flint 4 recovery.")
                        .font(.caption2)
                }

                Section {
                    Button {
                        Haptics.warning()
                        Task { await confirm() }
                    } label: {
                        HStack {
                            Spacer()
                            if working {
                                ProgressView().controlSize(.small)
                            } else {
                                Label("Восстановить сейчас", systemImage: "arrow.uturn.backward.circle.fill")
                                    .font(.system(size: 13, weight: .semibold))
                            }
                            Spacer()
                        }
                    }
                    .disabled(!ready || working)
                    .foregroundStyle(ready ? Color.red : Color.secondary)
                } footer: {
                    if let authNote {
                        Text(authNote)
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    } else {
                        Text("Если включён Face ID, приложение попросит подтвердить лицо. Код проверяет роутер: без верного кода откат не запустится.")
                            .font(.caption2)
                    }
                }
            }
            .navigationTitle("Восстановить?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
            }
        }
    }

    private func confirm() async {
        guard ready, !working else { return }
        working = true
        authNote = nil
        defer { working = false }
        let passed = await authenticate()
        guard passed else { return }
        onConfirm(clean)
        dismiss()
    }

    /// Face ID / Touch ID / код-пароль iPhone, если устройство это умеет.
    /// Нет биометрии — не блокируем: код всё равно проверяет роутер.
    private func authenticate() async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            authNote = "Face ID недоступен — подтверждаю только кодом."
            return true
        }
        do {
            let ok = try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: "Восстановить конфиги роутера из слепка")
            if !ok { authNote = "Лицо не подтверждено — откат не запущен." }
            return ok
        } catch {
            authNote = "Face ID не подтверждён: \(error.localizedDescription)"
            return false
        }
    }

    private func bullet(_ text: String, _ icon: String) -> some View {
        Label {
            Text(text).font(.system(size: 11.5))
        } icon: {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(accent)
        }
    }
}


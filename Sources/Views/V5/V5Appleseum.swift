import SwiftUI
import UIKit

// MARK: - v5.3.3: Appleseum — установка приложений с iPhone без App Store
//
// Служба живёт на Flint 4 (`192.168.8.1:8096`, HTTPS-манифесты на `:8449`) и
// специально сделана выключенной: пока её не включили кнопкой, она не держит
// ни памяти, ни портов. Всё управление — через CGI `/cgi-bin/appleseum`
// (`GET` — статус, `POST {"action":"start"|"stop"}` — включить/выключить).
//
// Экран показывает честное состояние («Выключен · 0 МБ RAM» / «Работает на
// порту 8096 · N МБ»), тумблер и кнопку «Открыть веб-интерфейс» — с iPhone по
// домашнему Wi-Fi она открывается сразу, с улицы недоступна по замыслу.

struct V5AppleseumView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }
    private var state: AppleseumState? { tools.appleseum }
    private var running: Bool { state?.running == true }
    private var port: Int { state?.port ?? 8096 }
    private var webURL: URL? { URL(string: state?.url ?? "http://192.168.8.1:8096") }

    // v6.2: добавление приложений по ссылке
    @State private var appURL = ""
    @State private var downloadIPA = false

    private var selectedAccount: AppleseumAccount? {
        tools.appleseumAccounts.first { $0.sessionId == tools.appleseumActiveSession }
            ?? tools.appleseumAccounts.first
    }

    private var accountLine: String {
        guard let account = selectedAccount else { return "Аккаунт не выбран" }
        let country = account.countryBadge.map { " · \($0)" } ?? ""
        let active = account.sessionId == tools.appleseumActiveSession ? "" : " · не активный"
        return account.title + country + active
    }

    /// Живая подпись хода операции: CGI пишет стадию в файл на роутере.
    private var acquireStageText: String {
        switch tools.appleseumAcquireStage {
        case "starting": return "Запускаю службу Appleseum…"
        case "switching": return "Переключаю аккаунт Apple ID…"
        case "acquiring": return "Добавляю приложение на аккаунт…"
        case "acquired": return "Добавлено, готовлю каталог…"
        case "catalog": return "Обновляю каталог покупок…"
        case "downloading":
            return tools.appleseumAcquirePercent > 0
                ? "Скачиваю .ipa на SSD · \(tools.appleseumAcquirePercent)%"
                : "Скачиваю .ipa на SSD…"
        case "done": return "Готово"
        case "error": return "Ошибка"
        default: return "Готовлю запрос…"
        }
    }

    private func sizeText(_ bytes: Int?) -> String? {
        guard let bytes, bytes > 0 else { return nil }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(bytes))
    }

    private var canAdd: Bool {
        !tools.appleseumAcquiring && !appURL.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Говорим честно: служба выключена в автозапуске — сама после перезагрузки не встанет.
    private var autostartNote: String {
        state?.enabled == true ? "запускается после перезагрузки" : "не стартует сам при загрузке"
    }

    private var statusLine: String {
        if tools.isLoadingAppleseum && state == nil { return "Спрашиваю роутер…" }
        guard let state else { return "Нет ответа от роутера" }
        if running {
            let ram = state.ramMb ?? 0
            return "Работает на порту \(port) · \(ram) МБ RAM"
        }
        return "Выключен · 0 МБ RAM"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    statusCard
                    toggleCard
                    addCard
                    accountsCard
                    webCard
                    note
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, 26)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Appleseum")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .task {
                await tools.loadAppleseum()
                await tools.appleseumSavedAccounts()
            }
            .refreshable {
                await tools.loadAppleseum()
                await tools.appleseumSavedAccounts()
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: - Статус

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                ZStack {
                    Circle().fill((running ? Color.green : accent).opacity(0.14))
                        .frame(width: 32, height: 32)
                    Image(systemName: running ? "shippingbox.fill" : "shippingbox")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(running ? .green : accent)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("Appleseum")
                        .font(.system(size: 13.5, weight: .bold))
                    Text(statusLine)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if tools.isLoadingAppleseum || tools.appleseumWorking {
                    ProgressView().scaleEffect(0.7).frame(width: 16, height: 16)
                }
            }
            if let pid = state?.pid, running {
                Text("PID \(pid) · \(autostartNote)")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    // MARK: - Тумблер

    private var toggleCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            ToolSectionHeader(title: "Включить / выключить", icon: "power", tint: accent)

            Toggle(isOn: Binding(
                get: { running },
                set: { want in
                    if tools.appleseumWorking { return }
                    Task {
                        if want {
                            await tools.appleseumStart()
                        } else {
                            await tools.appleseumStop()
                        }
                    }
                }
            )) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(running ? "Включён" : "Выключен")
                        .font(.system(size: 13, weight: .semibold))
                    Text(running ? "держит порт \(port) и ~20 МБ RAM" : "не держит память и порты")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
            }
            .tint(accent)
            .disabled(tools.appleseumWorking || state == nil)

            Text("Включается по требованию: нажал — служба поднялась за пару секунд, выключил — память сразу вернулась роутеру.")
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }

    // MARK: - Добавить по ссылке App Store (v6.2)

    private var addCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            ToolSectionHeader(title: "Добавить по ссылке App Store", icon: "plus.app", tint: accent)

            Menu {
                if tools.appleseumAccounts.isEmpty {
                    Text("Сохранённых аккаунтов нет")
                } else {
                    ForEach(tools.appleseumAccounts) { account in
                        Button {
                            Haptics.select()
                            Task { _ = await tools.appleseumSwitchAccount(account) }
                        } label: {
                            Label("\(account.title) · \(account.countryBadge ?? "—")",
                                  systemImage: account.sessionId == tools.appleseumActiveSession
                                      ? "checkmark.circle.fill" : "circle")
                        }
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "person.crop.circle")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Apple ID")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                        Text(accountLine)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 7)
                .padding(.horizontal, 10)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.05)))
            }
            .disabled(tools.appleseumAcquiring || tools.appleseumAccounts.isEmpty)

            HStack(spacing: 6) {
                TextField("https://apps.apple.com/…/id…", text: $appURL)
                    .font(.system(size: 12, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .padding(.vertical, 8)
                    .padding(.horizontal, 10)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.primary.opacity(0.05)))
                    .disabled(tools.appleseumAcquiring)
                Button {
                    if let text = UIPasteboard.general.string {
                        appURL = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        Haptics.tap()
                    }
                } label: {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(accent.opacity(0.14)))
                        .foregroundStyle(accent)
                }
                .buttonStyle(.plain)
                .disabled(tools.appleseumAcquiring)
            }

            Toggle(isOn: $downloadIPA) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Сразу скачать .ipa на SSD")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(downloadIPA ? "файл появится в Pickle/Apps и будет ждать установки"
                                     : "только добавить на аккаунт, без файла")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
            }
            .tint(accent)
            .disabled(tools.appleseumAcquiring)

            Button {
                Haptics.tap()
                let link = appURL.trimmingCharacters(in: .whitespacesAndNewlines)
                Task {
                    _ = await tools.appleseumAcquire(url: link,
                                                     sessionId: selectedAccount?.sessionId,
                                                     download: downloadIPA)
                }
            } label: {
                HStack(spacing: 8) {
                    if tools.appleseumAcquiring {
                        ProgressView().scaleEffect(0.75).tint(.white)
                    } else {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    Text(tools.appleseumAcquiring ? acquireStageText : "Добавить на аккаунт")
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(canAdd ? accent : Color.primary.opacity(0.08)))
                .foregroundStyle(canAdd ? Color.white : Color.secondary)
            }
            .buttonStyle(.plain)
            .disabled(!canAdd)

            Text("Служба запустится, добавит приложение и сама выключится — на роутере останется 0 МБ RAM. Платные приложения не добавляются.")
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)

            if let result = tools.appleseumAcquire {
                acquireOutcome(result)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }

    @ViewBuilder
    private func acquireOutcome(_ result: AppleseumAcquireResult) -> some View {
        if result.ok == true {
            let status = result.status == "already_owned" ? "уже было на аккаунте" : "добавлено"
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.green)
                    Text("\(result.downloaded == true ? "Скачано" : "Добавлено") на \(result.accountEmail ?? "аккаунт")")
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                }
                Text(status)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                if result.downloaded == true {
                    let size = sizeText(result.size).map { " · \($0)" } ?? ""
                    Text(".ipa \(result.version ?? "") \(size) → Pickle/Apps")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                if let warning = result.warning, !warning.isEmpty {
                    Text(warning)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.orange)
                }
                Text(result.appleseumStopped == true ? "Appleseum выключен · 0 МБ RAM" : "Appleseum остался включён")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
            }
            .padding(.top, 2)
        } else {
            HStack(alignment: .top, spacing: 5) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.red)
                Text(result.error ?? "Не получилось добавить приложение")
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
            }
            .padding(.top, 2)
        }
    }

    // MARK: - Сохранённые аккаунты (v6.2)

    private var accountsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                ToolSectionHeader(title: "Сохранённые аккаунты", icon: "person.2", tint: accent)
                Button {
                    Haptics.tap()
                    Task { _ = await tools.appleseumSavedAccounts() }
                } label: {
                    if tools.isLoadingAppleseumAccounts {
                        ProgressView().scaleEffect(0.6).frame(width: 18, height: 14)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .semibold))
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(accent)
                .disabled(tools.isLoadingAppleseumAccounts || tools.appleseumAcquiring)
            }

            if tools.appleseumAccounts.isEmpty {
                Text("Сохранённых аккаунтов пока нет. Открой веб-интерфейс и включи «Сохранить сессию» на нужном аккаунте — он появится здесь.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(tools.appleseumAccounts) { account in
                    accountRow(account)
                }
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }

    private func accountRow(_ account: AppleseumAccount) -> some View {
        let active = account.sessionId == tools.appleseumActiveSession
        let busy = tools.appleseumAccountWorking == account.id
        return HStack(spacing: 8) {
            Image(systemName: active ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(active ? accent : Color.secondary.opacity(0.5))

            VStack(alignment: .leading, spacing: 1) {
                Text(account.title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                Text([account.countryBadge, active ? "активный" : nil, account.isPinned ? "сессия сохранена" : nil]
                    .compactMap { $0 }
                    .joined(separator: " · "))
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)

            if busy {
                ProgressView().scaleEffect(0.6).frame(width: 20, height: 16)
            } else {
                if !active {
                    Button {
                        Haptics.select()
                        Task { _ = await tools.appleseumSwitchAccount(account) }
                    } label: {
                        Text("Войти")
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.vertical, 4)
                            .padding(.horizontal, 8)
                            .background(Capsule().fill(accent.opacity(0.14)))
                            .foregroundStyle(accent)
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    Haptics.tap()
                    Task { _ = await tools.appleseumPinAccount(account, pinned: !account.isPinned) }
                } label: {
                    Image(systemName: account.isPinned ? "bookmark.fill" : "bookmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(account.isPinned ? accent : Color.secondary)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.primary.opacity(0.05)))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 5)
    }

    // MARK: - Открыть веб-интерфейс

    private var webCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "Веб-интерфейс", icon: "safari", tint: accent)

            Button {
                guard let webURL else { return }
                Haptics.tap()
                UIApplication.shared.open(webURL)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 13, weight: .semibold))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Открыть веб-интерфейс")
                            .font(.system(size: 13, weight: .semibold))
                        Text("http://192.168.8.1:\(port)")
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 2)
            }
            .buttonStyle(.plain)
            .disabled(!running)

            if !running {
                Text("Кнопка оживёт, когда служба включена.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }

    private var note: some View {
        Text("Appleseum ставит на iPhone приложения, которых нет в App Store: он собирает манифест установки и раздаёт пакеты по HTTPS прямо с роутера. Работает только в домашней сети и в VPN — снаружи порт закрыт намеренно. Твои Apple ID и пароли не проходят через роутер: вход только на стороне Apple.")
            .font(.system(size: 9.5))
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }
}

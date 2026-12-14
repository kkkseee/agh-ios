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
            .task { await tools.loadAppleseum() }
            .refreshable { await tools.loadAppleseum() }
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

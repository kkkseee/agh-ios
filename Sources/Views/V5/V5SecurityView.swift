import SwiftUI
import UIKit

// MARK: - v6.5: ключи доступа к роутеру (`X-AGH-Token`, `media_token`)
//
// После аудита 17-12-2026 опасные CGI на `:8089` меняют что-то только с
// заголовком `X-AGH-Token`. На роутере два режима: `compat` — свои устройства
// (iPhone Fibeo, Tailscale, loopback) проходят и без ключа, и `strict` — нужен
// ключ у всех. Экран показывает, есть ли ключ в Keychain, даёт забрать его с
// роутера одной кнопкой (выдаётся только своим устройствам) или вставить руками,
// и показывает токен медиасервера для потоков с SSD.

struct V5SecurityView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @ObservedObject private var tokens = AGHTokenStore.shared

    @State private var manual = ""
    @State private var showManual = false
    @State private var message: String?

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    private var modeTitle: String {
        switch tokens.mode {
        case "strict": return "строгий: ключ нужен всем устройствам"
        case "compat": return "совместимый: свои устройства проходят и без ключа"
        default: return "ключ ещё не запрашивался"
        }
    }

    private var tokenLine: String {
        tokens.hasToken ? "ключ сохранён в Keychain" : "ключа нет — запросы идут без него"
    }

    private var updatedLine: String {
        guard let date = tokens.updatedAt else { return "ещё не получали" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "d MMMM, HH:mm"
        return "получен \(formatter.string(from: date))"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    statusCard
                    tokenCard
                    mediaCard
                    noteCard
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, 26)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Безопасность")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .task {
                tokens.baseURL = tools.baseURL
                if !tokens.hasToken { _ = await tokens.fetch() }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: - Статус

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 9) {
                ZStack {
                    Circle().fill((tokens.hasToken ? Color.green : Color.orange).opacity(0.14))
                        .frame(width: 32, height: 32)
                    Image(systemName: tokens.hasToken ? "lock.shield.fill" : "lock.open")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(tokens.hasToken ? .green : .orange)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("Ключ доступа к роутеру")
                        .font(.system(size: 13.5, weight: .bold))
                    Text(tokenLine)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if tokens.isFetching {
                    ProgressView().scaleEffect(0.7).frame(width: 16, height: 16)
                }
            }

            Text(modeTitle)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Text(updatedLine)
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)

            if let error = tokens.lastError {
                Text(error)
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
            }
            if let message {
                Text(message)
                    .font(.system(size: 10))
                    .foregroundStyle(accent)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    // MARK: - Ключ

    private var tokenCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            ToolSectionHeader(title: "X-AGH-Token", icon: "key.fill", tint: accent)

            Button {
                Haptics.tap()
                Task {
                    tokens.baseURL = tools.baseURL
                    let ok = await tokens.fetch(force: true)
                    message = ok ? "Ключ получен с роутера" : nil
                    if ok { Haptics.success() } else { Haptics.error() }
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "arrow.down.circle")
                    Text(tokens.hasToken ? "Обновить ключ с роутера" : "Получить ключ с роутера")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .foregroundStyle(accent)
            }
            .buttonStyle(.plain)
            .disabled(tokens.isFetching)

            Button {
                Haptics.tap()
                showManual.toggle()
                if showManual { manual = tokens.token }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "square.and.pencil")
                    Text(showManual ? "Скрыть ручной ввод" : "Вставить ключ вручную")
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)

            if showManual {
                TextField("64 символа из /root/ghm/agh_token", text: $manual)
                    .font(.system(size: 11, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(9)
                    .background(Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                HStack(spacing: 8) {
                    Button("Сохранить") {
                        tokens.setToken(manual)
                        message = tokens.hasToken ? "Ключ сохранён" : "Ключ удалён"
                        Haptics.success()
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent)
                    Button("Удалить") {
                        tokens.setToken("")
                        manual = ""
                        message = "Ключ удалён"
                        Haptics.tap()
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.red)
                    Spacer()
                }
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }

    // MARK: - Медиа

    private var mediaCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ToolSectionHeader(title: "Токен медиасервера", icon: "play.rectangle", tint: .teal)
                Spacer(minLength: 4)
                Text(tokens.hasMediaToken ? "есть" : "нет")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tokens.hasMediaToken ? .green : .orange)
            }
            Text(tokens.hasMediaToken
                 ? "Потоки с SSD открываются по нему — файлы больше не отдаются всей сети без пароля."
                 : "Без токена медиасервер :8095 отдаёт файлы любому в домашней сети. Нажми «Получить ключ с роутера» — он придёт вместе с ключом доступа.")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }

    private var noteCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            ToolSectionHeader(title: "Зачем это", icon: "shield.lefthalf.filled", tint: accent)
            Text("Порт 8089 приложения — это управление роутером. Без ключа его мог использовать любой гость в Wi-Fi: добавить свой SSH-ключ, перезагрузить роутер, читать файлы SSD. Ключ лежит в Keychain и уходит в каждом запросе; на роутере он в /root/ghm/agh_token.")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }
}

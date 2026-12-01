import SwiftUI
import LocalAuthentication

/// Экран блокировки: Face ID / Touch ID / код-пароль iPhone.
/// Включается тумблером «Вход по Face ID» в настройках.
struct AppLockScreen: View {
    @Binding var unlocked: Bool
    @EnvironmentObject var theme: ThemeSettings
    @State private var message: String?
    @State private var working = false

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    var body: some View {
        ZStack {
            AuroraBackground(accent: accent)
            VStack(spacing: 14) {
                Image(systemName: "faceid")
                    .font(.system(size: 48, weight: .light))
                    .foregroundStyle(accent)
                Text("AdGuard Home Manager")
                    .font(.system(size: 17, weight: .semibold))
                Text("Заблокировано Face ID")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                if let message {
                    Text(message)
                        .font(.system(size: 11))
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 30)
                }
                Button {
                    Task { await unlock() }
                } label: {
                    HStack(spacing: 6) {
                        if working {
                            ProgressView().tint(.white).scaleEffect(0.7)
                        } else {
                            Image(systemName: "faceid")
                        }
                        Text("Войти")
                            .font(.system(size: 13.5, weight: .semibold))
                    }
                    .frame(maxWidth: 220)
                    .padding(.vertical, 10)
                    .foregroundStyle(.white)
                    .background(accent.opacity(0.88),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(working)
            }
            .padding(24)
        }
        .task { await unlock(auto: true) }
    }

    private func unlock(auto: Bool = false) async {
        guard !working else { return }
        working = true
        defer { working = false }
        let ctx = LAContext()
        ctx.localizedCancelTitle = "Отмена"
        var error: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            message = "На этом iPhone не настроены Face ID или код-пароль — вход свободный."
            unlocked = true
            return
        }
        do {
            let ok = try await ctx.evaluatePolicy(.deviceOwnerAuthentication,
                                                  localizedReason: "Открыть AdGuard Home Manager")
            if ok {
                Haptics.success()
                unlocked = true
            }
        } catch {
            if auto {
                message = "Нажмите «Войти», чтобы открыть приложение."
            } else {
                message = "Не получилось: \(error.localizedDescription)"
            }
        }
    }
}

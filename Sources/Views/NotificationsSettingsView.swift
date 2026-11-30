import SwiftUI
import UserNotifications

/// Четыре тумблера уведомлений рядом друг с другом: таймеры, лимит NextDNS,
/// переход VPN на резерв, температура ПК/роутера ≥ 80 °C.
struct NotificationsSettingsSection: View {
    @State private var timers = AppNotifications.shared.timersEnabled
    @State private var nextdns = AppNotifications.shared.nextdnsLimitEnabled
    @State private var reserve = AppNotifications.shared.vpnReserveEnabled
    @State private var temperature = AppNotifications.shared.temperatureEnabled
    @State private var denied = false

    var body: some View {
        Section {
            toggle("Уведомления о таймерах",
                   subtitle: "Конец паузы блокировки и возврат выбранного сервера OpenClash",
                   icon: "timer", tint: .orange, isOn: $timers) {
                AppNotifications.shared.timersEnabled = $0
            }
            toggle("Лимит NextDNS",
                   subtitle: "Остаток ниже 50 000 и ниже 10 000 запросов, один раз на порог в месяц",
                   icon: "chart.bar.doc.horizontal", tint: .blue, isOn: $nextdns) {
                AppNotifications.shared.nextdnsLimitEnabled = $0
            }
            toggle("Переход VPN на резерв",
                   subtitle: "Когда OpenClash уходит с основного узла на резервный",
                   icon: "arrow.triangle.branch", tint: .purple, isOn: $reserve) {
                AppNotifications.shared.reserveEnabled = $0
            }
            toggle("Температура ≥ 80 °C",
                   subtitle: "ПК DESKTOP-25QDF5U и роутер Flint 4, с паузой 30 минут",
                   icon: "thermometer.high", tint: .red, isOn: $temperature) {
                AppNotifications.shared.temperatureEnabled = $0
            }

            if denied {
                Text("Система запретила уведомления для этого приложения: включи их в Настройках iOS → AdGuard Home → Уведомления.")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
        } header: {
            Text("Уведомления")
        } footer: {
            Text("Проверки идут при каждом обновлении данных в приложении — без фоновых задач, чтобы не тратить батарею.")
                .font(.caption2)
        }
        .task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            denied = settings.authorizationStatus == .denied
        }
    }

    private func toggle(_ title: String, subtitle: String, icon: String, tint: Color,
                        isOn: Binding<Bool>, apply: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(
            get: { isOn.wrappedValue },
            set: { value in
                Haptics.tap()
                isOn.wrappedValue = value
                apply(value)
            }
        )) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.subheadline)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .tint(tint)
    }
}

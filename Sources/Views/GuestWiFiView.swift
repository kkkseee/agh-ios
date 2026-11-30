import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

// MARK: - QR-код Wi-Fi

enum QRCode {
    static func image(for text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
        let context = CIContext()
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    static func wifiPayload(ssid: String, password: String) -> String {
        // Точки с запятой и обратные слэши в SSID нужно экранировать по стандарту WIFI:
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: ";", with: "\\;")
                .replacingOccurrences(of: ",", with: "\\,")
                .replacingOccurrences(of: ":", with: "\\:")
        }
        return "WIFI:T:WPA;S:\(esc(ssid));P:\(esc(password));;"
    }
}

// MARK: - Гостевой Wi-Fi

struct GuestWiFiView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var ssid = "Home-Guest"
    @State private var password = ""
    @State private var minutes = 180
    @State private var showPassword = false
    @State private var showQR = false

    private var accent: Color { theme.accent ?? Color(red: 0.30, green: 0.72, blue: 0.68) }
    private let times = [60, 180, 360, 720, 1440, 0]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    status
                    if tools.guest?.enabled == true {
                        activeCard
                    } else {
                        formCard
                    }
                    rulesCard
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 26)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Гостевая сеть")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Закрыть") { dismiss() } }
            }
            .task {
                await tools.loadGuest()
                if password.isEmpty { password = GuestWiFiView.suggestPassword() }
                if let g = tools.guest, let s = g.ssid, !s.isEmpty { ssid = s }
            }
            .sheet(isPresented: $showQR) {
                qrSheet
            }
        }
    }

    private var status: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill((tools.guest?.enabled == true ? Color.green : Color.secondary)
                    .opacity(0.15)).frame(width: 40, height: 40)
                Image(systemName: tools.guest?.enabled == true ? "wifi" : "wifi.slash")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(tools.guest?.enabled == true ? Color.green : Color.secondary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(tools.guest?.enabled == true ? "Гостевая сеть включена" : "Гостевая сеть выключена")
                    .font(.system(size: 13.5, weight: .semibold))
                if let g = tools.guest, g.enabled == true {
                    Text(subtitle(g))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                } else {
                    Text("Отдельная сеть для гостей: свой пароль, изоляция от домашних устройств.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if tools.guestWorking { ProgressView() }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private func subtitle(_ g: GuestState) -> String {
        if let left = g.remainingSec, left > 0 {
            return "SSID \(g.ssid ?? "") · до \(ToolFormat.dayTime(Date().addingTimeInterval(TimeInterval(left))))"
        }
        return "SSID \(g.ssid ?? "") · без таймера"
    }

    private var activeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let g = tools.guest, let until = g.until, until > 0 {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let left = max(0, until - Int(context.date.timeIntervalSince1970))
                    HStack {
                        Text("Осталось")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(ToolFormat.left(left))
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(accent)
                    }
                }
            }
            if let ssid = tools.guest?.ssid {
                InfoRow(name: "Сеть", value: ssid, tint: accent)
            }
            HStack(spacing: 8) {
                Button {
                    Haptics.tap()
                    showQR = true
                } label: {
                    Label("QR-код", systemImage: "qrcode")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .foregroundStyle(.white)
                        .background(accent, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                HintedButton(title: "Выключить гостевую сеть",
                             explain: "Гостевая сеть и все подключённые к ней гости потеряют интернет. Радиомодули перезапустятся на пару секунд — основная сеть останется.",
                             danger: true, confirmTitle: "Выключить") {
                    Task { await tools.guestOff() }
                } label: {
                    Text("Выключить")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .foregroundStyle(.red)
                        .glassPill(tint: .red)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .glassCard(corner: 18, padding: 0)
    }

    private var formCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            ToolSectionHeader(title: "Новая гостевая сеть", icon: "person.2.badge.plus", tint: accent)
            field("Имя сети (SSID)", text: $ssid, secure: false)
            field("Пароль", text: $password, secure: !showPassword)
            HStack(spacing: 8) {
                Toggle(isOn: $showPassword) {
                    Text("Показать пароль").font(.system(size: 11.5))
                }
                .toggleStyle(.switch)
                .tint(accent)
                Button {
                    Haptics.tap()
                    password = GuestWiFiView.suggestPassword()
                } label: {
                    Text("Новый пароль")
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .glassPill(tint: accent)
                }
                .buttonStyle(.plain)
            }
            Text("Время работы")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach(times, id: \.self) { value in
                    Button {
                        Haptics.tap()
                        minutes = value
                    } label: {
                        Text(value == 0 ? "∞" : (value < 60 ? "\(value)м" : (value % 60 == 0 ? "\(value / 60)ч" : "\(value)м")))
                            .font(.system(size: 12, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .foregroundStyle(minutes == value ? accent : Color.secondary)
                            .glassPill(tint: accent, active: minutes == value)
                    }
                    .buttonStyle(.plain)
                }
            }
            HintedButton(title: "Включить гостевую сеть",
                         explain: "Роутер поднимет гостевую сеть «\(ssid)» с паролем из поля выше\(minutes > 0 ? " на \(minutes >= 60 ? "\(minutes / 60) ч" : "\(minutes) мин")" : ""). Радиомодули перезапустятся на 2–3 секунды, гости увидят новую сеть сразу.",
                         confirmTitle: "Включить") {
                Haptics.select()
                Task { await tools.guestOn(ssid: ssid, password: password, minutes: minutes) }
            } label: {
                Text("Включить")
                    .font(.system(size: 14, weight: .bold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .foregroundStyle(.white)
                    .background(accent, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(tools.guestWorking || ssid.isEmpty || password.count < 8)
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private func field(_ title: String, text: Binding<String>, secure: Bool) -> some View {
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
            .font(.system(size: 13, design: secure ? .monospaced : .default))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
        }
    }

    private var rulesCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            ToolSectionHeader(title: "Как это работает", icon: "info.circle", tint: accent)
            Text("Гостевая сеть — отдельный интерфейс с изоляцией: гости не видят домашние устройства, SSD и AdGuard. Пароль и SSID хранятся в конфиге роутера (uci), таймер выключает сеть сам — проверка раз в минуту.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .glassCard(corner: 18, padding: 0)
    }

    private var qrSheet: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if let g = tools.guest, let qr = QRCode.image(for: QRCode.wifiPayload(ssid: g.ssid ?? ssid, password: passwordForQR)) {
                    Image(uiImage: qr)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 260)
                        .padding(12)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    VStack(spacing: 3) {
                        Text(g.ssid ?? ssid).font(.system(size: 15, weight: .bold))
                        Text(passwordForQR).font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Text("Наведите камеру — гость подключится без ввода пароля")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                } else {
                    Text("Гостевая сеть выключена — включите её, чтобы показать QR-код.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(20)
            .navigationTitle("QR-код гостевой сети")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Закрыть") { showQR = false }
                }
            }
        }
        .presentationDetents([.large])
    }

    private var passwordForQR: String {
        // пароль из uci не отдаёт API; при включении он известен в этом экране
        password
    }

    static func suggestPassword() -> String {
        let letters = Array("abcdefghjkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        return String((0..<14).map { _ in letters.randomElement() ?? "a" })
    }
}

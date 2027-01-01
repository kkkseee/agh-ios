import RoyalVNCKit
import SwiftUI
import UIKit

// MARK: - Настройки подключения VNC (Keychain)

enum VNCCredentials {
    private static let service = "com.fibeo.aghmanager"
    private static let account = "vnc.pc.v1"

    struct Stored: Codable {
        var host: String
        var port: UInt16
        var password: String
    }

    static func load() -> Stored? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(Stored.self, from: data)
    }

    static func save(host: String, port: UInt16, password: String) {
        guard let data = try? JSONEncoder().encode(Stored(host: host, port: port, password: password)) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
}

// MARK: - Экран ПК (VNC)

/// Полноценный удалённый рабочий стол ноутбука: картинка, мышь, клавиатура.
struct PCRemoteScreenView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var theme: ThemeSettings
    @StateObject private var session = VNCSession()

    @AppStorage("vnc.trackpad") private var trackpadMode = true
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var showKeyboard = false
    @State private var typedText = ""
    @State private var showSetup = false
    @State private var setupHost = ""
    @State private var setupPassword = ""
    @State private var connecting = false
    @State private var loadError: String?
    @State private var lastTap: Date = .distantPast
    @State private var lastTapPoint: CGPoint = .zero
    @State private var showControls = true

    private var accent: Color { theme.button ?? theme.accent ?? Color(red: 0.42, green: 0.52, blue: 0.86) }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            GeometryReader { geo in
                ZStack {
                    if let frame = session.frame {
                        liveFrame(frame, in: geo.size)
                    } else {
                        placeholder
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(dragGesture(in: geo.size))
                .simultaneousGesture(magnification)
            }
            .ignoresSafeArea(edges: .bottom)

            VStack {
                topBar
                Spacer()
                if showControls, session.isConnected {
                    controlBar
                }
            }
        }
        .statusBarHidden(true)
        .sheet(isPresented: $showKeyboard) { keyboardSheet }
        .sheet(isPresented: $showSetup) { setupSheet }
        .task { await connect() }
        .onDisappear { session.disconnect() }
    }

    // MARK: Картинка

    private func liveFrame(_ frame: CGImage, in size: CGSize) -> some View {
        let image = Image(uiImage: UIImage(cgImage: frame))
        let screen = session.screenSize.width > 1 ? session.screenSize : CGSize(width: frame.width, height: frame.height)
        let fitScale = min(size.width / max(1, screen.width), size.height / max(1, screen.height))
        return ZStack {
            image
                .resizable()
                .interpolation(.medium)
                .aspectRatio(contentMode: .fit)
                .frame(width: size.width, height: size.height)
                .scaleEffect(scale)
                .offset(offset)
                // v4.1.2: SwiftUI иногда не перерисовывал `Image` с новым `CGImage`
                // (оставался чёрный/старый кадр). Новый identity на каждый кадр
                // гарантирует перерисовку; строка диагностики показывает, растёт ли счётчик.
                .id(session.frameTick)
            // Точка под пальцем — видно, где сейчас курсор на ПК.
            if session.isConnected {
                let point = cursorPoint(in: size, screen: screen, fitScale: fitScale)
                Circle()
                    .fill(accent.opacity(0.85))
                    .frame(width: 16, height: 16)
                    .overlay(Circle().strokeBorder(.white.opacity(0.8), lineWidth: 1.2))
                    .position(point)
                    .allowsHitTesting(false)
            }
        }
    }

    private var placeholder: some View {
        VStack(spacing: 10) {
            if session.status.isBusy || connecting {
                ProgressView().tint(.white).scaleEffect(1.2)
                Text(session.status.text)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
            } else {
                Image(systemName: "display")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(.white.opacity(0.6))
                Text(session.status.text)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 30)
                HStack(spacing: 10) {
                    Button {
                        Haptics.tap()
                        Task { await connect(force: true) }
                    } label: {
                        Label("Подключиться снова", systemImage: "arrow.clockwise")
                            .font(.system(size: 12.5, weight: .semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .foregroundStyle(.white)
                            .background(accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    Button {
                        Haptics.tap()
                        showSetup = true
                    } label: {
                        Label("Настройки", systemImage: "gearshape")
                            .font(.system(size: 12.5, weight: .semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .foregroundStyle(.white)
                            .background(Color.white.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 4)
            }
        }
    }

    // MARK: Панели

    private var topBar: some View {
        HStack(spacing: 8) {
            Button {
                Haptics.tap()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Color.black.opacity(0.45), in: Circle())
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 1) {
                Text(session.remoteName.isEmpty ? "Экран ПК" : session.remoteName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Circle()
                        .fill(session.isConnected ? Color.green : Color.orange)
                        .frame(width: 6, height: 6)
                    Text(session.status.text)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1)
                }
                // v4.1.2: компактная диагностика чёрного экрана — видно прямо
                // на скриншоте: размер кадра, номер кадра и ненулевые пиксели.
                Text(session.diagText)
                    .font(.system(size: 8, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.black.opacity(0.45), in: Capsule())

            Spacer(minLength: 4)

            Button {
                Haptics.tap()
                withAnimation(.easeInOut(duration: 0.2)) { showControls.toggle() }
            } label: {
                Image(systemName: showControls ? "eye.slash" : "eye")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Color.black.opacity(0.45), in: Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    private var controlBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Picker("Режим", selection: $trackpadMode) {
                    Text("Трекпад").tag(true)
                    Text("Тач").tag(false)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 210)

                Button {
                    Haptics.tap()
                    session.press(.escape)
                } label: {
                    keyChip("Esc")
                }
                .buttonStyle(.plain)

                Button {
                    Haptics.tap()
                    session.press(.tab)
                } label: {
                    keyChip("Tab")
                }
                .buttonStyle(.plain)

                Button {
                    Haptics.tap()
                    session.press(.return)
                } label: {
                    keyChip("⏎")
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                Button {
                    Haptics.tap()
                    session.press(.leftArrow)
                } label: { keyChip("←") }
                .buttonStyle(.plain)
                Button {
                    Haptics.tap()
                    session.press(.upArrow)
                } label: { keyChip("↑") }
                .buttonStyle(.plain)
                Button {
                    Haptics.tap()
                    session.press(.downArrow)
                } label: { keyChip("↓") }
                .buttonStyle(.plain)
                Button {
                    Haptics.tap()
                    session.press(.rightArrow)
                } label: { keyChip("→") }
                .buttonStyle(.plain)
                Button {
                    Haptics.tap()
                    session.press(.delete)
                } label: { keyChip("⌫") }
                .buttonStyle(.plain)
                Button {
                    // Win: в VNC это Super_L.
                    Haptics.tap()
                    session.press(VNCKeyCode.command)
                } label: { keyChip("Win") }
                .buttonStyle(.plain)
                Button {
                    Haptics.tap()
                    session.press([VNCKeyCode.option, VNCKeyCode.tab])
                } label: { keyChip("Alt⇥") }
                .buttonStyle(.plain)
                Button {
                    Haptics.select()
                    showKeyboard = true
                } label: {
                    keyChip("клавиатура", wide: true)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    private func keyChip(_ text: String, wide: Bool = false) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, wide ? 10 : 7)
            .padding(.vertical, 6)
            .foregroundStyle(.primary)
            .background(Color.primary.opacity(0.10), in: Capsule())
    }

    // MARK: Жесты

    private func cursorPoint(in size: CGSize, screen: CGSize, fitScale: CGFloat) -> CGPoint {
        let cursor = session.cursor
        let shown = CGPoint(x: (size.width - screen.width * fitScale) / 2 + cursor.x * fitScale,
                            y: (size.height - screen.height * fitScale) / 2 + cursor.y * fitScale)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        return CGPoint(x: center.x + (shown.x - center.x) * scale + offset.width,
                       y: center.y + (shown.y - center.y) * scale + offset.height)
    }

    private func normalized(_ point: CGPoint, in size: CGSize) -> CGPoint {
        let screen = session.screenSize.width > 1 ? session.screenSize : CGSize(width: 1920, height: 1080)
        let fitScale = min(size.width / screen.width, size.height / screen.height)
        let drawW = screen.width * fitScale * scale
        let drawH = screen.height * fitScale * scale
        let originX = (size.width - drawW) / 2 + offset.width
        let originY = (size.height - drawH) / 2 + offset.height
        let x = (point.x - originX) / max(1, drawW)
        let y = (point.y - originY) / max(1, drawH)
        return CGPoint(x: max(0, min(1, x)), y: max(0, min(1, y)))
    }

    private func dragGesture(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard session.isConnected else { return }
                if trackpadMode {
                    // Ведём палец — курсор едет относительно (как трекпад).
                    let dx = value.translation.width - lastOffset.width
                    let dy = value.translation.height - lastOffset.height
                    lastOffset = value.translation
                    let screen = session.screenSize.width > 1 ? session.screenSize : CGSize(width: 1920, height: 1080)
                    let fitScale = min(size.width / screen.width, size.height / screen.height) * scale
                    let moveX = dx / max(0.05, fitScale) / max(1, screen.width)
                    let moveY = dy / max(0.05, fitScale) / max(1, screen.height)
                    let current = session.cursor
                    let nx = max(0, min(1, current.x / max(1, screen.width) + moveX))
                    let ny = max(0, min(1, current.y / max(1, screen.height) + moveY))
                    session.move(to: CGPoint(x: nx, y: ny))
                } else {
                    session.move(to: normalized(value.location, in: size))
                }
            }
            .onEnded { value in
                lastOffset = .zero
                guard session.isConnected else { return }
                let moved = abs(value.translation.width) + abs(value.translation.height)
                if trackpadMode {
                    if moved < 12 {
                        // Одиночный тап — левый клик, двойной — двойной клик.
                        let now = Date()
                        let screen = session.screenSize.width > 1 ? session.screenSize : CGSize(width: 1920, height: 1080)
                        let point = CGPoint(x: session.cursor.x / max(1, screen.width),
                                            y: session.cursor.y / max(1, screen.height))
                        if now.timeIntervalSince(lastTap) < 0.35,
                           abs(point.x - lastTapPoint.x) < 0.05, abs(point.y - lastTapPoint.y) < 0.05 {
                            Haptics.select()
                            session.doubleClick(at: point)
                            lastTap = .distantPast
                        } else {
                            Haptics.tap()
                            session.click(at: point)
                            lastTap = now
                            lastTapPoint = point
                        }
                    }
                } else if moved < 12 {
                    Haptics.tap()
                    session.click(at: normalized(value.location, in: size))
                }
            }
    }

    private var magnification: some Gesture {
        MagnificationGesture()
            .onChanged { value in
                scale = max(1, min(4, lastScale * value))
            }
            .onEnded { _ in
                lastScale = scale
                if scale <= 1.02 {
                    withAnimation(.easeOut(duration: 0.2)) {
                        scale = 1
                        offset = .zero
                        lastOffset = .zero
                    }
                    lastScale = 1
                }
            }
    }

    // MARK: Клавиатура

    private var keyboardSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("Текст уходит на ПК как нажатия клавиш — работает в любом приложении Windows.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextEditor(text: $typedText)
                    .font(.system(size: 15))
                    .frame(minHeight: 110)
                    .padding(8)
                    .background(Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                HStack(spacing: 8) {
                    Button {
                        Haptics.select()
                        session.type(typedText)
                        typedText = ""
                        showKeyboard = false
                    } label: {
                        Text("Отправить")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .foregroundStyle(.white)
                            .background(accent, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(typedText.isEmpty)

                    Button {
                        Haptics.tap()
                        session.press(.return)
                    } label: {
                        Text("Enter")
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .foregroundStyle(accent)
                            .glassPill(tint: accent, active: false)
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .navigationTitle("Клавиатура")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Закрыть") { showKeyboard = false } }
            }
        }
        .presentationDetents([.height(300), .medium])
    }

    // MARK: Настройка вручную

    private var setupSheet: some View {
        NavigationStack {
            NativeScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Адрес ПК в домашней сети и пароль VNC из TightVNC Server.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    field("IP ноутбука", text: $setupHost, placeholder: "192.168.8.x")
                    field("Пароль VNC", text: $setupPassword, placeholder: "8 символов")
                    Button {
                        Haptics.select()
                        VNCCredentials.save(host: setupHost, port: 5900, password: setupPassword)
                        showSetup = false
                        Task { await connect(force: true) }
                    } label: {
                        Text("Сохранить и подключиться")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .foregroundStyle(.white)
                            .background(accent, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(setupHost.isEmpty || setupPassword.isEmpty)
                    if let loadError {
                        Text(loadError).font(.system(size: 11)).foregroundStyle(.red)
                    }
                }
                .padding(16)
            }
            .navigationTitle("Экран ПК")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Закрыть") { showSetup = false } }
            }
        }
        .presentationDetents([.medium])
    }

    private func field(_ title: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
            TextField(placeholder, text: text)
                .font(.system(size: 13, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(title.contains("IP") ? .numbersAndPunctuation : .default)
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .background(Color.primary.opacity(0.07),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
    }

    // MARK: Подключение

    private func connect(force: Bool = false) async {
        if session.isConnected && !force { return }
        connecting = true
        defer { connecting = false }
        if !force, let stored = VNCCredentials.load() {
            session.connect(host: RouteManager.shared.pcAddress(stored.host), port: stored.port, password: stored.password)
            return
        }
        if force, let stored = VNCCredentials.load() {
            session.connect(host: RouteManager.shared.pcAddress(stored.host), port: stored.port, password: stored.password)
            return
        }
        if let remote = await fetchFromRouter() {
            VNCCredentials.save(host: remote.ip, port: remote.port, password: remote.password)
            setupHost = remote.ip
            setupPassword = remote.password
            // v4.2.0: на улице — Tailscale-адрес ПК, если он задан в настройках.
            session.connect(host: RouteManager.shared.pcAddress(remote.ip), port: remote.port, password: remote.password)
            return
        }
        loadError = "Не удалось получить настройки VNC с роутера — введи IP и пароль вручную."
        showSetup = true
    }

    private struct RemoteVNC: Decodable {
        var ok: Bool?
        var ip: String?
        var port: Int?
        var password: String?
        var error: String?
    }

    private func fetchFromRouter() async -> (ip: String, port: UInt16, password: String)? {
        let base = RouteManager.shared.rewrite(MediaPlayer.shared.baseURL)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let url0 = URL(string: base + ":8089/cgi-bin/pc?action=vnc") else { return nil }
        let url = AGHTokenStore.shared.urlWithToken(url0)
        guard let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let answer = try? JSONDecoder().decode(RemoteVNC.self, from: data),
              let ip = answer.ip, !ip.isEmpty,
              let password = answer.password, !password.isEmpty
        else { return nil }
        return (ip, UInt16(clamping: answer.port ?? 5900), password)
    }
}

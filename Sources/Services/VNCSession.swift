import Foundation
import QuartzCore
import UIKit
import RoyalVNCKit

// MARK: - Удалённый рабочий стол ПК (VNC)

/// Тонкая обёртка над RoyalVNCKit: подключение к TightVNC Server на ноутбуке,
/// кадры рабочего стола, мышь/клавиатура и буфер обмена.
///
/// Всё состояние публикуется на главном потоке: экран `PCRemoteScreenView`
/// просто показывает `frame` и отправляет жесты обратно.
final class VNCSession: NSObject, ObservableObject, VNCConnectionDelegate {

    enum Status: Equatable {
        case idle
        case connecting
        case connected
        case failed(String)
        case closed

        var text: String {
            switch self {
            case .idle: return "не подключено"
            case .connecting: return "подключаюсь…"
            case .connected: return "подключено"
            case .failed(let error): return error
            case .closed: return "соединение закрыто"
            }
        }

        var isBusy: Bool { self == .connecting }
    }

    @Published private(set) var status: Status = .idle
    /// Кадр рабочего стола (BGRA → CGImage), обновляется до 30 раз в секунду.
    @Published private(set) var frame: CGImage?
    @Published private(set) var screenSize: CGSize = .zero
    @Published private(set) var remoteName: String = ""
    /// Позиция курсора в пикселях удалённого экрана — рисуем точку под пальцем.
    @Published private(set) var cursor: CGPoint = .zero
    @Published var lastError: String?

    private var connection: VNCConnection?
    private var password: String = ""
    private var renderWork: DispatchWorkItem?
    private var lastRenderAt: CFTimeInterval = 0
    private var pendingFramebuffer: VNCFramebuffer?
    private var latestFramebuffer: VNCFramebuffer?

    /// Первый экран иногда приходит одним «полным» обновлением сразу после рукопожатия:
    /// подстраховываемся и просим кадр ещё несколько раз, пока он не появится.
    private func primeFrames() {
        for delay in [0.5, 1.2, 2.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.frame == nil, let framebuffer = self.latestFramebuffer else { return }
                self.scheduleRender(framebuffer)
            }
        }
    }
    private let renderQueue = DispatchQueue(label: "vnc.render", qos: .userInitiated)
    private var hostedAt: Date?

    var isConnected: Bool { status == .connected }

    // MARK: Подключение

    func connect(host: String, port: UInt16 = 5900, password: String) {
        disconnect()
        let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "http://", with: "")
            .replacingOccurrences(of: "https://", with: "")
        guard !cleanHost.isEmpty else {
            status = .failed("Не задан адрес ПК")
            return
        }
        self.password = password
        status = .connecting
        lastError = nil
        frame = nil
        screenSize = .zero
        remoteName = ""

        let settings = VNCConnection.Settings(
            isDebugLoggingEnabled: false,
            hostname: cleanHost,
            port: port,
            isShared: true,
            isScalingEnabled: true,
            // У нас свой экран на SwiftUI: `VNCCAFramebufferView` (единственный потребитель
            // display link) не используется, кадры забираем сами из `VNCFramebuffer`.
            useDisplayLink: false,
            inputMode: .forwardKeyboardShortcutsEvenIfInUseLocally,
            isClipboardRedirectionEnabled: true,
            colorDepth: .depth24Bit,
            frameEncodings: .default
        )
        let connection = VNCConnection(settings: settings)
        connection.delegate = self
        self.connection = connection
        connection.connect()
    }

    func disconnect() {
        renderWork?.cancel()
        renderWork = nil
        pendingFramebuffer = nil
        connection?.delegate = nil
        connection?.disconnect()
        connection = nil
        status = .idle
        frame = nil
    }

    // MARK: Ввод

    private var pixelSize: CGSize {
        screenSize.width > 1 && screenSize.height > 1 ? screenSize : CGSize(width: 1920, height: 1080)
    }

    private func point(_ normalized: CGPoint) -> (UInt16, UInt16) {
        let size = pixelSize
        let x = max(0, min(size.width - 1, normalized.x * size.width))
        let y = max(0, min(size.height - 1, normalized.y * size.height))
        return (UInt16(clamping: Int(x)), UInt16(clamping: Int(y)))
    }

    func move(to normalized: CGPoint) {
        guard let connection else { return }
        let (x, y) = point(normalized)
        cursor = CGPoint(x: CGFloat(x), y: CGFloat(y))
        connection.mouseMove(x: x, y: y)
    }

    func click(at normalized: CGPoint, button: VNCMouseButton = .left) {
        guard let connection else { return }
        let (x, y) = point(normalized)
        cursor = CGPoint(x: CGFloat(x), y: CGFloat(y))
        connection.mouseMove(x: x, y: y)
        connection.mouseButtonDown(button, x: x, y: y)
        connection.mouseButtonUp(button, x: x, y: y)
    }

    func doubleClick(at normalized: CGPoint) {
        click(at: normalized)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { [weak self] in
            self?.click(at: normalized)
        }
    }

    func rightClick(at normalized: CGPoint) {
        click(at: normalized, button: .right)
    }

    func scroll(at normalized: CGPoint, up: Bool, steps: Int = 1) {
        guard let connection else { return }
        let (x, y) = point(normalized)
        cursor = CGPoint(x: CGFloat(x), y: CGFloat(y))
        connection.mouseMove(x: x, y: y)
        connection.mouseWheel(up ? .up : .down, x: x, y: y, steps: UInt32(clamping: max(1, steps)))
    }

    /// Печатает текст как набор клавиш — так работает любой раскладкой на ПК.
    func type(_ text: String) {
        guard let connection, !text.isEmpty else { return }
        for key in VNCKeyCode.keyCodesFrom(characters: text) {
            connection.keyDown(key)
            connection.keyUp(key)
        }
    }

    func press(_ key: VNCKeyCode) {
        guard let connection else { return }
        connection.keyDown(key)
        connection.keyUp(key)
    }

    func press(_ keys: [VNCKeyCode]) {
        guard let connection, !keys.isEmpty else { return }
        for key in keys { connection.keyDown(key) }
        for key in keys.reversed() { connection.keyUp(key) }
    }

    // MARK: VNCConnectionDelegate

    func connection(_ connection: VNCConnection, stateDidChange connectionState: VNCConnection.ConnectionState) {
        let status = connectionState.status
        let errorText = connectionState.error?.localizedDescription
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            switch status {
            case .connecting:
                self.status = .connecting
            case .connected:
                self.status = .connected
                self.hostedAt = Date()
            case .disconnecting:
                self.status = .connecting
            case .disconnected:
                self.status = errorText.map { .failed($0) } ?? .closed
                if let errorText { self.lastError = errorText }
            @unknown default:
                break
            }
        }
    }

    func connection(_ connection: VNCConnection,
                    credentialFor authenticationType: VNCAuthenticationType,
                    completion: @escaping (VNCCredential?) -> Void) {
        if authenticationType.requiresPassword {
            completion(VNCPasswordCredential(password: password))
        } else {
            completion(nil)
        }
    }

    func connection(_ connection: VNCConnection, didCreateFramebuffer framebuffer: VNCFramebuffer) {
        apply(size: framebuffer.cgSize, name: connection.settings.hostname)
        latestFramebuffer = framebuffer
        scheduleRender(framebuffer)
        primeFrames()
    }

    func connection(_ connection: VNCConnection, didResizeFramebuffer framebuffer: VNCFramebuffer) {
        apply(size: framebuffer.cgSize, name: connection.settings.hostname)
        latestFramebuffer = framebuffer
        scheduleRender(framebuffer)
        primeFrames()
    }

    func connection(_ connection: VNCConnection,
                    didUpdateFramebuffer framebuffer: VNCFramebuffer,
                    x: UInt16, y: UInt16,
                    width: UInt16, height: UInt16) {
        scheduleRender(framebuffer)
    }

    func connection(_ connection: VNCConnection, didUpdateCursor cursor: VNCCursor) {
        // Локальный курсор ПК не нужен: точку под пальцем рисуем сами.
    }

    private func apply(size: CGSize, name: String?) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if size.width > 1, size.height > 1 { self.screenSize = size }
            if let name, !name.isEmpty { self.remoteName = name }
        }
    }

    /// Не чаще 30 кадров в секунду: конвертация BGRA → CGImage в фоне.
    private func scheduleRender(_ framebuffer: VNCFramebuffer) {
        let now = CACurrentMediaTime()
        if now - lastRenderAt < 1.0 / 30.0 {
            pendingFramebuffer = framebuffer
            guard renderWork == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.lastRenderAt = CACurrentMediaTime()
                self.renderPending()
            }
            renderWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + (1.0 / 30.0) - (now - lastRenderAt), execute: work)
            return
        }
        lastRenderAt = now
        render(framebuffer)
    }

    private func renderPending() {
        renderWork = nil
        if let framebuffer = pendingFramebuffer {
            pendingFramebuffer = nil
            render(framebuffer)
        }
    }

    private func render(_ framebuffer: VNCFramebuffer, attempt: Int = 0) {
        renderQueue.async { [weak self] in
            guard let self else { return }
            // `makeCGImage()` — копия BGRA из поверхности в обычный CGImage.
            // Старый `cgImage` (IOSurface + Core Image) на iOS отдавал чёрный кадр.
            if let image = framebuffer.makeCGImage() {
                DispatchQueue.main.async {
                    self.frame = image
                    if self.screenSize.width < 2 {
                        self.screenSize = CGSize(width: image.width, height: image.height)
                    }
                }
            } else if attempt < 25 {
                // Первый кадр ещё не пришёл (`framebufferHasBeenUpdatedAtLeastOnce == false`)
                // — повторяем попытку вместо ожидания следующего обновления региона.
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.2) { [weak self] in
                    self?.render(framebuffer, attempt: attempt + 1)
                }
            }
        }
    }
}

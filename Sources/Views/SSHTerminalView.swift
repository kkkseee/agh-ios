import Citadel
import CryptoKit
import LocalAuthentication
import NIOCore
import NIOSSH
import ObjectiveC
import SwiftTerm
import SwiftUI
import UIKit

// MARK: - v6.37: TOFU-хранилище отпечатков ключа роутера

/// Отпечаток ключа хоста в формате OpenSSH (`SHA256:…`) в `UserDefaults`.
/// Первое подключение запоминает ключ (TOFU), при смене ключа подключение
/// останавливается и приложение спрашивает «Принять новый».
final class SSHHostKeyStore {
    static let shared = SSHHostKeyStore()
    private let defaults = UserDefaults.standard
    private init() {}

    private func storageKey(_ host: String) -> String { "ssh_hostkey_sha256_\(host)" }

    func fingerprint(for host: String) -> String? { defaults.string(forKey: storageKey(host)) }

    func save(_ fingerprint: String, for host: String) { defaults.set(fingerprint, forKey: storageKey(host)) }

    static func fingerprint(of hostKey: NIOSSHPublicKey) -> String {
        var buffer = ByteBuffer()
        hostKey.write(to: &buffer)
        let data = Data(buffer.readableBytesView)
        let digest = SHA256.hash(data: data)
        let b64 = Data(digest).base64EncodedString().replacingOccurrences(of: "=", with: "")
        return "SHA256:" + b64
    }
}

struct HostKeyMismatchError: Error, LocalizedError {
    let presented: String
    let stored: String
    var errorDescription: String? { "ключ роутера изменился (не совпал с сохранённым)" }
}

/// v6.37: валидатор ключа хоста — Trust On First Use.
final class TOFUHostKeyDelegate: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    let host: String
    init(host: String) { self.host = host }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let presented = SSHHostKeyStore.fingerprint(of: hostKey)
        let store = SSHHostKeyStore.shared
        if let stored = store.fingerprint(for: host) {
            if stored == presented {
                validationCompletePromise.succeed(())
            } else {
                validationCompletePromise.fail(HostKeyMismatchError(presented: presented, stored: stored))
            }
        } else {
            // Первое подключение — запоминаем отпечаток ключа этого адреса.
            store.save(presented, for: host)
            validationCompletePromise.succeed(())
        }
    }
}

struct SSHHostKeyMismatch: Identifiable, Equatable {
    let id = UUID()
    let host: String
    let stored: String
    let presented: String
}

// MARK: - v6.37: снимок состояния роутера для пилюль

struct SSHStatusSnapshot: Equatable {
    var agh: Bool?
    var clash: Bool?
    var xray: Bool?
    var memUsedPct: Int?
    var tempC: Int?
    var uptimeSec: Int?

    var isUsable: Bool { memUsedPct != nil || uptimeSec != nil || agh != nil }

    static func parse(_ text: String) -> SSHStatusSnapshot {
        var s = SSHStatusSnapshot()
        for rawLine in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let parts = rawLine.split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            let key = parts[0].trimmingCharacters(in: .whitespaces)
            let value = Int(parts[1].trimmingCharacters(in: .whitespaces)) ?? 0
            switch key {
            case "agh": s.agh = value > 0
            case "clash": s.clash = value > 0
            case "xray": s.xray = value > 0
            case "mem": s.memUsedPct = value
            case "temp": s.tempC = value
            case "up": s.uptimeSec = value
            default: break
            }
        }
        return s
    }

    static func uptimeShort(_ seconds: Int) -> String {
        guard seconds > 0 else { return "—" }
        let days = seconds / 86400
        let hours = (seconds % 86400) / 3600
        let minutes = (seconds % 3600) / 60
        if days > 0 { return "\(days)д \(hours)ч" }
        if hours > 0 { return "\(hours)ч \(minutes)м" }
        return "\(minutes)м"
    }
}

// MARK: - SSH-сессия к Flint 4

enum SSHHostMode: String {
    case lan
    case ts
}

enum SSHError: LocalizedError {
    case noKey
    case noRoute
    case sessionEnded

    var errorDescription: String? {
        switch self {
        case .noKey: return "в Keychain нет ключа — создайте его"
        case .noRoute: return "нет связи с роутером"
        case .sessionEnded: return "сессия закрыта"
        }
    }
}

enum SOSOutcome: Equatable {
    case ok(String)
    case missing
    case failed(String)
    case notConnected
}

@MainActor
final class SSHSession: ObservableObject {
    enum Status: Equatable {
        case idle
        case connecting
        case ready
        case failed(String)
        case closed

        var text: String {
            switch self {
            case .idle: return "не подключено"
            case .connecting: return "подключаюсь…"
            case .ready: return "на связи"
            case .failed(let message): return "ошибка: \(message)"
            case .closed: return "сессия закрыта"
            }
        }
    }

    static let tailscaleHost = "100.85.221.84"

    @Published private(set) var status: Status = .idle
    @Published var host: String = "192.168.8.1"
    @Published var user: String = "root"
    /// Адрес, по которому сейчас реально идёт сессия (LAN или Tailscale).
    @Published private(set) var activeHost: String = ""
    @Published private(set) var routerStatus: SSHStatusSnapshot?
    @Published private(set) var isFetchingStatus = false
    @Published var hostKeyMismatch: SSHHostKeyMismatch?

    /// Пользовательский выбор LAN / TS (из @AppStorage экрана).
    var hostMode: SSHHostMode = .lan
    /// LAN-адрес роутера (из tools.baseURL).
    var lanHost: String = "192.168.8.1"

    private var client: SSHClient?
    private var writer: TTYStdinWriter?
    private var task: Task<Void, Never>?
    private var manualDisconnect = false
    private var cols = 100
    private var rows = 32
    /// Номер подключения: старые задачи не могут перезаписать состояние нового.
    private var generation = 0
    var onOutput: ((Data) -> Void)?

    private var preferredHost: String { hostMode == .ts ? Self.tailscaleHost : lanHost }
    private var fallbackHost: String { hostMode == .ts ? lanHost : Self.tailscaleHost }

    // MARK: Подключение

    func connect(cols: Int = 100, rows: Int = 32) {
        self.cols = cols
        self.rows = rows
        generation += 1
        let gen = generation
        manualDisconnect = false
        task?.cancel()
        if let old = client {
            Task { try? await old.close() }
        }
        client = nil
        writer = nil
        activeHost = ""
        routerStatus = nil
        hostKeyMismatch = nil
        status = .connecting
        task = Task { [weak self] in
            let _ = await self?.sessionLoop(gen: gen)
        }
    }

    func disconnect() {
        manualDisconnect = true
        generation += 1
        task?.cancel()
        task = nil
        writer = nil
        if let client {
            Task { try? await client.close() }
        }
        client = nil
        status = .closed
        activeHost = ""
        routerStatus = nil
    }

    func send(_ data: Data) {
        guard let writer else { return }
        let buffer = ByteBuffer(bytes: data)
        Task {
            try? await writer.write(buffer)
        }
    }

    /// v6.37: живой resize PTY при повороте экрана / смене шрифта.
    func changeSize(cols: Int, rows: Int) {
        self.cols = cols
        self.rows = rows
        guard let writer else { return }
        Task {
            try? await writer.changeSize(cols: cols, rows: rows, pixelWidth: 0, pixelHeight: 0)
        }
    }

    /// v6.37: принять новый ключ хоста (кнопка «Принять новый» в предупреждении).
    func acceptNewHostKey(_ warning: SSHHostKeyMismatch) {
        SSHHostKeyStore.shared.save(warning.presented, for: warning.host)
        hostKeyMismatch = nil
        connect(cols: cols, rows: rows)
    }

    // MARK: Цикл сессии: LAN ↔ TS, автопереподключение

    private func candidateHosts() -> [String] {
        var list: [String] = []
        if !activeHost.isEmpty { list.append(activeHost) }
        list.append(preferredHost)
        list.append(fallbackHost)
        var seen = Set<String>()
        return list.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private func sessionLoop(gen: Int) async {
        let cols = self.cols
        let rows = self.rows
        var reconnectUsed = 0
        var lastError: Error = SSHError.noRoute

        while !Task.isCancelled && gen == generation && !manualDisconnect {
            var becameReady = false
            let hosts = candidateHosts()
            for host in hosts {
                if Task.isCancelled || gen != generation || manualDisconnect { return }
                do {
                    try await openAndRun(host: host, cols: cols, rows: rows, gen: gen) {
                        becameReady = true
                    }
                    if becameReady { break } // были на связи и сессия закрылась
                } catch let mismatch as HostKeyMismatchError {
                    guard gen == generation else { return }
                    hostKeyMismatch = SSHHostKeyMismatch(host: host,
                                                         stored: mismatch.stored,
                                                         presented: mismatch.presented)
                    status = .failed("ключ роутера не совпал с сохранённым")
                    activeHost = ""
                    return
                } catch {
                    lastError = error
                    if becameReady { break } // обрыв активной сессии — переподключаемся, а не прыгаем
                    continue                    // адрес не ответил — пробуем следующий (LAN ↔ TS)
                }
            }

            guard !Task.isCancelled, gen == generation, !manualDisconnect else { return }

            if becameReady {
                if reconnectUsed >= 2 {
                    status = .failed("связь оборвалась")
                    activeHost = ""
                    feedNote("\r\n[SSH] связь оборвалась — автопопытки исчерпаны.\r\n")
                    return
                }
                reconnectUsed += 1
                status = .connecting
                feedNote("\r\n[SSH] связь оборвалась — переподключаюсь (\(reconnectUsed)/2)…\r\n")
                try? await Task.sleep(nanoseconds: UInt64(reconnectUsed) * 1_500_000_000)
                continue
            }

            status = .failed(SSHSession.short(lastError))
            activeHost = ""
            ErrorLogStore.shared.add(where_: "ssh", message: SSHSession.short(lastError))
            return
        }
    }

    private func openAndRun(host: String, cols: Int, rows: Int, gen: Int,
                            becameReady: @MainActor () -> Void) async throws {
        guard let key = SSHKeyStore.shared.privateKey() else {
            throw SSHError.noKey
        }
        let userName = user
        let validator = SSHHostKeyValidator.custom(TOFUHostKeyDelegate(host: host))
        var settings = SSHClientSettings(
            host: host,
            port: 22,
            authenticationMethod: { .ed25519(username: userName, privateKey: key) },
            hostKeyValidator: validator
        )
        // Быстрый отказ, чтобы автопереход LAN → Tailscale не ждал минуту.
        settings.connectTimeout = .seconds(8)
        // dropbear на OpenWrt не умеет aes-gcm и curve25519-обмен: нужен ровно
        // aes128-ctr + diffie-hellman-group14-sha256.
        var algorithms = SSHAlgorithms()
        algorithms.transportProtectionSchemes = .add([AES128CTR.self])
        algorithms.keyExchangeAlgorithms = .add([DiffieHellmanGroup14Sha256.self])
        settings.algorithms = algorithms

        let connected = try await SSHClient.connect(to: settings)
        if Task.isCancelled || gen != generation || manualDisconnect {
            try? await connected.close()
            return
        }
        client = connected
        activeHost = host
        status = .ready
        routerStatus = nil
        becameReady()

        // Тихий опрос состояния роутера отдельной короткой exec-командой
        // (не мешает интерактивному PTY).
        Task { [weak self] in
            let _ = await self?.fetchStatus(gen: gen)
        }

        let pty = SSHChannelRequestEvent.PseudoTerminalRequest(
            wantReply: true,
            term: "xterm-256color",
            terminalCharacterWidth: cols,
            terminalRowHeight: rows,
            terminalPixelWidth: 0,
            terminalPixelHeight: 0,
            terminalModes: SSHTerminalModes([:])
        )
        do {
            try await connected.withPTY(pty) { [weak self] inbound, outbound in
                await MainActor.run {
                    if let self, self.generation == gen { self.writer = outbound }
                }
                for try await event in inbound {
                    switch event {
                    case .stdout(let buffer):
                        if let data = buffer.getData(at: buffer.readerIndex,
                                                     length: buffer.readableBytes) {
                            await MainActor.run {
                                if let self, self.generation == gen { self.onOutput?(data) }
                            }
                        }
                    case .stderr(let buffer):
                        if let data = buffer.getData(at: buffer.readerIndex,
                                                     length: buffer.readableBytes) {
                            await MainActor.run {
                                if let self, self.generation == gen { self.onOutput?(data) }
                            }
                        }
                    }
                }
            }
        } catch {
            if gen == generation {
                writer = nil
                client = nil
            }
            try? await connected.close()
            throw error
        }
        if gen == generation {
            writer = nil
            client = nil
        }
        try? await connected.close()
    }

    private func feedNote(_ text: String) {
        onOutput?(Data(text.utf8))
    }

    // MARK: Короткая exec-команда в отдельном канале

    /// Выполняет команду отдельным SSH-каналом (не через PTY) и возвращает вывод.
    func exec(_ command: String, maxBytes: Int = 16384) async -> String? {
        guard let client else { return nil }
        do {
            let stream = try await client.executeCommandStream(command, inShell: false)
            var data = Data()
            do {
                for try await chunk in stream {
                    switch chunk {
                    case .stdout(let buffer), .stderr(let buffer):
                        if data.count < maxBytes,
                           let piece = buffer.getData(at: buffer.readerIndex,
                                                      length: buffer.readableBytes) {
                            data.append(piece)
                        }
                    }
                }
            } catch {
                // Ненулевой код выхода — вывод всё равно остался в data.
            }
            return String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        } catch {
            return nil
        }
    }

    // MARK: Статус роутера для пилюль

    /// Одна короткая команда: AGH / Clash / xray / память / температура / uptime.
    static let statusCommand = #"""
sh -c 'a=$(ps | grep -i "[A]dGuardHome" | wc -l); c=$(ps | grep -iE "[c]lash|[m]ihomo" | wc -l); x=$(ps | grep -i "[x]ray" | wc -l); m=$(awk "/MemTotal/{t=\$2} /MemAvailable/{a=\$2} END{if(t>0) printf \"%d\", (t-a)*100/t; else print 0}" /proc/meminfo); tp=0; f=/sys/class/thermal/thermal_zone0/temp; [ -r "$f" ] && tp=$(( $(cat "$f") / 1000 )); u=$(cut -d. -f1 /proc/uptime); echo "agh=$a"; echo "clash=$c"; echo "xray=$x"; echo "mem=$m"; echo "temp=$tp"; echo "up=$u"'
"""#

    func refreshStatus() {
        let gen = generation
        Task { [weak self] in
            let _ = await self?.fetchStatus(gen: gen)
        }
    }

    private func fetchStatus(gen: Int) async {
        guard case .ready = status, client != nil, gen == generation else { return }
        isFetchingStatus = true
        defer { isFetchingStatus = false }
        let output = await exec(SSHSession.statusCommand, maxBytes: 4096)
        guard gen == generation else { return }
        guard let output else {
            routerStatus = nil
            return
        }
        let snapshot = SSHStatusSnapshot.parse(output)
        routerStatus = snapshot.isUsable ? snapshot : nil
    }

    // MARK: SOS

    func runSOS(action: String) async -> SOSOutcome {
        guard case .ready = status, client != nil else { return .notConnected }
        let command = "if [ -f /root/safety/sos.sh ]; then sh /root/safety/sos.sh \(action) 2>&1; else echo __SOS_MISSING__; fi"
        guard let output = await exec(command, maxBytes: 8192) else {
            return .failed("нет ответа от SSH")
        }
        if output.contains("__SOS_MISSING__") { return .missing }
        return .ok(output.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func short(_ error: Error) -> String {
        let text = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        return text.count > 120 ? String(text.prefix(120)) + "…" : text
    }
}

// MARK: - Мост к SwiftTerm

final class TerminalBridge: NSObject, ObservableObject, TerminalViewDelegate {
    weak var terminal: TerminalView?
    var onInput: ((Data) -> Void)?
    var onResize: ((Int, Int) -> Void)?
    var onPasteRequest: (() -> Void)?
    @Published var title: String = "Flint 4"
    @Published var columns: Int = 80
    @Published var rows: Int = 24
    /// v6.37: последняя введённая/запущенная команда для кнопки «Повтор».
    @Published private(set) var lastCommand: String = ""

    private var typedLine = ""

    func feed(_ data: Data) {
        guard let terminal else { return }
        terminal.feed(byteArray: ArraySlice([UInt8](data)))
    }

    func clear() {
        feed(Data("\u{1b}[2J\u{1b}[H".utf8))
    }

    // MARK: Учёт последней команды для «Повтор»

    func noteCommand(_ command: String) {
        let text = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        lastCommand = text
        typedLine = ""
    }

    func noteInsertedText(_ text: String) {
        typedLine += text
    }

    func clearTypedLine() {
        typedLine = ""
    }

    private func recordInput(_ data: Data) {
        let bytes = [UInt8](data)
        for b in bytes {
            if b == 0x1B { return } // управляющая последовательность (стрелки и т.п.)
            switch b {
            case 0x0D, 0x0A:
                let command = typedLine.trimmingCharacters(in: .whitespaces)
                if !command.isEmpty { lastCommand = command }
                typedLine = ""
            case 0x7F, 0x08:
                if !typedLine.isEmpty { typedLine.removeLast() }
            case 0x03, 0x15:
                typedLine = ""
            case 0x09:
                break // Tab-дополнение не учитываем в «Повторе»
            default:
                if b >= 0x20 && b < 0x7F, let scalar = UnicodeScalar(UInt32(b)) {
                    typedLine.append(Character(scalar))
                }
            }
        }
    }

    // MARK: Чистый текст вывода (без ANSI-кодов)

    func outputText(maxLines: Int = 80) -> String {
        guard let terminal = terminal?.getTerminal() else { return "" }
        let data = terminal.getBufferAsData(kind: .active)
        var text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        text = TerminalBridge.stripANSI(text)
        text = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var lines = text.components(separatedBy: "\n")
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeLast()
        }
        if lines.count > maxLines {
            lines = Array(lines.suffix(maxLines))
        }
        return lines.joined(separator: "\n")
    }

    static func stripANSI(_ text: String) -> String {
        let esc = "\u{1B}"
        var s = text
        s = s.replacingOccurrences(of: esc + "\\][^\u{07}\(esc)]*(\u{07}|\(esc)\\\\)",
                                   with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: esc + "\\[[0-?]*[ -/]*[@-~]",
                                   with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: esc + "[@-Z\\\\-_]",
                                   with: "", options: .regularExpression)
        return s
    }

    // MARK: TerminalViewDelegate

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        recordInput(Data(data))
        onInput?(Data(data))
    }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        columns = newCols
        rows = newRows
        onResize?(newCols, newRows)
    }

    func setTerminalTitle(source: TerminalView, title: String) {
        self.title = title.isEmpty ? "Flint 4" : title
    }

    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    func scrolled(source: TerminalView, position: Double) {}

    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        if let url = URL(string: link) {
            UIApplication.shared.open(url)
        }
    }

    func bell(source: TerminalView) {
        Haptics.tap()
    }

    func clipboardCopy(source: TerminalView, content: Data) {
        UIPasteboard.general.string = String(data: content, encoding: .utf8)
    }

    func clipboardRead(source: TerminalView) -> Data? {
        UIPasteboard.general.string.map { Data($0.utf8) }
    }

    func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}

    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
}

// MARK: - v6.37: TerminalView с ASCII-клавиатурой

/// SwiftTerm 1.10 объявляет `keyboardType` только для чтения (возвращает `.default`)
/// и не даёт переопределить его вне пакета. Поэтому подменяем реализацию
/// геттера `keyboardType` только у этого подкласса (UIKit спрашивает её по
/// Objective-C-селектору) — получаем `.asciiCapable` по умолчанию.
/// Встроенную панель SwiftTerm (с кнопкой `-`, из-за которой при вставке
/// появлялся лишний минус) убираем: `inputAccessoryView = nil`.
final class SSHTerminalUIView: TerminalView {
    var currentFontSize: CGFloat = 12
    var onPasteRequest: (() -> Void)?

    func forceASCIIKeyboard() {
        let selector = NSSelectorFromString("keyboardType")
        guard let method = class_getInstanceMethod(TerminalView.self, selector) else { return }
        let types = method_getTypeEncoding(method)
        let block: @convention(block) (AnyObject) -> Int = { _ in
            Int(UIKeyboardType.asciiCapable.rawValue)
        }
        let imp = imp_implementationWithBlock(block)
        class_replaceMethod(type(of: self), selector, imp, types)
    }

    override func paste(_ sender: Any?) {
        if let handler = onPasteRequest {
            handler()
        } else {
            super.paste(sender)
        }
    }

    func applyFont(size: CGFloat) {
        let normal = UIFont(name: "Menlo", size: size)
            ?? UIFont.monospacedSystemFont(ofSize: size, weight: .regular)
        let bold = UIFont(name: "Menlo-Bold", size: size)
            ?? UIFont.monospacedSystemFont(ofSize: size, weight: .bold)
        let italic = UIFont(name: "Menlo-Italic", size: size) ?? normal
        let boldItalic = UIFont(name: "Menlo-BoldItalic", size: size) ?? bold
        setFonts(normal: normal, bold: bold, italic: italic, boldItalic: boldItalic)
    }
}

struct TerminalHostView: UIViewRepresentable {
    @ObservedObject var bridge: TerminalBridge
    var fontSize: CGFloat

    func makeUIView(context: Context) -> SSHTerminalUIView {
        // Ненулевой стартовый размер: SwiftTerm считает колонки и строки из frame,
        // и с нулевым прямоугольником терминал может уронить приложение при открытии.
        let view = SSHTerminalUIView(frame: CGRect(x: 0, y: 0, width: 360, height: 560))
        view.backgroundColor = UIColor(red: 0.05, green: 0.06, blue: 0.09, alpha: 1)
        view.terminalDelegate = bridge
        bridge.terminal = view
        view.forceASCIIKeyboard()
        view.currentFontSize = fontSize
        view.applyFont(size: fontSize)
        // v6.37: никаких системных «умных» замен и автозамен — только чистые символы.
        view.autocorrectionType = .no
        view.autocapitalizationType = .none
        view.spellCheckingType = .no
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        // Своя панель спецсимволов вместо встроенной в SwiftTerm (там была кнопка «-»,
        // из-за которой при вставке появлялся лишний минус).
        view.inputAccessoryView = nil
        let bridgeRef = bridge
        view.onPasteRequest = { [weak bridgeRef] in bridgeRef?.onPasteRequest?() }
        return view
    }

    func updateUIView(_ uiView: SSHTerminalUIView, context: Context) {
        if abs(uiView.currentFontSize - fontSize) > 0.01 {
            uiView.currentFontSize = fontSize
            uiView.applyFont(size: fontSize)
        }
    }
}

// MARK: - Системный лист «Поделиться»

struct SSHActivitySheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - Экран терминала

struct SSHTerminalView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss
    @StateObject private var session = SSHSession()
    @StateObject private var bridge = TerminalBridge()
    @StateObject private var keys = SSHKeyStore.shared

    @AppStorage("ssh_font_size") private var fontSize: Double = 12
    @AppStorage("ssh_host_mode") private var hostModeRaw = "lan"
    @AppStorage("ssh_status_collapsed") private var pillsCollapsed = false
    @AppStorage("ssh_require_faceid") private var requireFaceID = false

    @State private var keyInstalled = false
    @State private var installing = false
    @State private var showKeySheet = false

    // Face ID
    @State private var faceIDPassed = false
    @State private var faceIDChecking = false
    @State private var faceIDMessage: String?

    // Опасные команды
    @State private var danger: PendingDanger?
    @State private var showDangerAlert = false

    // SOS / Muse
    @State private var showMuseConfirm = false
    @State private var sosMissingAlert = false
    @State private var noSSHAlert = false

    // Поделиться / тост
    @State private var showShareSheet = false
    @State private var shareItems: [Any] = []
    @State private var flash: String?
    @State private var flashTask: Task<Void, Never>?

    private struct PendingDanger: Identifiable {
        let id = UUID()
        let labels: [String]
        let action: () -> Void
    }

    private var accent: SwiftUI.Color { theme.accent ?? Color(red: 0.30, green: 0.68, blue: 0.55) }

    struct Preset: Identifiable {
        let id = UUID()
        let title: String
        let command: String
    }

    private let presets: [Preset] = [
        Preset(title: "Проверка", command: "/root/safety/verify.sh 2>&1 || true"),
        Preset(title: "AGH", command: "ps | grep -i AdGuardHome | grep -v grep; /usr/bin/AdGuardHome --version 2>&1; netstat -lntp 2>/dev/null | grep -E ':3000|:3053'; logread | grep -i adguard | tail -15"),
        Preset(title: "OpenClash", command: "ps | grep -iE 'clash|mihomo' | grep -v grep; tail -25 /tmp/openclash.log"),
        Preset(title: "Сеть/WAN", command: "ip -4 addr show | grep -E 'inet '; curl -sSm5 https://api.ipify.org; echo; nslookup google.com 127.0.0.1 2>&1 | head -10"),
        Preset(title: "Бэкап", command: "sh -c 'TS=$(date +%Y%m%d_%H%M%S); mkdir -p /mnt/sda2/Pickle/backups/manual_$TS && cp -a /etc/openclash/config/FFF.yaml /etc/config/openclash /etc/AdGuardHome/config.yaml /mnt/sda2/Pickle/backups/manual_$TS/ 2>&1 && echo \"OK: manual_$TS\"'"),
        Preset(title: "Загрузка", command: "uptime; cat /proc/loadavg"),
        Preset(title: "Память", command: "free -m"),
        Preset(title: "Журнал", command: "logread | tail -40"),
        Preset(title: "Процессы", command: "top -bn1 | head -20"),
        Preset(title: "Диск", command: "df -h /tmp/mountd/disk1_part1")
    ]

    private let diagnosticsCommand = "/root/safety/verify.sh 2>&1 || true; echo '=== AGH'; ps | grep -i AdGuardHome | grep -v grep; logread | grep -i adguard | tail -8; echo '=== Clash'; ps | grep -iE 'clash|mihomo' | grep -v grep; echo '=== WAN'; ip -4 addr show | grep -E 'inet '"

    private var lanHostFromTools: String {
        var host = tools.baseURL
        host = host.replacingOccurrences(of: "http://", with: "")
            .replacingOccurrences(of: "https://", with: "")
        if let slash = host.firstIndex(of: "/") { host = String(host[..<slash]) }
        if let colon = host.firstIndex(of: ":") { host = String(host[..<colon]) }
        return host.isEmpty ? "192.168.8.1" : host
    }

    var body: some View {
        NavigationStack {
            lifecycleView
        }
    }

    // v6.37: цепочка модификаторов разбита на небольшие части — иначе
    // компилятор Xcode 26 не успевает проверить тип всего body за раз.

    private var lifecycleView: some View {
        alertsView
            .task { await prepareAndConnect() }
            .onAppear {
                UIApplication.shared.isIdleTimerDisabled = true
            }
            .onDisappear {
                UIApplication.shared.isIdleTimerDisabled = false
                session.disconnect()
            }
            .onChange(of: requireFaceID) { _, on in
                handleFaceIDToggle(on)
            }
    }

    private var alertsView: some View {
        alertsSecondView
            .alert("Ключ роутера изменился", isPresented: hostKeyAlertShown, presenting: session.hostKeyMismatch) { warning in
                Button("Принять новый", role: .destructive) {
                    session.acceptNewHostKey(warning)
                }
                Button("Отменить", role: .cancel) {
                    session.hostKeyMismatch = nil
                    session.disconnect()
                }
            } message: { warning in
                Text("Адрес \(warning.host) прислал другой SSH-ключ.\nБыло: \(warning.stored)\nСтало: \(warning.presented)\n\nЕсли вы не меняли ключ на роутере — нажмите «Отменить»: это может быть подмена.")
            }
            .alert("Опасная команда", isPresented: $showDangerAlert, presenting: danger) { item in
                Button("Выполнить всё равно", role: .destructive) {
                    let action = item.action
                    danger = nil
                    Haptics.warning()
                    action()
                }
                Button("Отмена", role: .cancel) { danger = nil }
            } message: { item in
                Text("Похоже на: \(item.labels.joined(separator: ", ")).\nЕсли это про AdGuard Home — не правьте /etc/AdGuardHome/config.yaml вручную и не перезапускайте adguardhome: правки только через HTTP API :3000. Выполнить всё равно?")
            }
    }

    private var alertsSecondView: some View {
        sheetsView
            .alert("Отправить отчёт Muse?", isPresented: $showMuseConfirm) {
                Button("Отправить") {
                    Task { await runSOS("send-now") }
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("На роутере выполнится /root/safety/sos.sh send-now — отчёт об аварии уйдёт в Muse.")
            }
            .alert("SSH не подключён", isPresented: $noSSHAlert) {
                Button("Подключить") { connectNow() }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Кнопка работает через SSH к роутеру. Подключитесь и повторите.")
            }
            .alert("sos.sh не найден", isPresented: $sosMissingAlert) {
                Button("Локальная диагностика") {
                    sendSnippet(diagnosticsCommand)
                    flashMessage("Запускаю диагностику в терминале")
                }
                Button("Повторить") {
                    Task { await runSOS("trigger") }
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Файла /root/safety/sos.sh на роутере пока нет. Можно нажать «Повторить» позже или запустить локальную проверку прямо в терминале.")
            }
    }

    private var sheetsView: some View {
        baseView
            .sheet(isPresented: $showKeySheet) {
                keySheet
            }
            .sheet(isPresented: $showShareSheet) {
                SSHActivitySheet(items: shareItems)
                    .ignoresSafeArea()
            }
    }

    private var baseView: some View {
        VStack(spacing: 0) {
            statusBar
            statusPillsBar
            terminalArea
            actionBar
            keysBar
            quickBar
        }
        .background(Color(red: 0.04, green: 0.05, blue: 0.07).ignoresSafeArea())
        .overlay(alignment: .bottom) { flashToast }
        .navigationTitle("SSH · Flint 4")
        .navigationBarTitleDisplayMode(.inline)
        // Тёмная шапка без preferredColorScheme: сама сцена остаётся системной,
        // а кнопки и заголовок явно белые и читаемые.
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbarBackground(Color(red: 0.05, green: 0.06, blue: 0.09), for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .tint(.white)
        .toolbar { navToolbar }
    }

    @ToolbarContentBuilder
    private var navToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button("Закрыть") {
                session.disconnect()
                dismiss()
            }
            .foregroundStyle(.white)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                showKeySheet = true
            } label: {
                Image(systemName: "key")
                    .foregroundStyle(.white)
            }
            .accessibilityLabel("Ключ SSH и Face ID")
        }
    }

    private func prepareAndConnect() async {
        bridge.onInput = { data in
            session.send(data)
        }
        bridge.onResize = { cols, rows in
            session.changeSize(cols: cols, rows: rows)
        }
        bridge.onPasteRequest = {
            pasteFromPasteboard(execute: false)
        }
        session.onOutput = { data in
            bridge.feed(data)
        }
        session.lanHost = lanHostFromTools
        session.hostMode = SSHHostMode(rawValue: hostModeRaw) ?? .lan
        session.user = "root"
        // Даём экрану полностью отрисоваться: рукопожатие SSH не должно
        // совпадать с первым кадром открытия терминала.
        try? await Task.sleep(nanoseconds: 250_000_000)
        guard !Task.isCancelled else { return }
        if keys.hasKey {
            if requireFaceID {
                let ok = await checkFaceID()
                if ok && session.status == .idle {
                    session.connect(cols: bridge.columns, rows: bridge.rows)
                }
            } else {
                faceIDPassed = true
                session.connect(cols: bridge.columns, rows: bridge.rows)
            }
        } else {
            showKeySheet = true
        }
    }

    private func handleFaceIDToggle(_ on: Bool) {
        // Выключили Face ID в настройках ключа — не держим терминал закрытым.
        if !on && !faceIDPassed && keys.hasKey {
            faceIDPassed = true
            faceIDMessage = nil
            if session.status == .idle { connectNow() }
        }
    }

    // MARK: - Верхняя строка статуса

    private var statusBar: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(color(for: session.status))
                .frame(width: 8, height: 8)
            Text(statusLine)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            hostModeToggle
            Button {
                Haptics.tap()
                session.refreshStatus()
            } label: {
                Group {
                    if session.isFetchingStatus {
                        ProgressView()
                            .scaleEffect(0.55)
                            .tint(.white)
                            .frame(width: 22, height: 22)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 22, height: 22)
                    }
                }
                .foregroundStyle(.white.opacity(session.status == .ready ? 0.85 : 0.35))
            }
            .buttonStyle(.plain)
            .disabled(session.status != .ready)
            .accessibilityLabel("Обновить состояние роутера")
            Text("\(bridge.columns)×\(bridge.rows)")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.white.opacity(0.45))
            Button {
                if case .connecting = session.status { return }
                if session.status == .ready {
                    session.disconnect()
                } else {
                    connectNow()
                }
            } label: {
                Text(session.status == .ready ? "Отключить" : "Подключить")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .foregroundStyle(.white)
                    .background(Color.white.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var statusLine: String {
        let base = session.status.text
        guard !session.activeHost.isEmpty else { return base }
        let label = session.activeHost == SSHSession.tailscaleHost ? "TS" : "LAN"
        return "\(base) · \(label) \(session.activeHost)"
    }

    private var hostModeToggle: some View {
        HStack(spacing: 0) {
            modePill("LAN", raw: "lan")
            modePill("TS", raw: "ts")
        }
        .padding(2)
        .background(Color.white.opacity(0.10), in: Capsule())
    }

    private func modePill(_ title: String, raw: String) -> some View {
        let active = hostModeRaw == raw
        return Button {
            guard hostModeRaw != raw else { return }
            Haptics.select()
            hostModeRaw = raw
            session.hostMode = SSHHostMode(rawValue: raw) ?? .lan
            session.lanHost = lanHostFromTools
            flashMessage("Вход: \(title) (\(raw == "ts" ? SSHSession.tailscaleHost : lanHostFromTools))")
            if keys.hasKey {
                if requireFaceID && !faceIDPassed {
                    Task {
                        if await checkFaceID() { connectNow() }
                    }
                } else {
                    connectNow()
                }
            }
        } label: {
            Text(title)
                .font(.system(size: 10, weight: .bold))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .foregroundStyle(active ? Color.black.opacity(0.85) : Color.white.opacity(0.75))
                .background(active ? Color.white.opacity(0.9) : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Подключаться через \(title)")
    }

    private func color(for status: SSHSession.Status) -> SwiftUI.Color {
        switch status {
        case .ready: return SwiftUI.Color.green
        case .connecting: return SwiftUI.Color.orange
        case .failed: return SwiftUI.Color.red
        case .closed: return SwiftUI.Color.gray
        case .idle: return SwiftUI.Color.gray
        }
    }

    private var hostKeyAlertShown: Binding<Bool> {
        Binding(get: { session.hostKeyMismatch != nil },
                set: { shown in if !shown { session.hostKeyMismatch = nil } })
    }

    // MARK: - v6.37: компактная сворачиваемая плашка состояния роутера

    private var statusPillsBar: some View {
        HStack(spacing: 6) {
            if pillsCollapsed {
                compactPills
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        statusBoolPill("AGH", value: session.routerStatus?.agh)
                        statusBoolPill("Clash", value: session.routerStatus?.clash)
                        statusBoolPill("xray", value: session.routerStatus?.xray)
                        statusMemPill
                        statusTempPill
                        statusUptimePill
                    }
                    .padding(.vertical, 1)
                }
            }
            Button {
                Haptics.tap()
                withAnimation(.easeInOut(duration: 0.18)) { pillsCollapsed.toggle() }
            } label: {
                Image(systemName: pillsCollapsed ? "chevron.down" : "chevron.up")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(pillsCollapsed ? "Показать состояние роутера" : "Свернуть состояние роутера")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 2)
    }

    private var compactPills: some View {
        let s = session.routerStatus
        return HStack(spacing: 5) {
            miniBool("AGH", value: s?.agh)
            miniBool("Clash", value: s?.clash)
            miniBool("xray", value: s?.xray)
            if let mem = s?.memUsedPct { Text("· Mem \(mem)%") }
            if let temp = s?.tempC { Text("· \(temp)°") }
            if let up = s?.uptimeSec { Text("· \(SSHStatusSnapshot.uptimeShort(up))") }
            if s == nil { Text("нет данных").foregroundStyle(.white.opacity(0.4)) }
        }
        .font(.system(size: 10, weight: .semibold, design: .monospaced))
        .foregroundStyle(.white.opacity(0.8))
        .lineLimit(1)
    }

    private func miniBool(_ title: String, value: Bool?) -> some View {
        HStack(spacing: 2) {
            Circle().fill(dotColor(value)).frame(width: 6, height: 6)
            Text(title)
        }
    }

    private func pill(_ title: String, dot: SwiftUI.Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(dot).frame(width: 6, height: 6)
            Text(title)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.88))
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Color.white.opacity(0.08), in: Capsule())
    }

    private func statusBoolPill(_ title: String, value: Bool?) -> some View {
        pill(title, dot: dotColor(value))
    }

    private var statusMemPill: some View {
        let mem = session.routerStatus?.memUsedPct
        let dot: SwiftUI.Color
        if let mem {
            dot = mem >= 85 ? .red : (mem >= 70 ? .orange : SwiftUI.Color(red: 0.30, green: 0.80, blue: 0.45))
        } else {
            dot = Color.white.opacity(0.3)
        }
        return pill(mem.map { "Mem \($0)%" } ?? "Mem —", dot: dot)
    }

    private var statusTempPill: some View {
        let temp = session.routerStatus?.tempC
        let dot: SwiftUI.Color
        if let temp {
            dot = temp >= 75 ? .red : (temp >= 65 ? .orange : SwiftUI.Color(red: 0.30, green: 0.80, blue: 0.45))
        } else {
            dot = Color.white.opacity(0.3)
        }
        return pill(temp.map { "Temp \($0)°" } ?? "Temp —", dot: dot)
    }

    private var statusUptimePill: some View {
        let up = session.routerStatus?.uptimeSec
        let dot: SwiftUI.Color = (up ?? 0) > 0 ? SwiftUI.Color(red: 0.30, green: 0.80, blue: 0.45) : Color.white.opacity(0.3)
        let text = up.map { "Up \(SSHStatusSnapshot.uptimeShort($0))" } ?? "Up —"
        return pill(text, dot: dot)
    }

    private func dotColor(_ value: Bool?) -> SwiftUI.Color {
        guard let value else { return Color.white.opacity(0.3) }
        return value ? SwiftUI.Color(red: 0.30, green: 0.80, blue: 0.45) : .red
    }

    // MARK: - Терминал

    private var terminalArea: some View {
        TerminalHostView(bridge: bridge, fontSize: CGFloat(fontSize))
            .background(Color(red: 0.05, green: 0.06, blue: 0.09))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                if requireFaceID && keys.hasKey && !faceIDPassed {
                    faceIDLockPanel
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(red: 0.05, green: 0.06, blue: 0.09),
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
            .padding(.horizontal, 10)
    }

    private var faceIDLockPanel: some View {
        VStack(spacing: 10) {
            Image(systemName: "faceid")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(accent)
            Text("SSH-терминал под Face ID")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white)
            Text("Подтвердите лицо или код-пароль iPhone — после этого терминал подключится к Flint 4.")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.65))
                .multilineTextAlignment(.center)
            if let message = faceIDMessage {
                Text(message)
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
            Button {
                Task {
                    if await checkFaceID() {
                        if session.status == .idle { connectNow() }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    if faceIDChecking { ProgressView().scaleEffect(0.65).tint(.white) }
                    Text("Разблокировать")
                        .font(.system(size: 13, weight: .semibold))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .foregroundStyle(.white)
                .background(accent, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(faceIDChecking)
            Text("Если Face ID не срабатывает — iOS предложит код-пароль. Отключить запрос можно в ключе (кнопка 🔑 сверху).")
                .font(.system(size: 9.5))
                .foregroundStyle(.white.opacity(0.45))
                .multilineTextAlignment(.center)
        }
        .padding(18)
    }

    // MARK: - v6.37: панель действий

    private var actionBar: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    actionChip("Вставить", icon: "doc.on.clipboard") { pasteFromPasteboard(execute: false) }
                    actionChip("Вставить и ↵", icon: "return") { pasteFromPasteboard(execute: true) }
                    actionChip("Копировать", icon: "doc.on.doc") { copyOutput() }
                    actionChip("Поделиться", icon: "square.and.arrow.up") { shareLog() }
                    actionChip("Очистить", icon: "eraser") { clearTerminal() }
                    actionChip("A−", icon: nil) { changeFont(by: -1) }
                    actionChip("A+", icon: nil) { changeFont(by: 1) }
                }
                .padding(.vertical, 4)
            }
            sosButton
            museButton
        }
        .padding(.horizontal, 10)
    }

    private var sosButton: some View {
        Button {
            triggerSOS()
        } label: {
            Text("🚨 Починить")
                .font(.system(size: 11, weight: .bold))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .foregroundStyle(.white)
                .background(Color.red.opacity(0.82), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.6))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Что-то сломалось — починить (SOS)")
    }

    private var museButton: some View {
        Button {
            Haptics.tap()
            showMuseConfirm = true
        } label: {
            Text("Отчёт Muse")
                .font(.system(size: 11, weight: .bold))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .foregroundStyle(.white)
                .background(Color.white.opacity(0.14), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.2), lineWidth: 0.6))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Отправить отчёт Muse")
    }

    private func actionChip(_ title: String, icon: String?, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 4) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 10, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .foregroundStyle(.white.opacity(0.92))
            .background(Color.white.opacity(0.11), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - v6.37: полоса спецсимволов

    private struct KeySpec: Identifiable {
        let id = UUID()
        let title: String
        var bytes: [UInt8]? = nil
        var text: String? = nil
        var isRepeat: Bool = false
    }

    private let keySpecs: [KeySpec] = [
        KeySpec(title: "Esc", bytes: [0x1B]),
        KeySpec(title: "Tab", bytes: [0x09]),
        KeySpec(title: "Ctrl+C", bytes: [0x03]),
        KeySpec(title: "Ctrl+D", bytes: [0x04]),
        KeySpec(title: "↑", bytes: [0x1B, 0x5B, 0x41]),
        KeySpec(title: "↓", bytes: [0x1B, 0x5B, 0x42]),
        KeySpec(title: "←", bytes: [0x1B, 0x5B, 0x44]),
        KeySpec(title: "→", bytes: [0x1B, 0x5B, 0x43]),
        KeySpec(title: "|", text: "|"),
        KeySpec(title: "/", text: "/"),
        KeySpec(title: "-", text: "-"),
        KeySpec(title: "~", text: "~"),
        KeySpec(title: ">", text: ">"),
        KeySpec(title: "$", text: "$"),
        KeySpec(title: "Повтор", isRepeat: true)
    ]

    private var keysBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(keySpecs) { spec in
                    keyChip(spec.title, highlighted: spec.isRepeat && !bridge.lastCommand.isEmpty) {
                        handleKey(spec)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 2)
        }
    }

    private func handleKey(_ spec: KeySpec) {
        if spec.isRepeat {
            let command = bridge.lastCommand
            guard !command.isEmpty else { return }
            sendSnippet(command)
        } else if let bytes = spec.bytes {
            bridge.terminal?.send(bytes)
        } else if let text = spec.text {
            bridge.terminal?.send(txt: text)
        }
    }

    private func keyChip(_ title: String, highlighted: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Text(title)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .lineLimit(1)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .foregroundStyle(highlighted ? Color.black.opacity(0.85) : Color.white.opacity(0.92))
                .background(highlighted ? Color.white.opacity(0.85) : Color.white.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Сниппеты

    private var quickBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(presets) { preset in
                    Button {
                        Haptics.tap()
                        sendSnippet(preset.command)
                    } label: {
                        Text(preset.title)
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .foregroundStyle(.white)
                            .background(Color.white.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            .padding(.top, 2)
        }
    }

    private var flashToast: some View {
        Group {
            if let flash {
                Text(flash)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.78), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.15), lineWidth: 0.6))
                    .padding(.bottom, 120)
                    .transition(.opacity)
            }
        }
    }

    // MARK: - Действия

    private func connectNow() {
        guard keys.hasKey else {
            showKeySheet = true
            return
        }
        session.lanHost = lanHostFromTools
        session.hostMode = SSHHostMode(rawValue: hostModeRaw) ?? .lan
        session.connect(cols: bridge.columns, rows: bridge.rows)
    }

    @discardableResult
    private func checkFaceID() async -> Bool {
        guard !faceIDChecking else { return faceIDPassed }
        faceIDChecking = true
        defer { faceIDChecking = false }
        let context = LAContext()
        context.localizedCancelTitle = "Отмена"
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            // Нет Face ID и кода-пароля — не запираем терминал.
            faceIDPassed = true
            faceIDMessage = nil
            return true
        }
        do {
            let ok = try await context.evaluatePolicy(.deviceOwnerAuthentication,
                                                      localizedReason: "Открыть SSH-терминал Flint 4")
            if ok {
                faceIDPassed = true
                faceIDMessage = nil
                Haptics.success()
            } else {
                faceIDMessage = "Лицо не подтверждено."
            }
            return ok
        } catch {
            faceIDMessage = "Face ID не подтверждён: \(error.localizedDescription)"
            return false
        }
    }

    private func flashMessage(_ text: String) {
        withAnimation(.easeInOut(duration: 0.2)) { flash = text }
        flashTask?.cancel()
        flashTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.2)) { flash = nil }
        }
    }

    // MARK: Вставка

    /// Убирает BOM и приводит переводы строк к `\n` без искажения текста.
    static func sanitizePaste(_ raw: String) -> String {
        var s = raw
        while s.hasPrefix("\u{FEFF}") { s.removeFirst() }
        s = s.replacingOccurrences(of: "\r\n", with: "\n")
        s = s.replacingOccurrences(of: "\r", with: "\n")
        while s.hasSuffix("\n") { s.removeLast() }
        return s
    }

    static func dangerLabels(in text: String) -> [String] {
        let patterns: [(String, String)] = [
            ("\\brm\\s+-[A-Za-z]*[rf]", "rm -rf"),
            ("\\breboot\\b", "reboot"),
            ("\\bpoweroff\\b", "poweroff"),
            ("\\bkillall\\b", "killall"),
            ("\\bsysupgrade\\b", "sysupgrade"),
            ("/etc/AdGuardHome/config\\.yaml", "/etc/AdGuardHome/config.yaml"),
            ("\\badguardhome\\s+restart\\b", "adguardhome restart"),
            ("(^|[\\s;|&])>\\s*/etc/", "запись в /etc/")
        ]
        var labels: [String] = []
        for (pattern, label) in patterns {
            if text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil {
                labels.append(label)
            }
        }
        return labels
    }

    private func pasteFromPasteboard(execute: Bool) {
        guard let raw = UIPasteboard.general.string else {
            flashMessage("Буфер обмена пуст")
            return
        }
        let text = SSHTerminalView.sanitizePaste(raw)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            flashMessage("В буфере только пробелы")
            return
        }
        let labels = SSHTerminalView.dangerLabels(in: text)
        let run: () -> Void = { [text] in
            insertIntoTerminal(text, enter: execute)
        }
        if labels.isEmpty {
            run()
        } else {
            danger = PendingDanger(labels: labels, action: run)
            showDangerAlert = true
        }
    }

    /// Чистая вставка ровно тех байтов, что лежат в буфере: в bracketed paste
    /// оборачиваем ровно `ESC[200~…ESC[201~`, без встроенной панели SwiftTerm.
    private func insertIntoTerminal(_ text: String, enter: Bool) {
        guard !text.isEmpty else { return }
        let bracketed = bridge.terminal?.getTerminal().bracketedPasteMode ?? false
        var bytes = Data()
        if bracketed { bytes.append(contentsOf: [0x1B, 0x5B, 0x32, 0x30, 0x30, 0x7E]) }
        bytes.append(Data(text.utf8))
        if bracketed { bytes.append(contentsOf: [0x1B, 0x5B, 0x32, 0x30, 0x31, 0x7E]) }
        if enter { bytes.append(contentsOf: [0x0D]) }
        session.send(bytes)
        if enter {
            bridge.noteCommand(text)
        } else {
            bridge.noteInsertedText(text)
        }
        Haptics.tap()
        if enter { flashMessage("Вставлено и выполнено") } else { flashMessage("Вставлено") }
    }

    private func sendSnippet(_ command: String) {
        let labels = SSHTerminalView.dangerLabels(in: command)
        let run: () -> Void = { [command] in
            session.send(Data((command + "\n").utf8))
            bridge.noteCommand(command)
            Haptics.tap()
        }
        if labels.isEmpty {
            run()
        } else {
            danger = PendingDanger(labels: labels, action: run)
            showDangerAlert = true
        }
    }

    // MARK: Вывод

    private func copyOutput() {
        let text = bridge.outputText(maxLines: 80)
        guard !text.isEmpty else {
            flashMessage("Вывод пуст")
            return
        }
        UIPasteboard.general.string = text
        Haptics.success()
        flashMessage("Скопировано: \(text.components(separatedBy: "\n").count) строк")
    }

    private func shareLog() {
        let text = bridge.outputText(maxLines: 200)
        guard !text.isEmpty else {
            flashMessage("Вывод пуст")
            return
        }
        shareItems = [text]
        showShareSheet = true
    }

    private func clearTerminal() {
        bridge.clear()
        bridge.clearTypedLine()
        Haptics.tap()
        flashMessage("Очищено")
    }

    private func changeFont(by delta: Double) {
        let next = min(18, max(9, fontSize + delta))
        guard next != fontSize else {
            flashMessage("Размер шрифта: \(Int(fontSize)) pt")
            return
        }
        fontSize = next
        flashMessage("Шрифт: \(Int(next)) pt")
    }

    // MARK: SOS / Muse

    private func triggerSOS() {
        switch session.status {
        case .ready:
            Task { await runSOS("trigger") }
        default:
            noSSHAlert = true
        }
    }

    private func runSOS(_ action: String) async {
        let outcome = await session.runSOS(action: action)
        switch outcome {
        case .ok(let text):
            let name = action == "send-now" ? "Отчёт Muse" : "SOS"
            var note = "\r\n[\(name)] выполнено."
            if !text.isEmpty { note += "\n" + text }
            note += "\r\n"
            bridge.feed(Data(note.utf8))
            Haptics.success()
            session.refreshStatus()
        case .missing:
            bridge.feed(Data("\r\n[SOS] На роутере нет /root/safety/sos.sh — кнопка пока не готова. Можно запустить локальную диагностику.\r\n".utf8))
            Haptics.warning()
            sosMissingAlert = true
        case .failed(let message):
            bridge.feed(Data("\r\n[SOS] Не получилось: \(message)\r\n".utf8))
            Haptics.error()
        case .notConnected:
            noSSHAlert = true
        }
    }

    // MARK: - Настройки ключа

    private var keySheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Image(systemName: "key.horizontal.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(accent)
                        Text("Ключ SSH для Flint 4")
                            .font(.system(size: 15, weight: .bold))
                    }
                    Text("Ключ ed25519 создаётся на iPhone и хранится только в Keychain. Приватная часть никогда не покидает телефон.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)

                    if keys.hasKey {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Публичный ключ")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Text(keys.publicKeyLine)
                                .font(.system(size: 10, design: .monospaced))
                                .textSelection(.enabled)
                                .padding(9)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.primary.opacity(0.06),
                                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            Button {
                                UIPasteboard.general.string = keys.publicKeyLine
                                Haptics.success()
                            } label: {
                                Text("Скопировать ключ")
                                    .font(.system(size: 12, weight: .semibold))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .foregroundStyle(accent)
                                    .glassPill(tint: accent)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    // v6.37: опциональный Face ID при открытии SSH (по умолчанию выключен).
                    Toggle(isOn: $requireFaceID) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Запрашивать Face ID при открытии SSH")
                                .font(.system(size: 12.5, weight: .semibold))
                            Text("По умолчанию выключено. Используется Face ID или код-пароль iPhone; если биометрия недоступна, терминал не блокируется.")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tint(accent)

                    HintedButton(title: "Добавить ключ на роутер",
                                 explain: "Публичный ключ допишется в /root/.ssh/authorized_keys на Flint 4 (права 600). После этого терминал подключается по ключу, пароль не нужен.") {
                        Task {
                            installing = true
                            keyInstalled = await tools.installSSHKey(keys.publicKeyLine)
                            installing = false
                            if keyInstalled {
                                connectWithFaceIDCheck()
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if installing { ProgressView().scaleEffect(0.7) }
                            Text(keyInstalled ? "Ключ на роутере" : "Добавить ключ на роутер")
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .foregroundStyle(.white)
                        .background(accent, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(installing || !keys.hasKey)

                    if keyInstalled {
                        Button {
                            showKeySheet = false
                            connectWithFaceIDCheck()
                        } label: {
                            Text("Подключиться")
                                .font(.system(size: 13, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .foregroundStyle(accent)
                                .glassPill(tint: accent)
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        Haptics.warning()
                        keys.generate()
                    } label: {
                        Text(keys.hasKey ? "Создать новый ключ" : "Создать ключ")
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .foregroundStyle(.orange)
                            .glassPill(tint: .orange)
                    }
                    .buttonStyle(.plain)

                    Text("На Flint 4 вход по паролю отключён (dropbear: PasswordAuth off) — без вашего ключа в authorized_keys терминал не пустит. Ключ ПК остаётся на месте, новый просто добавляется рядом.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                .padding(16)
            }
            .navigationTitle("Ключ SSH")
            .toolbarColorScheme(.dark, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Готово") { showKeySheet = false }
                }
            }
        }
    }

    private func connectWithFaceIDCheck() {
        Task {
            if requireFaceID && !faceIDPassed {
                let ok = await checkFaceID()
                guard ok else { return }
            }
            connectNow()
        }
    }
}

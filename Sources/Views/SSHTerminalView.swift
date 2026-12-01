import Citadel
import NIOCore
import NIOSSH
import SwiftTerm
import SwiftUI
import UIKit

// MARK: - SSH-сессия к Flint 4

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

    @Published private(set) var status: Status = .idle
    @Published var host: String = "192.168.8.1"
    @Published var user: String = "root"

    private var client: SSHClient?
    private var writer: TTYStdinWriter?
    private var task: Task<Void, Never>?
    var onOutput: ((Data) -> Void)?

    func connect(cols: Int = 100, rows: Int = 32) {
        guard case .connecting = status else {
            task?.cancel()
            status = .connecting
            task = Task { await run(cols: cols, rows: rows) }
            return
        }
    }

    func disconnect() {
        task?.cancel()
        task = nil
        writer = nil
        if let client {
            Task { try? await client.close() }
        }
        client = nil
        status = .closed
    }

    func send(_ data: Data) {
        guard let writer else { return }
        let buffer = ByteBuffer(bytes: data)
        Task {
            try? await writer.write(buffer)
        }
    }

    private func run(cols: Int, rows: Int) async {
        guard let key = SSHKeyStore.shared.privateKey() else {
            status = .failed("в Keychain нет ключа — создайте его")
            return
        }
        let userName = user
        var settings = SSHClientSettings(
            host: host,
            port: 22,
            authenticationMethod: { .ed25519(username: userName, privateKey: key) },
            hostKeyValidator: .acceptAnything()
        )
        // dropbear на OpenWrt не умеет aes-gcm и curve25519-обмен: нужен ровно
        // aes128-ctr + diffie-hellman-group14-sha256. Минимальный точный набор
        // вместо .all — меньше вариантов для сбоя при рукопожатии.
        var algorithms = SSHAlgorithms()
        algorithms.transportProtectionSchemes = .add([AES128CTR.self])
        algorithms.keyExchangeAlgorithms = .add([DiffieHellmanGroup14Sha256.self])
        settings.algorithms = algorithms
        do {
            let connected = try await SSHClient.connect(to: settings)
            client = connected
            status = .ready
            let pty = SSHChannelRequestEvent.PseudoTerminalRequest(
                wantReply: true,
                term: "xterm-256color",
                terminalCharacterWidth: cols,
                terminalRowHeight: rows,
                terminalPixelWidth: 0,
                terminalPixelHeight: 0,
                terminalModes: SSHTerminalModes([:])
            )
            try await connected.withPTY(pty) { [weak self] inbound, outbound in
                await MainActor.run { self?.writer = outbound }
                for try await event in inbound {
                    switch event {
                    case .stdout(let buffer):
                        if let data = buffer.getData(at: buffer.readerIndex,
                                                     length: buffer.readableBytes) {
                            await MainActor.run { self?.onOutput?(data) }
                        }
                    case .stderr(let buffer):
                        if let data = buffer.getData(at: buffer.readerIndex,
                                                     length: buffer.readableBytes) {
                            await MainActor.run { self?.onOutput?(data) }
                        }
                    }
                }
            }
            status = .closed
        } catch {
            status = .failed(SSHSession.short(error))
            ErrorLogStore.shared.add(where_: "ssh", message: SSHSession.short(error))
        }
    }

    static func short(_ error: Error) -> String {
        let text = String(describing: error)
        return text.count > 120 ? String(text.prefix(120)) + "…" : text
    }
}

// MARK: - Мост к SwiftTerm

final class TerminalBridge: NSObject, ObservableObject, TerminalViewDelegate {
    weak var terminal: TerminalView?
    var onInput: ((Data) -> Void)?
    @Published var title: String = "Flint 4"
    @Published var columns: Int = 80
    @Published var rows: Int = 24

    func feed(_ data: Data) {
        guard let terminal else { return }
        terminal.feed(byteArray: ArraySlice([UInt8](data)))
    }

    func clear() {
        feed(Data("\u{1b}[2J\u{1b}[H".utf8))
    }

    // MARK: TerminalViewDelegate

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        onInput?(Data(data))
    }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        columns = newCols
        rows = newRows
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

struct TerminalHostView: UIViewRepresentable {
    @ObservedObject var bridge: TerminalBridge

    func makeUIView(context: Context) -> TerminalView {
        // Ненулевой стартовый размер: SwiftTerm считает колонки и строки из frame,
        // и с нулевым прямоугольником терминал может уронить приложение при открытии.
        let view = TerminalView(frame: CGRect(x: 0, y: 0, width: 360, height: 560))
        view.backgroundColor = UIColor(red: 0.05, green: 0.06, blue: 0.09, alpha: 1)
        if let font = UIFont(name: "Menlo", size: 12) {
            view.setFonts(normal: font, bold: UIFont(name: "Menlo-Bold", size: 12) ?? font,
                          italic: font, boldItalic: font)
        }
        view.terminalDelegate = bridge
        bridge.terminal = view
        return view
    }

    func updateUIView(_ uiView: TerminalView, context: Context) {}
}

// MARK: - Экран терминала

struct SSHTerminalView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss
    @StateObject private var session = SSHSession()
    @StateObject private var bridge = TerminalBridge()
    @StateObject private var keys = SSHKeyStore.shared

    @State private var keyInstalled = false
    @State private var installing = false
    @State private var showKeySheet = false

    private var accent: SwiftUI.Color { theme.accent ?? Color(red: 0.30, green: 0.68, blue: 0.55) }

    struct Preset: Identifiable {
        let id = UUID()
        let title: String
        let command: String
    }

    private let presets: [Preset] = [
        Preset(title: "Загрузка", command: "uptime; cat /proc/loadavg"),
        Preset(title: "Память", command: "free -m"),
        Preset(title: "Журнал", command: "logread | tail -40"),
        Preset(title: "Процессы", command: "top -bn1 | head -20"),
        Preset(title: "Clash", command: "clash_meta -t -d /etc/openclash 2>&1 | tail -5"),
        Preset(title: "Диск", command: "df -h /tmp/mountd/disk1_part1")
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                statusBar
                TerminalHostView(bridge: bridge)
                    .background(Color(red: 0.05, green: 0.06, blue: 0.09))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(.horizontal, 10)
                quickBar
            }
            .background(Color(red: 0.04, green: 0.05, blue: 0.07).ignoresSafeArea())
            .navigationTitle("SSH · Flint 4")
            .navigationBarTitleDisplayMode(.inline)
            // Тёмная шапка без preferredColorScheme: сама сцена остаётся системной,
            // а кнопки и заголовок явно белые и читаемые.
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(Color(red: 0.05, green: 0.06, blue: 0.09), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .tint(.white)
            .toolbar {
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
                }
            }
            .task {
                bridge.onInput = { data in
                    session.send(data)
                }
                session.onOutput = { data in
                    bridge.feed(data)
                }
                session.host = tools.baseURL
                    .replacingOccurrences(of: "http://", with: "")
                    .replacingOccurrences(of: "https://", with: "")
                // Даём экрану полностью отрисоваться: рукопожатие SSH не должно
                // совпадать с первым кадром открытия терминала.
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled else { return }
                if keys.hasKey {
                    session.connect(cols: bridge.columns, rows: bridge.rows)
                } else {
                    showKeySheet = true
                }
            }
            .onDisappear {
                session.disconnect()
            }
            .sheet(isPresented: $showKeySheet) {
                keySheet
            }
        }
    }

    private var statusBar: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(color(for: session.status))
                .frame(width: 8, height: 8)
            Text(session.status.text)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
            Spacer()
            Text("\(bridge.columns)×\(bridge.rows)")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.white.opacity(0.45))
            Button {
                if case .connecting = session.status { return }
                if session.status == .ready {
                    session.disconnect()
                } else {
                    session.connect(cols: bridge.columns, rows: bridge.rows)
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

    private func color(for status: SSHSession.Status) -> SwiftUI.Color {
        switch status {
        case .ready: return SwiftUI.Color.green
        case .connecting: return SwiftUI.Color.orange
        case .failed: return SwiftUI.Color.red
        case .closed: return SwiftUI.Color.gray
        case .idle: return SwiftUI.Color.gray
        }
    }

    private var quickBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(presets) { preset in
                    Button {
                        Haptics.tap()
                        session.send(Data((preset.command + "\n").utf8))
                    } label: {
                        Text(preset.title)
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .foregroundStyle(.white)
                            .background(Color.white.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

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

                    HintedButton(title: "Добавить ключ на роутер",
                                 explain: "Публичный ключ допишется в /root/.ssh/authorized_keys на Flint 4 (права 600). После этого терминал подключается по ключу, пароль не нужен.") {
                        Task {
                            installing = true
                            keyInstalled = await tools.installSSHKey(keys.publicKeyLine)
                            installing = false
                            if keyInstalled {
                                session.connect(cols: bridge.columns, rows: bridge.rows)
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
                            session.connect(cols: bridge.columns, rows: bridge.rows)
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
}

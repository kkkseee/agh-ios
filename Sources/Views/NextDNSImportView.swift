import SwiftUI

// MARK: - Импорт доменов в NextDNS из списка на GitHub

struct NextDNSImportView: View {
    @EnvironmentObject var nextdns: NextDNSClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var url = "https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts"
    @State private var kind: NextDNSListKind = .denylist
    @State private var loading = false
    @State private var parsed: [String] = []
    @State private var message: String?
    @State private var messageIsError = false
    @State private var progress: Double = 0
    @State private var running = false
    @State private var result: String?

    private var accent: Color { theme.accent ?? Color(red: 0.30, green: 0.60, blue: 0.98) }

    private let presets: [(String, String)] = [
        ("StevenBlack hosts", "https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts"),
        ("AdAway", "https://adaway.org/hosts.txt"),
        ("1Hosts Lite", "https://raw.githubusercontent.com/badmojr/1Hosts/master/Lite/hosts.txt")
    ]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("https://raw.githubusercontent.com/…/hosts", text: $url)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .font(.system(size: 12, design: .monospaced))
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            ForEach(presets, id: \.1) { preset in
                                Button {
                                    Haptics.tap()
                                    url = preset.1
                                    parsed = []
                                    result = nil
                                } label: {
                                    Text(preset.0)
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .glassPill(tint: accent, active: url == preset.1)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    Button {
                        Haptics.select()
                        Task { await download() }
                    } label: {
                        HStack {
                            Spacer()
                            if loading {
                                ProgressView()
                            } else {
                                Label("Загрузить и разобрать", systemImage: "arrow.down.doc")
                                    .font(.system(size: 13, weight: .semibold))
                            }
                            Spacer()
                        }
                    }
                    .disabled(loading || running || url.isEmpty)
                } header: {
                    Text("Адрес списка")
                } footer: {
                    Text("Подойдут форматы hosts (0.0.0.0 domain), AdGuard (||domain^) и просто список доменов построчно. Комментарии # игнорируются, повторы отбрасываются.")
                        .font(.caption2)
                }

                if let message {
                    Section {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(messageIsError ? .red : .secondary)
                    }
                }

                if !parsed.isEmpty {
                    Section {
                        Picker("Список", selection: $kind) {
                            ForEach(NextDNSListKind.allCases) { k in
                                Text(k.title).tag(k)
                            }
                        }
                        .pickerStyle(.segmented)
                        if running {
                            VStack(alignment: .leading, spacing: 6) {
                                ProgressView(value: progress)
                                    .tint(accent)
                                Text("\(Int(progress * Double(parsed.count))) из \(parsed.count)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            Button {
                                Haptics.select()
                                Task { await runImport() }
                            } label: {
                                HStack {
                                    Spacer()
                                    Label("Импортировать \(parsed.count) доменов",
                                          systemImage: "square.and.arrow.down")
                                        .font(.system(size: 13, weight: .semibold))
                                    Spacer()
                                }
                            }
                            .disabled(parsed.isEmpty)
                        }
                        if let result {
                            Text(result)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.green)
                        }
                    } header: {
                        Text("Разобрано доменов: \(parsed.count)")
                    } footer: {
                        Text("Домены добавляются по одному через API NextDNS — на больших списках это займёт несколько минут. Уже имеющиеся пропускаются.")
                            .font(.caption2)
                    }

                    Section("Первые 25") {
                        ForEach(parsed.prefix(25), id: \.self) { d in
                            Text(d)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Импорт из GitHub")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }
    }

    private func download() async {
        loading = true
        message = nil
        result = nil
        defer { loading = false }
        guard let link = URL(string: url.trimmingCharacters(in: .whitespacesAndNewlines)),
              link.scheme == "https" else {
            message = "Нужен адрес https://…"
            messageIsError = true
            return
        }
        do {
            var req = URLRequest(url: link)
            req.timeoutInterval = 60
            let (data, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                message = "GitHub ответил HTTP \(http.statusCode)"
                messageIsError = true
                return
            }
            guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
                message = "Не удалось прочитать текст списка"
                messageIsError = true
                return
            }
            let domains = nextdns.parseDomainList(text)
            parsed = Array(domains.prefix(20000))
            messageIsError = parsed.isEmpty
            message = parsed.isEmpty
                ? "В списке не нашлось доменов — проверьте адрес."
                : "Готово: \(parsed.count) доменов. Проверьте список перед импортом."
            Haptics.success()
        } catch {
            message = error.localizedDescription
            messageIsError = true
            Haptics.error()
        }
    }

    private func runImport() async {
        running = true
        progress = 0
        result = nil
        let summary = await nextdns.importDomains(parsed, to: kind) { done, total in
            Task { @MainActor in
                progress = total > 0 ? Double(done) / Double(total) : 1
            }
        }
        running = false
        result = "Добавлено \(summary.added), уже было \(summary.skipped), ошибок \(summary.failed)"
        if summary.added > 0 { Haptics.success() } else { Haptics.warning() }
    }
}

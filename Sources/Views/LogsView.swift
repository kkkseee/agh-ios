import SwiftUI
import UIKit

// MARK: - v4.2.4: живые логи OpenClash, Xray и системы без SSH

struct LogsView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var filter = ""
    @State private var autoRefresh = true
    @State private var copied = false

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }
    private var sources: [LogSourceInfo] {
        tools.logs?.sources ?? [
            LogSourceInfo(id: "openclash", title: "OpenClash", exists: true),
            LogSourceInfo(id: "xray", title: "Xray (с улицы)", exists: true),
            LogSourceInfo(id: "system", title: "Система", exists: true),
            LogSourceInfo(id: "tunnel", title: "Туннель", exists: nil),
            LogSourceInfo(id: "doctor", title: "Авто-доктор", exists: nil)
        ]
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                sourcePicker
                filterRow
                logBody
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            .auroraNavigationBackground(accent: accent)
            .navigationTitle("Живые логи")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Toggle(isOn: $autoRefresh) {
                            Label("Обновлять каждые 5 с", systemImage: "arrow.triangle.2.circlepath")
                        }
                        Button {
                            UIPasteboard.general.string = logLines.joined(separator: "\n")
                            Haptics.success()
                            copied = true
                            Task {
                                try? await Task.sleep(nanoseconds: 1_500_000_000)
                                copied = false
                            }
                        } label: {
                            Label(copied ? "Скопировано" : "Скопировать всё", systemImage: "doc.on.doc")
                        }
                        Button {
                            Task { await reload() }
                        } label: { Label("Обновить", systemImage: "arrow.clockwise") }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .task { await reload() }
            .task(id: autoRefresh) {
                guard autoRefresh else { return }
                while !Task.isCancelled && autoRefresh {
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                    if Task.isCancelled || !autoRefresh { break }
                    await tools.loadLogs(source: tools.logSource, filter: filter)
                }
            }
        }
    }

    private var sourcePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(sources) { source in
                    Button {
                        Haptics.tap()
                        tools.logSource = source.id
                        Task { await tools.loadLogs(source: source.id, filter: filter) }
                    } label: {
                        HStack(spacing: 4) {
                            Text(source.title)
                                .font(.system(size: 10.5, weight: .semibold))
                            if source.exists == false {
                                Image(systemName: "slash.circle")
                                    .font(.system(size: 8))
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .foregroundStyle(tools.logSource == source.id ? .white : Color.secondary)
                        .background(
                            tools.logSource == source.id
                                ? AnyShapeStyle(accent.gradient)
                                : AnyShapeStyle(Color.primary.opacity(0.06)),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var filterRow: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextField("Фильтр по тексту", text: $filter)
                    .font(.system(size: 12))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit { Task { await reload() } }
                if !filter.isEmpty {
                    Button {
                        filter = ""
                        Task { await reload() }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.primary.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            if tools.isLoadingLogs {
                ProgressView().scaleEffect(0.7)
            } else {
                Text("\(tools.logs?.count ?? 0)")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 26)
            }
        }
    }

    private var logBody: some View {
        VStack(spacing: 0) {
            if let hint = tools.logs?.hint, !hint.isEmpty {
                Text(hint)
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
            }
            NativeScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    let lines = logLines
                    if lines.isEmpty {
                        Text(tools.logs == nil ? "Читаю лог с роутера…" : "Строк нет")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .padding(14)
                    } else {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            Text(cleanLine(line))
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(logColor(line))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 1)
                        }
                    }
                }
                .padding(.vertical, 6)
            }
            .background(Color.black.opacity(0.18),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    /// Убираем префикс времени в ISO — на телефоне он занимает полстроки.
    private func cleanLine(_ line: String) -> String {
        var text = line
        if let range = text.range(of: "msg=") {
            text = String(text[range.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
        return text
    }

    private func logColor(_ line: String) -> Color {
        let low = line.lowercased()
        // v6.38: безобидные пробы AdGuard Home :3000 без куки — спокойный серый,
        // а не красная ошибка.
        if low.contains("no authentication cookie") { return .secondary }
        // v6.38: cloudflared пишет штатные WRN / context canceled / client disconnected
        // с уровнем daemon.err — это не критическая ошибка, подсвечиваем оранжевым.
        if low.contains("cloudflared") {
            if low.contains("wrn") || low.contains("context canceled") || low.contains("client disconnected") {
                return .orange.opacity(0.9)
            }
        }
        // Настоящие ошибки — красные.
        if low.contains("error") || low.contains("fail") || low.contains("fatal")
            || low.contains("panic") || low.contains("crash") || low.contains("timeout")
            || low.contains("daemon.err") || low.contains("[err]") || low.contains("level=err") {
            return .red.opacity(0.9)
        }
        if low.contains("warn") || low.contains(" daemon.warn") { return .orange.opacity(0.9) }
        if low.contains(">>") || low.contains("direct") { return .primary.opacity(0.85) }
        return .secondary
    }

    private var logLines: [String] {
        guard let list = tools.logs?.lines else { return [] }
        return list
    }

    private func reload() async {
        await tools.loadLogs(source: tools.logSource, filter: filter)
    }
}

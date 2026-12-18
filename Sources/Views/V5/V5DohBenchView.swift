import SwiftUI
import UIKit

// MARK: - v6.6: «Тест скорости DoH» — замер DNS-over-HTTPS и выбор серверов OpenClash
//
// Серверная часть — CGI `/cgi-bin/doh_bench` на Flint 4: 18 проверенных DoH-
// серверов, замер идёт через OpenClash `127.0.0.1:7893` (реальный маршрут
// роутера) по RFC 8484 HTTP/2 POST. Для каждого сервера: cold_ms (новое
// соединение + TLS + первый запрос), warm_ms (медиана на тёплом соединении),
// loss_pct и признак `enabled` из UCI OpenClash.
//
// Выбор серверов чекбоксами → «Применить в OpenClash»: роутер сохраняет бэкап
// `/etc/config/openclash`, меняет `enabled` у записей `dns_servers` (новые —
// добавляет) и перезапускает OpenClash в фоне (~25 с).

struct V5DohBenchView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    private enum SortMode: String, CaseIterable, Identifiable {
        case warm = "Тёплый"
        case cold = "Холодный"
        var id: String { rawValue }
        var caption: String { self == .warm ? "тёплый пинг (открытое соединение)" : "холодный пинг (новое соединение + TLS)" }
    }

    @State private var sortMode: SortMode = .warm
    @State private var selected: Set<String> = []
    @State private var selectionInitialized = false
    @State private var copiedURL: String?
    @State private var confirmApply = false
    @State private var message: String?

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    private var tested: Bool { tools.dohTestedAt != nil }

    private func metric(_ s: DohBenchServer) -> Double? {
        sortMode == .warm ? s.warmMs : s.coldMs
    }

    private func otherMetric(_ s: DohBenchServer) -> Double? {
        sortMode == .warm ? s.coldMs : s.warmMs
    }

    private var sortedServers: [DohBenchServer] {
        guard tested else { return tools.dohServers }
        return tools.dohServers.sorted { a, b in
            let am = metric(a) ?? (a.ok == true ? Double.greatestFiniteMagnitude : .infinity)
            let bm = metric(b) ?? (b.ok == true ? Double.greatestFiniteMagnitude : .infinity)
            if am != bm { return am < bm }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    /// Лучшие три сервера по выбранному пингу (только ответившие 200).
    private var topRanks: [String: Int] {
        let ranked = tools.dohServers
            .filter { $0.ok == true && metric($0) != nil }
            .sorted { (metric($0) ?? .infinity) < (metric($1) ?? .infinity) }
        var out: [String: Int] = [:]
        for (i, s) in ranked.prefix(3).enumerated() { out[s.id] = i + 1 }
        return out
    }

    private var enabledCount: Int { tools.dohServers.filter { $0.enabled == true }.count }

    private var changedCount: Int {
        let enabled = Set(tools.dohServers.filter { $0.enabled == true }.map { $0.url })
        return selected.symmetricDifference(enabled).count
    }

    private var confirmMessage: String {
        if changedCount == 0 {
            return "Выбор совпадает с текущим OpenClash — ничего не изменится, перезапуск не нужен."
        }
        return "В OpenClash будут включены выбранные DoH-серверы (\(selected.count)), остальные выключены. OpenClash перезапустится — интернет и DNS дома пропадут примерно на 25 секунд. Перед изменением роутер сохранит бэкап /etc/config/openclash."
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    controlCard
                    if tested { sortPicker }
                    serversCard
                    applyCard
                    noteCard
                }
                .padding(.horizontal, 14)
                .padding(.top, 6)
                .padding(.bottom, 28)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Тест скорости DoH")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .task {
                if tools.dohServers.isEmpty { _ = await tools.loadDohList() }
                if !selectionInitialized {
                    selected = Set(tools.dohServers.filter { $0.enabled == true }.map { $0.url })
                    selectionInitialized = true
                }
            }
            .refreshable {
                _ = await tools.loadDohList()
                selected = Set(tools.dohServers.filter { $0.enabled == true }.map { $0.url })
            }
            .alert("Применить выбранные DoH?", isPresented: $confirmApply) {
                Button(changedCount == 0 ? "Понятно" : "Применить") {
                    if changedCount > 0 { applySelected() }
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text(confirmMessage)
            }
        }
    }

    // MARK: - Запуск теста

    private var controlCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                ZStack {
                    Circle().fill(accent.opacity(0.14)).frame(width: 32, height: 32)
                    Image(systemName: "bolt.horizontal.circle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(accent)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("DNS-over-HTTPS серверы OpenClash")
                        .font(.system(size: 13.5, weight: .bold))
                    Text("Замер через OpenClash \(tools.dohProxy ?? "127.0.0.1:7893")")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Text("\(enabledCount) вкл.")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(enabledCount > 0 ? .green : .secondary)
            }

            Button {
                runTest()
            } label: {
                HStack(spacing: 8) {
                    if tools.isRunningDohTest || tools.isLoadingDohList {
                        ProgressView()
                            .scaleEffect(0.8)
                            .frame(width: 14, height: 14)
                    } else {
                        Image(systemName: "speedometer")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    Text(tools.isRunningDohTest ? "Идёт замер…"
                         : (tested ? "Повторить тест" : "Запустить тест"))
                        .font(.system(size: 13, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .foregroundStyle(accent)
            }
            .buttonStyle(.plain)
            .disabled(tools.isRunningDohTest || tools.isLoadingDohList || tools.isApplyingDoh)

            if tools.isRunningDohTest {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .tint(accent)
                    Text("Опрашиваю \(tools.dohServers.count) серверов параллельно: холодный запрос + 3 тёплых…")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
            }

            if let testedAt = tools.dohTestedAt {
                Text(lastRunLine(testedAt))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            if let error = tools.dohError, !error.isEmpty {
                Text(error)
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let message, !message.isEmpty {
                Text(message)
                    .font(.system(size: 10))
                    .foregroundStyle(accent)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private func lastRunLine(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "d MMM, HH:mm:ss"
        var line = "Последний замер: \(f.string(from: date))"
        if let ms = tools.dohElapsedMs { line += " · \(Int(ms.rounded())) мс" }
        return line
    }

    // MARK: - Сортировка

    private var sortPicker: some View {
        VStack(alignment: .leading, spacing: 7) {
            Picker("Сортировка", selection: $sortMode) {
                ForEach(SortMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            Text("Порядок — по \(sortMode.caption), от быстрого к медленному. Бейджи Топ-1/2/3 — лучшие по выбранному пингу.")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 2)
    }

    // MARK: - Серверы

    @ViewBuilder
    private var serversCard: some View {
        if tools.dohServers.isEmpty {
            VStack(spacing: 8) {
                if tools.isLoadingDohList || tools.isRunningDohTest {
                    ProgressView()
                    Text("Загружаю список серверов…")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else {
                    Image(systemName: "wifi.exclamationmark")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("Список серверов не загрузился")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("Проверьте связь с роутером и потяните экран вниз.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 22)
            .glassCard(corner: 18, padding: 0)
        } else {
            VStack(spacing: 0) {
                ForEach(Array(sortedServers.enumerated()), id: \.element.id) { index, server in
                    if index > 0 {
                        Divider().opacity(0.25).padding(.leading, 41)
                    }
                    serverRow(server)
                }
            }
            .glassCard(corner: 18, padding: 4)
        }
    }

    private func serverRow(_ s: DohBenchServer) -> some View {
        let isSelected = selected.contains(s.url)
        let rank = topRanks[s.id]
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 10) {
                Button {
                    toggleSelection(s)
                } label: {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(isSelected ? accent : Color.secondary.opacity(0.5))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(s.name)
                            .font(.system(size: 13.5, weight: .semibold))
                            .lineLimit(1)
                        if s.enabled == true {
                            Text("Включён")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(.green)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Color.green.opacity(0.15), in: Capsule())
                        }
                        if let rank, rank <= 3 {
                            rankBadge(rank)
                        }
                    }
                    Button {
                        copy(s.url)
                    } label: {
                        HStack(spacing: 4) {
                            Text(s.url)
                                .font(.system(size: 9.5, design: .monospaced))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Image(systemName: copiedURL == s.url ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 8.5, weight: .semibold))
                        }
                        .foregroundStyle(copiedURL == s.url ? Color.green : Color.secondary)
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 4)

                metricBlock(s)
            }

            if tested {
                if let loss = s.lossPct, loss > 0 {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 9))
                        Text("Потери \(formatLoss(loss))%\(s.error.map { " · \($0)" } ?? "")")
                            .font(.system(size: 9.5, weight: .medium))
                    }
                    .foregroundStyle(loss >= 100 ? .red : .orange)
                    .padding(.leading, 32)
                } else if let err = s.error, s.ok != true {
                    Text("Ошибка: \(err)")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.red)
                        .padding(.leading, 32)
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(isSelected ? accent.opacity(0.07) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }

    @ViewBuilder
    private func metricBlock(_ s: DohBenchServer) -> some View {
        if !tested {
            Text(s.enabled == true ? "—" : "")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        } else if let value = metric(s) {
            VStack(alignment: .trailing, spacing: 1) {
                Text("\(msText(value)) мс")
                    .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(msColor(value))
                Text(sortMode == .warm ? "тёплый" : "холодный")
                    .font(.system(size: 8.5))
                    .foregroundStyle(.tertiary)
                if let other = otherMetric(s) {
                    Text("\(sortMode == .warm ? "хол" : "тёпл") \(msText(other)) мс")
                        .font(.system(size: 8.5).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
        } else if s.ok == false {
            VStack(alignment: .trailing, spacing: 1) {
                Image(systemName: "xmark.octagon.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(.red)
                Text("нет ответа")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.red)
            }
        } else {
            Text("—")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
        }
    }

    private func rankBadge(_ rank: Int) -> some View {
        let tint: Color
        switch rank {
        case 1: tint = Color(red: 0.95, green: 0.72, blue: 0.15)
        case 2: tint = Color(white: 0.62)
        default: tint = Color(red: 0.80, green: 0.50, blue: 0.20)
        }
        return Text("Топ-\(rank)")
            .font(.system(size: 8.5, weight: .heavy))
            .foregroundStyle(tint)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(tint.opacity(0.16), in: Capsule())
    }

    // MARK: - Применить

    private var applyCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent)
                Text("Выбрано: \(selected.count) из \(tools.dohServers.count)")
                    .font(.system(size: 12.5, weight: .bold))
                Spacer(minLength: 4)
                if changedCount > 0 {
                    Text("изменений: \(changedCount)")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.orange)
                } else if !tools.dohServers.isEmpty {
                    Text("как сейчас")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }

            Button {
                Haptics.tap()
                confirmApply = true
            } label: {
                HStack(spacing: 8) {
                    if tools.isApplyingDoh {
                        ProgressView().scaleEffect(0.8).frame(width: 14, height: 14)
                        Text("Применяю…")
                    } else {
                        Image(systemName: "checkmark.shield.fill")
                        Text("Применить в OpenClash")
                    }
                }
                .font(.system(size: 13, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background((selected.isEmpty ? Color.secondary : Color.green).opacity(0.16),
                            in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .foregroundStyle(selected.isEmpty ? Color.secondary : Color.green)
            }
            .buttonStyle(.plain)
            .disabled(selected.isEmpty || tools.isApplyingDoh || tools.isRunningDohTest)

            Text("Сервер сам сохранит бэкап /etc/config/openclash в /root/oc_backups/, обновит записи dns_servers и перезапустит OpenClash в фоне (~25 с). Если OpenClash не поднимется — вернёт конфиг из бэкапа.")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }

    private var noteCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            ToolSectionHeader(title: "Что меряется", icon: "info.circle", tint: .secondary)
            Text("Холодный пинг — новое соединение через OpenClash, TLS-рукопожатие и первый DNS-запрос. Тёплый — медиана трёх запросов на уже открытом соединении. Запросы идут по RFC 8484 (HTTP/2, application/dns-message) на example.com. Потери — доля неотвеченных запросов.")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }

    // MARK: - Действия

    private func runTest() {
        Haptics.tap()
        message = nil
        Task {
            _ = await tools.runDohTest()
            if !selectionInitialized {
                selected = Set(tools.dohServers.filter { $0.enabled == true }.map { $0.url })
                selectionInitialized = true
            }
        }
    }

    private func toggleSelection(_ s: DohBenchServer) {
        Haptics.tap()
        if selected.contains(s.url) {
            selected.remove(s.url)
        } else {
            selected.insert(s.url)
        }
    }

    private func copy(_ url: String) {
        UIPasteboard.general.string = url
        Haptics.success()
        copiedURL = url
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            if copiedURL == url { copiedURL = nil }
        }
    }

    private func applySelected() {
        let urls = tools.dohServers.filter { selected.contains($0.url) }.map { $0.url }
        Task {
            let res = await tools.applyDohServers(urls)
            if let res, res.ok == true {
                if res.noop == true {
                    message = res.message ?? "Выбор уже совпадает с OpenClash"
                } else {
                    let eta = res.restartEtaS ?? 25
                    message = "Применено. OpenClash перезапускается (~\(eta) с)…"
                }
                await tools.loadDohList()
                selected = Set(tools.dohServers.filter { $0.enabled == true }.map { $0.url })
                selectionInitialized = true
            } else {
                message = res?.error ?? tools.dohError ?? "Не применилось"
            }
        }
    }

    // MARK: - Формат

    private func msText(_ value: Double) -> String {
        value < 10 ? String(format: "%.1f", value) : String(format: "%.0f", value)
    }

    private func formatLoss(_ value: Double) -> String {
        value == value.rounded() ? String(format: "%.0f", value) : String(format: "%.1f", value)
    }

    private func msColor(_ value: Double) -> Color {
        if value < 30 { return .green }
        if value < 60 { return .teal }
        if value < 120 { return .orange }
        return .red
    }
}

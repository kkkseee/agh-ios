import Charts
import SwiftUI

// MARK: - Температура за 24 часа

struct TempHistoryView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    private var accent: Color { theme.accent ?? Color(red: 0.95, green: 0.60, blue: 0.25) }

    private var maxTemp: Double {
        max(50, tools.tempPoints.compactMap { max($0.router ?? 0, $0.pc ?? 0) }.max() ?? 50)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    HStack(spacing: 8) {
                        StatTile(title: "Роутер", value: tools.tempPoints.last?.router.map { String(format: "%.1f°C", $0) } ?? "—",
                                 caption: "сейчас", tint: .orange, icon: "wifi.router")
                        StatTile(title: "ПК", value: tools.tempPoints.last?.pc.map { String(format: "%.1f°C", $0) } ?? "—",
                                 caption: "сейчас", tint: .blue, icon: "desktopcomputer")
                    }
                    chartCard
                    noteCard
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 24)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Температура за сутки")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Закрыть") { dismiss() } }
            }
            .task { await tools.loadTempHistory(sample: true) }
        }
    }

    private var chartCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "24 часа · точка каждые 5 минут",
                             icon: "thermometer.medium", tint: accent)
            if tools.tempPoints.isEmpty {
                Text("История только начинает собираться — первая точка добавлена сейчас.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                Chart {
                    ForEach(tools.tempPoints) { point in
                        if let value = point.router {
                            LineMark(x: .value("Время", point.date),
                                     y: .value("°C", value))
                                .foregroundStyle(by: .value("Датчик", "Роутер"))
                                .interpolationMethod(.catmullRom)
                        }
                    }
                    ForEach(tools.tempPoints) { point in
                        if let value = point.pc {
                            LineMark(x: .value("Время", point.date),
                                     y: .value("°C", value))
                                .foregroundStyle(by: .value("Датчик", "ПК"))
                                .interpolationMethod(.catmullRom)
                        }
                    }
                    RuleMark(y: .value("Порог", 80))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .foregroundStyle(.red.opacity(0.6))
                }
                .chartForegroundStyleScale(["Роутер": Color.orange, "ПК": Color.blue])
                .chartYScale(domain: 20...(maxTemp + 10))
                .frame(height: 200)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private var noteCard: some View {
        VStack(alignment: .leading, spacing: 5) {
            ToolSectionHeader(title: "Как считается", icon: "info.circle", tint: .secondary)
            Text("Сторож на роутере раз в 5 минут дописывает температуру SoC и ПК в кольцевой буфер на 288 точек (сутки). Файл — /tmp/temp_history.json.")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .glassCard(corner: 18, padding: 0)
    }
}

// MARK: - Бэкапы конфигов

struct BackupsView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var deleteTarget: BackupItem?

    private var accent: Color { theme.accent ?? Color(red: 0.45, green: 0.42, blue: 0.90) }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 10) {
                    actionCard
                    ForEach(tools.backups) { item in
                        row(item)
                    }
                    if tools.backups.isEmpty {
                        Text("Архивов пока нет — нажмите «Сделать бэкап».")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.top, 24)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 24)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Бэкапы конфигов")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Закрыть") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await tools.loadBackups() }
                    } label: { Image(systemName: "arrow.clockwise") }
                }
            }
            .task { await tools.loadBackups() }
            .confirmationDialog("Удалить архив \(deleteTarget?.name ?? "")?",
                                isPresented: Binding(get: { deleteTarget != nil },
                                                     set: { if !$0 { deleteTarget = nil } }),
                                titleVisibility: .visible) {
                Button("Удалить", role: .destructive) {
                    if let target = deleteTarget {
                        Task { _ = await tools.deleteBackup(target) }
                    }
                    deleteTarget = nil
                }
                Button("Отмена", role: .cancel) { deleteTarget = nil }
            }
        }
    }

    private var actionCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Соберу архив /etc/config, OpenClash (custom + FFF.yaml), AdGuard Home, firewall.user и скриптов /root. Всё остаётся на SSD роутера в папке backups.")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            HintedButton(title: "Сделать бэкап конфигов",
                         explain: "Соберёт tar.gz с настройками роутера и положит на SSD (папка backups). Ничего не перезапускается и не меняется — только чтение и запись архива.") {
                Task { await tools.createBackup() }
            } label: {
                HStack(spacing: 6) {
                    if tools.isBackingUp { ProgressView().scaleEffect(0.7) }
                    Text(tools.isBackingUp ? "Собираю…" : "Сделать бэкап сейчас")
                        .font(.system(size: 13, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .foregroundStyle(.white)
                .background(accent, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(tools.isBackingUp)
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private func row(_ item: BackupItem) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "archivebox")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .lineLimit(1)
                Text("\(ToolFormat.dayTime(item.date)) · \(item.sizeText)")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                deleteTarget = item
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 12))
                    .foregroundStyle(.red.opacity(0.75))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .glassCard(corner: 14, padding: 0)
    }
}

// MARK: - Каталог блоклистов

struct BlocklistsView: View {
    @EnvironmentObject var client: AGHClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var busy: String?
    @State private var toast: String?
    @State private var stats: SmartListStats?
    @State private var efficiency: [Int: Int] = [:]
    @State private var logSample = 0
    @State private var checkInput = ""
    @State private var checkResult: AGHDomainCheck?
    @State private var checkMiss = false
    @State private var checking = false

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    private var filters: [FilterList] { client.filtering?.filters ?? [] }

    private var rulesTotal: Int { filters.reduce(0) { $0 + $1.rules_count } }

    /// My🩷 (wewwwr/AdblockMuse) — список, с которым сравниваем дубли.
    private var myList: FilterList? {
        filters.first {
            $0.url.lowercased().contains("adblockmuse") || $0.name.contains("🩷")
        }
    }

    private var myInstalled: Bool { myList != nil }

    private var lastRefresh: String? {
        let dates = filters.compactMap { $0.last_updated }.filter { !$0.isEmpty }
        return dates.max()
    }

    /// Списки, которые почти целиком входят в My🩷: держать включёнными — тратить RAM зря.
    private static let duplicateWords = ["hagezi", "oisd", "adaway", "stevenblack", "steven black",
                                         "1hosts", "hblock", "anti-ad", "notrack", "loyalsoldier",
                                         "awavenue", "blackmatrix7"]

    /// Пресеты, которые целиком входят в My🩷: HaGeZi Ultimate покрывает Multi Pro, OISD — тот же OISD Big.
    private static let myCoveredPresets: Set<String> = ["hagezi", "oisd"]

    private func duplicatesMy(_ list: FilterList) -> Bool {
        guard myInstalled else { return false }
        let name = list.name.lowercased().replacingOccurrences(of: " ", with: "")
        return Self.duplicateWords.contains { name.contains($0.replacingOccurrences(of: " ", with: "")) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 10) {
                    header
                    checkCard
                    smartCard
                    if let result = checkResult {
                        resultCard(result)
                    } else if checkMiss {
                        Text("Нужен домен вида example.com")
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                    }
                    catalog
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 24)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Блоклисты")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Закрыть") { dismiss() } }
            }
            .overlay(alignment: .bottom) {
                if let toast {
                    Text(toast)
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .glassPill(tint: accent, active: true)
                        .padding(.bottom, 18)
                }
            }
            .task {
                await client.loadFiltering()
                if stats == nil { stats = await client.loadSmartStats() }
                let sample = await client.queryLogSample()
                logSample = sample
                efficiency = await client.filterEfficiency(limit: sample > 0 ? sample : 1000)
            }
        }
    }

    // MARK: Шапка со счётчиками и кнопкой «Обновить»

    private var header: some View {
        VStack(spacing: 9) {
            HStack(spacing: 8) {
                StatTile(title: "Списков", value: "\(filters.count)",
                         caption: "в AdGuard Home", tint: accent, icon: "list.bullet")
                StatTile(title: "Правил", value: SmartFormat.number(rulesTotal),
                         caption: "всего доменов", tint: .blue, icon: "shield.lefthalf.filled")
                HintedButton(title: "Обновить все списки",
                             explain: "AdGuard Home скачает свежие версии всех включённых списков и пересчитает правила. Занимает от секунды до минуты, интернет не прерывается.") {
                    Haptics.tap()
                    busy = "refresh"
                    Task {
                        await client.refreshFilters()
                        await client.loadFiltering()
                        toast = "Списки обновлены"
                        busy = nil
                    }
                } label: {
                    VStack(spacing: 3) {
                        if busy == "refresh" {
                            ProgressView().scaleEffect(0.7)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 15, weight: .bold))
                        }
                        Text("Обновить")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .frame(width: 62, height: 58)
                    .foregroundStyle(accent)
                    .glassPill(tint: accent)
                }
                .buttonStyle(.plain)
                .disabled(busy != nil)
            }
            HStack(spacing: 5) {
                if let myList {
                    Text("My🩷 подключён · \(SmartFormat.number(myList.rules_count)) правил")
                        .foregroundStyle(accent)
                } else {
                    Text("My🩷 не подключён")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let last = lastRefresh, let short = SmartFormat.shortDate(last) {
                    Text("обновлено \(short)")
                        .foregroundStyle(.tertiary)
                }
            }
            .font(.system(size: 9.5))
        }
        .padding(11)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    // MARK: Проверка домена

    private var checkCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "Проверить домен по всем базам", icon: "magnifyingglass", tint: accent)
            HStack(spacing: 7) {
                TextField("example.com", text: $checkInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .font(.system(size: 12, design: .monospaced))
                Button {
                    Haptics.select()
                    runCheck()
                } label: {
                    if checking {
                        ProgressView().scaleEffect(0.7)
                    } else {
                        Text("Проверить").font(.system(size: 11.5, weight: .semibold))
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .foregroundStyle(accent)
                .glassPill(tint: accent)
                .buttonStyle(.plain)
                .disabled(checking)
            }
            Text("AdGuard Home ответит, закрыт ли домен и каким правилом и списком.")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .glassCard(corner: 16, padding: 0)
    }

    private func resultCard(_ result: AGHDomainCheck) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: result.isBlocked ? "hand.raised.fill" : "checkmark.shield")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(result.isBlocked ? .red : .green)
                Text(result.domain)
                    .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                Spacer()
                Text(result.title)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(result.isBlocked ? .red : .green)
            }
            if !result.filterNames.isEmpty {
                Text("Списки: \(result.filterNames.joined(separator: ", "))")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            ForEach(result.rules.prefix(3), id: \.self) { rule in
                Text(rule)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
            if !result.isBlocked && result.rules.isEmpty {
                Text("Ни один включённый список и ни одно своё правило не закрывают этот домен.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(11)
        .glassCard(corner: 14, tint: result.isBlocked ? .red : .green, padding: 0)
    }

    // MARK: Умный доп-список

    private var smartCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "Умный доп-список (без дублей с My🩷)",
                              icon: "sparkles", tint: .purple)
            if let stats {
                Text("Собран \(stats.generatedShort) · в источниках \(SmartFormat.number(stats.totals.in_sources)) · уже в My🩷 \(SmartFormat.number(stats.totals.already_in_my)) · новых \(SmartFormat.number(stats.totals.new_rules))")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                smartRow(title: "Лёгкий — рекомендуем",
                         subtitle: "AdGuard DNS filter, AdGuard Russian, Phishing Army, телеметрия Apple/LG/Windows/Xiaomi",
                         file: stats.light, key: "light",
                         warn: nil)
                smartRow(title: "Полный — с HaGeZi TIF",
                         subtitle: "То же плюс ботнеты, C2 и вредоносы. Тяжёлый для памяти Flint 4",
                         file: stats.full, key: "full",
                         warn: "≈\(SmartFormat.bytes(stats.full?.bytes ?? 0)) и сотни мегабайт RAM — включать только осознанно")
            } else {
                HStack(spacing: 6) {
                    ProgressView().scaleEffect(0.6)
                    Text("Загружаю статистику сборки с GitHub…")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
            Text("Списки собирает скрипт в репозитории: из HaGeZi Native, AdGuard DNS/Russian, Phishing Army и TIF вычитаются всё, что уже есть в My🩷, и EXCLUSIONS из AdblockMuse.")
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .glassCard(corner: 16, tint: .purple, padding: 0)
    }

    private func smartRow(title: String, subtitle: String, file: SmartListStats.FileInfo?,
                          key: String, warn: String?) -> some View {
        let existing = file.flatMap { info in filters.first { $0.url == info.url } }
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 11.5, weight: .semibold))
                    Text(subtitle)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if let existing {
                    Text(existing.enabled ? "включён" : "выключен")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(existing.enabled ? .green : .secondary)
                }
            }
            if let file {
                HStack(spacing: 6) {
                    Text("\(SmartFormat.number(file.rules)) правил · \(SmartFormat.bytes(file.bytes))")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Spacer()
                    if let existing {
                        Button {
                            Haptics.tap()
                            busy = key
                            Task {
                                await client.refreshFilters()
                                await client.loadFiltering()
                                toast = "Обновляю списки…"
                                busy = nil
                            }
                        } label: {
                            Text(busy == key ? "…" : "Обновить")
                                .font(.system(size: 10.5, weight: .semibold))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .foregroundStyle(.blue)
                                .glassPill(tint: .blue)
                        }
                        .buttonStyle(.plain)
                        Text(existing.enabled ? "Включён" : "Выключен")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(existing.enabled ? .green : .secondary)
                    } else {
                        Button {
                            Haptics.select()
                            busy = key
                            Task {
                                _ = await client.addFilterList(name: "agh-ios — \(title)",
                                                               url: file.url)
                                await client.refreshFilters()
                                await client.loadFiltering()
                                toast = "Добавлено: \(title)"
                                busy = nil
                            }
                        } label: {
                            Text(busy == key ? "…" : "Добавить")
                                .font(.system(size: 10.5, weight: .semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .foregroundStyle(.purple)
                                .glassPill(tint: .purple)
                        }
                        .buttonStyle(.plain)
                    }
                }
                if let warn {
                    Text(warn)
                        .font(.system(size: 9))
                        .foregroundStyle(.orange)
                }
            }
        }
        .padding(.vertical, 3)
    }

    // MARK: Каталог

    private var catalog: some View {
        VStack(spacing: 10) {
            HStack {
                ToolSectionHeader(title: "Каталог блоклистов", icon: "square.grid.2x2", tint: accent)
                Spacer()
                if logSample > 0 {
                    Text("КПД по \(SmartFormat.number(logSample)) записям")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                }
            }
            ForEach(BlocklistPreset.catalog) { preset in
                card(preset)
            }
        }
    }

    private func card(_ preset: BlocklistPreset) -> some View {
        let existing = client.filterList(url: preset.url)
        let on = existing?.enabled ?? false
        let tint = color(preset.tint)
        // Даже если список ещё не добавлен, показываем, что он уже есть в My🩷.
        let knownInsideMy = myInstalled && Self.myCoveredPresets.contains(preset.id)
        let dup = knownInsideMy || (existing.map { duplicatesMy($0) } ?? false)
        let hits = existing.flatMap { efficiency[$0.id] }
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Image(systemName: preset.icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tint)
                Text(preset.title)
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                if let existing {
                    Text(SmartFormat.number(existing.rules_count))
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }
            Text(preset.note)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if existing == nil && dup {
                Text("Уже в My🩷 — добавлять не нужно")
                    .font(.system(size: 9, weight: .bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .foregroundStyle(.orange)
                    .background(Color.orange.opacity(0.14), in: Capsule())
            }
            if existing != nil {
                HStack(spacing: 5) {
                    if dup {
                        Text(on ? "Дублирует My🩷 — можно выключить" : "Уже есть в My🩷")
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .foregroundStyle(.orange)
                            .background(Color.orange.opacity(0.14), in: Capsule())
                    }
                    if let hits, hits > 0 {
                        Text("\(hits) блокировок")
                            .font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .foregroundStyle(.blue)
                            .background(Color.blue.opacity(0.12), in: Capsule())
                    }
                    Spacer()
                    if let updated = existing?.last_updated, let short = SmartFormat.shortDate(updated) {
                        Text(short)
                            .font(.system(size: 9))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            if existing == nil {
                HintedButton(title: "Добавить «\(preset.title)»",
                             explain: "Список добавится в AdGuard Home и сразу начнёт работать. Если какой-то сайт сломается — вернитесь сюда и выключите его одним касанием.") {
                    Haptics.select()
                    busy = preset.id
                    Task {
                        _ = await client.addFilterList(name: preset.title, url: preset.url)
                        busy = nil
                    }
                } label: {
                    HStack(spacing: 5) {
                        if busy == preset.id { ProgressView().scaleEffect(0.6) }
                        Text("Добавить").font(.system(size: 12, weight: .semibold))
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .foregroundStyle(tint)
                    .glassPill(tint: tint)
                }
                .buttonStyle(.plain)
            } else {
                HStack(spacing: 8) {
                    Toggle(isOn: Binding(
                        get: { on },
                        set: { value in
                            Haptics.tap()
                            busy = preset.id
                            Task {
                                _ = await client.setFilterEnabled(url: preset.url, enabled: value)
                                busy = nil
                            }
                        }
                    )) {
                        Text(on ? "Включён" : "Выключен")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .tint(tint)
                    Button {
                        Haptics.warning()
                        busy = preset.id
                        Task {
                            _ = await client.removeFilterList(url: preset.url)
                            toast = "Удалено: \(preset.title)"
                            busy = nil
                        }
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 12))
                            .foregroundStyle(.red.opacity(0.7))
                            .padding(6)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .glassCard(corner: 16, tint: on ? tint : nil, padding: 0)
    }

    private func runCheck() {
        let domain = checkInput
        checkMiss = false
        guard !domain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, domain.contains(".") else {
            checkMiss = true
            Haptics.error()
            return
        }
        checking = true
        checkResult = nil
        Task {
            checkResult = await client.checkDomain(domain)
            checking = false
            if checkResult == nil { checkMiss = true }
        }
    }

    private func color(_ name: String) -> Color {
        switch name {
        case "purple": return .purple
        case "blue": return .blue
        case "green": return .green
        case "red": return .red
        case "orange": return .orange
        case "pink": return .pink
        default: return accent
        }
    }
}

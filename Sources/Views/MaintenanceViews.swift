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
                VStack(spacing: 10) {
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

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    header
                    ForEach(BlocklistPreset.catalog) { preset in
                        card(preset)
                    }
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
            .task { await client.loadFiltering() }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            StatTile(title: "Списков", value: "\(client.filtering?.filters?.count ?? 0)",
                     caption: "в AdGuard Home", tint: accent, icon: "list.bullet")
            StatTile(title: "Правил",
                     value: "\((client.filtering?.filters ?? []).reduce(0) { $0 + $1.rules_count })",
                     caption: "всего доменов", tint: .blue, icon: "shield.lefthalf.filled")
        }
    }

    private func card(_ preset: BlocklistPreset) -> some View {
        let existing = client.filterList(url: preset.url)
        let on = existing?.enabled ?? false
        let tint = color(preset.tint)
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Image(systemName: preset.icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tint)
                Text(preset.title)
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                if let existing {
                    Text("\(existing.rules_count)")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }
            Text(preset.note)
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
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
            }
        }
        .padding(12)
        .glassCard(corner: 16, tint: on ? tint : nil, padding: 0)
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

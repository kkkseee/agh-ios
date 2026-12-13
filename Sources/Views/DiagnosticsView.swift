import SwiftUI
import UIKit

// MARK: - Диагностика и настройки

struct DiagnosticsView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var logStore = ErrorLogStore.shared

    @AppStorage("agh_button_hints") private var hints: Bool = true
    @State private var update: ToolsClient.UpdateCheck?
    @State private var checking = false
    @State private var logSearch = ""
    @State private var remoteLines: [String] = []
    @State private var loadingRemote = false
    @State private var pushedCount: Int?
    @State private var showEvents = false

    private var accent: Color { theme.accent ?? Color(red: 0.42, green: 0.52, blue: 0.86) }

    private var installed: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "—"
    }

    private var installedBuild: String {
        (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "—"
    }

    private var filteredEntries: [ErrorLogStore.Entry] {
        let q = logSearch.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return logStore.entries }
        return logStore.entries.filter {
            $0.where_.lowercased().contains(q) || $0.message.lowercased().contains(q)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    versionCard
                    settingsCard
                    eventsRow
                    appLogCard
                    routerLogCard
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 26)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Диагностика")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Закрыть") { dismiss() } }
            }
            .sheet(isPresented: $showEvents) {
                EventsTimelineView()
                    .environmentObject(tools)
                    .environmentObject(theme)
            }
        }
    }

    // MARK: Версия

    private var versionCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "Версия приложения", icon: "shippingbox", tint: accent)
            HStack(spacing: 8) {
                StatTile(title: "Установлено", value: "v\(installed)", caption: "сборка \(installedBuild)",
                         tint: accent, icon: "app.badge")
                StatTile(title: "В источнике",
                         value: update?.latest.map { "v\($0)" } ?? "—",
                         caption: update?.isNewer == true ? "есть новее" : "проверьте",
                         tint: (update?.isNewer == true) ? .orange : .green,
                         icon: "arrow.down.circle")
            }
            if let update {
                if let error = update.error {
                    Text(error).font(.system(size: 10.5)).foregroundStyle(.red)
                } else if update.isNewer {
                    Text("Доступна новая версия \(update.latest ?? "") — обновите в LiveContainer из источника.")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.orange)
                } else {
                    Text("Установлена последняя версия (v\(installed)).")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.green)
                }
            }
            HintedButton(title: "Проверить обновления",
                         explain: "Приложение прочитает apps.json из вашего источника на роутере и сравнит версию с установленной. Ничего не скачивает и не устанавливает.") {
                Task {
                    checking = true
                    update = await tools.checkUpdates()
                    checking = false
                }
            } label: {
                HStack(spacing: 6) {
                    if checking { ProgressView().scaleEffect(0.7) }
                    Text(checking ? "Проверяю…" : "Проверить обновления")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .foregroundStyle(accent)
                .glassPill(tint: accent)
            }
            .buttonStyle(.plain)
            .disabled(checking)
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private var settingsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "Поведение кнопок", icon: "hand.tap", tint: .blue)
            Toggle(isOn: $hints) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Подсказки к кнопкам").font(.system(size: 12.5, weight: .medium))
                    Text("Перед служебными действиями показывает, что именно произойдёт")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            .tint(.blue)
            Text("Опасные действия (перезагрузка, выключение, удаление) подтверждаются всегда.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .glassCard(corner: 18, tint: .blue, padding: 0)
    }

    private var eventsRow: some View {
        Button {
            Haptics.tap()
            showEvents = true
        } label: {
            HStack(spacing: 9) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Хронология событий дома").font(.system(size: 13, weight: .semibold))
                    Text("Смена узлов, гостевой Wi-Fi, паузы, бэкапы, новое устройство")
                        .font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
            .glassCard(corner: 16, tint: .orange, padding: 0)
        }
        .buttonStyle(.plain)
    }

    // MARK: Логи приложения

    private var appLogCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "Ошибки приложения (\(logStore.entries.count))",
                             icon: "exclamationmark.triangle", tint: .red)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                TextField("Поиск по ошибкам", text: $logSearch)
                    .font(.system(size: 12))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(Color.primary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))

            if filteredEntries.isEmpty {
                Text("Ошибок нет — журнал чист.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(filteredEntries.suffix(12).reversed()) { entry in
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text(entry.shortTime)
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Text(entry.where_)
                                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(.red.opacity(0.8))
                        }
                        Text(entry.message)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.primary.opacity(0.85))
                            .lineLimit(3)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 2)
                }
            }
            HStack(spacing: 8) {
                HintedButton(title: "Сохранить лог на SSD",
                             explain: "Последние ошибки приложения уйдут в .agh_logs/app_errors.log на SSD роутера — без паролей и токенов. Удобно, когда нужно разобраться со сбоем позже.") {
                    Task {
                        let written = await tools.pushErrorLog(logStore.payload)
                        logStore.markPushed(written)
                        pushedCount = written
                    }
                } label: {
                    Text("Сохранить на SSD").font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 11).padding(.vertical, 6)
                        .foregroundStyle(accent).glassPill(tint: accent)
                }
                .buttonStyle(.plain)
                Button {
                    UIPasteboard.general.string = logStore.textDump()
                    Haptics.success()
                } label: {
                    Text("Копировать").font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 11).padding(.vertical, 6)
                        .glassPill(tint: .secondary)
                }
                .buttonStyle(.plain)
                Button {
                    logStore.clear()
                    Haptics.warning()
                } label: {
                    Text("Очистить").font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 11).padding(.vertical, 6)
                        .foregroundStyle(.red).glassPill(tint: .red)
                }
                .buttonStyle(.plain)
            }
            if let pushedCount {
                Text("Отправлено строк: \(pushedCount)")
                    .font(.system(size: 10))
                    .foregroundStyle(.green)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: .red, padding: 0)
    }

    // MARK: Логи роутера

    private var routerLogCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "Ошибки CGI на роутере", icon: "server.rack", tint: .indigo)
            if loadingRemote {
                ProgressView().frame(maxWidth: .infinity)
            } else if remoteLines.isEmpty {
                Text("Пока пусто — это хороший знак.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(remoteLines.suffix(8).reversed()), id: \.self) { line in
                    Text(line)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Button {
                Task {
                    loadingRemote = true
                    remoteLines = await tools.fetchRemoteErrorLog()
                    loadingRemote = false
                }
            } label: {
                Text("Прочитать .agh_logs").font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 11).padding(.vertical, 6)
                    .foregroundStyle(.indigo).glassPill(tint: .indigo)
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .glassCard(corner: 18, tint: .indigo, padding: 0)
    }
}

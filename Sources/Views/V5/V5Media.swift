import SwiftUI

// MARK: - v5.0: вкладка «Медиа»
//
// Музыка, фильмы, файлы и загрузки живут вместе, а не внутри «Модулей».
// Мини-плеер остаётся глобальным: он висит над вкладками так же, как раньше.

struct MediaV5View: View {
    @EnvironmentObject var router: RouterClient
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @ObservedObject private var player = MediaPlayer.shared
    @ObservedObject private var navidrome = NavidromeClient.shared
    @ObservedObject private var library = MediaLibrary.shared
    /// v6.0: локальные файлы на iPhone — число видно прямо в строке.
    @ObservedObject private var localFiles = LocalFilesStore.shared

    @State private var sheet: V5Sheet?

    private var accent: Color { theme.button ?? theme.accent ?? Color(red: 0.90, green: 0.30, blue: 0.45) }

    var body: some View {
        NavigationStack {
            SmoothListHost(groups: mediaGroups)
            .auroraNavigationBackground(accent: accent)
            .navigationTitle("Медиа")
            .navigationBarTitleDisplayMode(.inline)
            .v5Sheets($sheet)
            // v6.17: три независимые загрузки — параллельно.
            .task {
                let tools = self.tools
                let navidrome = self.navidrome
                let needHome = navidrome.isConfigured && navidrome.newest.isEmpty
                // v5.1: строка «Загрузки» показывает живую скорость сразу,
                // а не после захода в qBittorrent. История графика не нужна.
                let needTraffic = tools.traffic == nil
                let needSSD = tools.ssd == nil
                await withTaskGroup(of: Void.self) { group in
                    if needHome { group.addTask { await navidrome.loadHome() } }
                    if needTraffic { group.addTask { await tools.sampleTraffic(keepHistory: false) } }
                    if needSSD { group.addTask { await tools.loadSSD() } }
                }
            }
        }
    }

    // MARK: - v6.39: «Медиа» на нативном UIKit-списке (как «Журнал»)

    private var mediaGroups: [SmoothGroup] {
        let card = SmoothCardStyle(corner: 18, padding: 4, tint: nil, horizontalInset: 14,
                                   topSpacing: 0, bottomSpacing: 10, dividerLeading: 51,
                                   showsDividers: true, rowSpacing: 0)
        var groups: [SmoothGroup] = []

        var top: [SmoothRow] = []
        top.append(mediaPadRow(id: "title", version: mediaTitleVersion) { mediaTitleRow })
        top.append(mediaPadRow(id: "desc", version: "media-desc") { mediaDescRow })
        top.append(mediaPadRow(id: "now", version: nowCardVersion) { nowCard })
        groups.append(SmoothGroup(id: "media.top", rows: top, spacing: 10, bottomSpacing: 10))

        groups.append(SmoothGroup(id: "media.lib.head",
                                  rows: [mediaPadRow(id: "header", version: "mhdr|library|\(accent)") { V5GroupHeader(title: "Библиотека", tint: accent) }],
                                  spacing: 0, bottomSpacing: 6))
        groups.append(SmoothGroup(id: "media.lib.card", rows: [
            SmoothRow(id: "music", version: "\(navidrome.isConfigured)|\(navidrome.newest.count)|\(accent)") {
                V5HubRow(icon: "music.note.house.fill", title: "Музыка",
                         subtitle: "Navidrome: новинки, альбомы, избранное",
                         value: self.navidrome.isConfigured ? "\(self.navidrome.newest.count)" : "не подключён",
                         valueTint: self.navidrome.isConfigured ? self.accent : .orange,
                         tint: .pink) {
                    self.sheet = .music
                }
            },
            SmoothRow(id: "ssd", version: self.tools.ssd?.freeGb.map { String(format: "%.0f", $0) } ?? "") {
                V5HubRow(icon: "externaldrive", title: "Файлы SSD",
                         subtitle: "Music, Movies, Cloud, backups",
                         value: self.tools.ssd?.freeGb.map { String(format: "%.0f ГБ свободно", $0) },
                         tint: .indigo) {
                    self.sheet = .files
                }
            },
            SmoothRow(id: "sharing", version: "\(self.tools.fileLinks.count)") {
                V5HubRow(icon: "person.2.badge.key", title: "Друзьям",
                         subtitle: "Ссылки на файлы и доступ к папкам SSD",
                         value: self.tools.fileLinks.isEmpty ? nil : "\(self.tools.fileLinks.count)",
                         tint: .cyan) {
                    self.sheet = .sharing
                }
            },
            SmoothRow(id: "local", version: "\(self.localFiles.items.count)") {
                V5HubRow(icon: "folder", title: "Локальные файлы (iPhone)",
                         subtitle: "Любые файлы и расширения: .conf, .yaml, .json, .log",
                         value: "\(self.localFiles.items.count)",
                         tint: .orange) {
                    self.sheet = .localFiles
                }
            },
            SmoothRow(id: "offline", version: self.offlineValue ?? "") {
                V5HubRow(icon: "arrow.down.circle", title: "Офлайн-кэш",
                         subtitle: "Сохранённое на iPhone без сети",
                         value: self.offlineValue, tint: .teal) {
                    self.sheet = .offlineCache
                }
            },
            SmoothRow(id: "musicStats", version: "musicStats") {
                V5HubRow(icon: "chart.bar.doc.horizontal", title: "Статистика прослушиваний",
                         subtitle: "Что играло чаще и дольше",
                         tint: .purple) {
                    self.sheet = .musicStats
                }
            }
        ], card: card))

        groups.append(SmoothGroup(id: "media.dl.head",
                                  rows: [mediaPadRow(id: "header", version: "mhdr|downloads|\(accent)") { V5GroupHeader(title: "Загрузки", tint: accent) }],
                                  spacing: 0, bottomSpacing: 6))
        groups.append(SmoothGroup(id: "media.dl.card", rows: [
            SmoothRow(id: "downloads", version: self.tools.traffic?.downMbps.map { String(format: "%.1f", $0) } ?? "") {
                V5HubRow(icon: "arrow.down.to.line", title: "Загрузки",
                         subtitle: "qBittorrent: скорость, лимит, очистка",
                         value: self.tools.traffic?.downMbps.map { String(format: "%.1f Мбит/с", $0) },
                         tint: .green) {
                    self.sheet = .downloads
                }
            },
            SmoothRow(id: "search", version: "media-search") {
                V5HubRow(icon: "magnifyingglass", title: "Поиск раздач",
                         subtitle: "JacRed и магниты — сразу в загрузки",
                         tint: .purple) {
                    self.sheet = .torrentSearch
                }
            },
            SmoothRow(id: "video", version: "media-video") {
                V5HubRow(icon: "arrow.down.circle.fill", title: "Скачать видео по ссылке",
                         subtitle: "YouTube, VK, Rutube → SSD Movies / Music",
                         tint: .red) {
                    self.sheet = .videoDownload
                }
            }
        ], card: card))

        groups.append(SmoothGroup(id: "media.player.head",
                                  rows: [mediaPadRow(id: "header", version: "mhdr|player|\(accent)") { V5GroupHeader(title: "Плеер", tint: accent) }],
                                  spacing: 0, bottomSpacing: 6))
        groups.append(SmoothGroup(id: "media.player.card", rows: [
            SmoothRow(id: "player", version: "\(self.player.current?.title ?? "")|\(self.player.sleepText ?? "")|\(accent)") {
                V5HubRow(icon: "play.circle", title: "Полный плеер",
                         subtitle: self.player.current?.title ?? "Очередь, таймер сна, эквалайзер",
                         value: self.player.sleepText, tint: self.accent) {
                    self.sheet = .player
                }
            },
            SmoothRow(id: "sleep", version: "media-sleep") {
                V5HubRow(icon: "moon.zzz", title: "Таймер сна",
                         subtitle: "Остановить звук через N минут",
                         tint: .indigo) {
                    self.sheet = .sleep
                }
            }
        ], card: card))

        groups.append(SmoothGroup(id: "media.footer", rows: [
            mediaPadRow(id: "footer", version: "media-footer") {
                Text("Плеер не исчезает: мини-бар остаётся над вкладками, как и раньше.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 4)
            }
        ], spacing: 0, bottomSpacing: 22))
        return groups
    }

    private func mediaPadRow<Content: View>(id: String, version: String, @ViewBuilder content: @escaping () -> Content) -> SmoothRow {
        SmoothRow(id: id, version: version) {
            content().padding(.horizontal, 14)
        }
    }

    /// v6.40: версия строки «сейчас играет» — что изменилось, то и перерисуется.
    private var nowCardVersion: String {
        guard let item = player.current else { return "now|none|\(accent)" }
        return [
            "now", item.path, item.title, "\(player.isPlaying)", player.sleepText ?? item.subtitleText,
            player.artwork == nil ? "0" : "1", "\(accent)"
        ].joined(separator: "|")
    }

    private var mediaTitleVersion: String {
        (player.current == nil ? "0" : "1") + "|\(accent.hashValue)"
    }

    private var mediaTitleRow: some View {
        HStack(spacing: 8) {
            Text("Медиа")
                .font(.system(size: 20, weight: .bold))
            Spacer(minLength: 0)
            if player.current != nil {
                Button {
                    Haptics.tap()
                    sheet = .player
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Плеер")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(accent)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var mediaDescRow: some View {
        Text("Библиотека на SSD роутера, Navidrome и загрузки — в одном месте.")
            .font(.system(size: 10.5))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Сейчас играет

    @ViewBuilder
    private var nowCard: some View {
        if let item = player.current {
            Button {
                Haptics.tap()
                sheet = .player
            } label: {
                HStack(spacing: 11) {
                    ArtworkView(image: player.artwork, tint: accent, corner: 10,
                                isVideo: item.isVideo, playing: player.isPlaying)
                        .frame(width: 48, height: 48)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(player.sleepText ?? item.subtitleText)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        MiniProgressBar(clock: player.clock, tint: accent)
                    }

                    Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 26, weight: .regular))
                        .foregroundStyle(accent)
                }
                .padding(11)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .glassCard(corner: 18, tint: accent, padding: 0)
        } else {
            HStack(spacing: 9) {
                Image(systemName: "music.note")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accent)
                Text("Ничего не играет — выбери трек в «Музыке» или фильм в «Файлах SSD».")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .glassCard(corner: 16, tint: accent, padding: 0)
        }
    }

    // MARK: - Мелочи

    private var divider: some View {
        Divider().opacity(0.28).padding(.leading, 40)
    }

    private func group<Content: View>(_ title: String,
                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            V5GroupHeader(title: title, tint: accent)
            VStack(spacing: 0) { content() }
                .glassCard(corner: 18, padding: 4)
        }
    }

    private var offlineValue: String? {
        guard library.offlineBytes > 0 else { return nil }
        return ToolFormat.bytes(Int(library.offlineBytes))
    }
}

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
            ScrollView {
                LazyVStack(spacing: 10) {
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

                    Text("Библиотека на SSD роутера, Navidrome и загрузки — в одном месте.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    nowCard

                    group("Библиотека") {
                        V5HubRow(icon: "music.note.house.fill", title: "Музыка",
                                 subtitle: "Navidrome: новинки, альбомы, избранное",
                                 value: navidrome.isConfigured ? "\(navidrome.newest.count)" : "не подключён",
                                 valueTint: navidrome.isConfigured ? accent : .orange,
                                 tint: .pink) {
                            sheet = .music
                        }
                        divider
                        V5HubRow(icon: "externaldrive", title: "Файлы SSD",
                                 subtitle: "Music, Movies, Cloud, backups",
                                 value: tools.ssd?.freeGb.map { String(format: "%.0f ГБ свободно", $0) },
                                 tint: .indigo) {
                            sheet = .files
                        }
                        divider
                        V5HubRow(icon: "person.2.badge.key", title: "Друзьям",
                                 subtitle: "Ссылки на файлы и доступ к папкам SSD",
                                 value: tools.fileLinks.isEmpty ? nil : "\(tools.fileLinks.count)",
                                 tint: .cyan) {
                            sheet = .sharing
                        }
                        divider
                        V5HubRow(icon: "folder", title: "Локальные файлы (iPhone)",
                                 subtitle: "Любые файлы и расширения: .conf, .yaml, .json, .log",
                                 value: "\(localFiles.items.count)",
                                 tint: .orange) {
                            sheet = .localFiles
                        }
                        divider
                        V5HubRow(icon: "arrow.down.circle", title: "Офлайн-кэш",
                                 subtitle: "Сохранённое на iPhone без сети",
                                 value: offlineValue, tint: .teal) {
                            sheet = .offlineCache
                        }
                        divider
                        V5HubRow(icon: "chart.bar.doc.horizontal", title: "Статистика прослушиваний",
                                 subtitle: "Что играло чаще и дольше",
                                 tint: .purple) {
                            sheet = .musicStats
                        }
                    }

                    group("Загрузки") {
                        V5HubRow(icon: "arrow.down.to.line", title: "Загрузки",
                                 subtitle: "qBittorrent: скорость, лимит, очистка",
                                 value: tools.traffic?.downMbps.map { String(format: "%.1f Мбит/с", $0) },
                                 tint: .green) {
                            sheet = .downloads
                        }
                        divider
                        V5HubRow(icon: "magnifyingglass", title: "Поиск раздач",
                                 subtitle: "JacRed и магниты — сразу в загрузки",
                                 tint: .purple) {
                            sheet = .torrentSearch
                        }
                        divider
                        V5HubRow(icon: "arrow.down.circle.fill", title: "Скачать видео по ссылке",
                                 subtitle: "YouTube, VK, Rutube → SSD Movies / Music",
                                 tint: .red) {
                            sheet = .videoDownload
                        }
                    }

                    group("Плеер") {
                        V5HubRow(icon: "play.circle", title: "Полный плеер",
                                 subtitle: player.current?.title ?? "Очередь, таймер сна, эквалайзер",
                                 value: player.sleepText, tint: accent) {
                            sheet = .player
                        }
                        divider
                        V5HubRow(icon: "moon.zzz", title: "Таймер сна",
                                 subtitle: "Остановить звук через N минут",
                                 tint: .indigo) {
                            sheet = .sleep
                        }
                    }

                    Text("Плеер не исчезает: мини-бар остаётся над вкладками, как и раньше.")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                        .padding(.top, 4)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 22)
            }
            .miniPlayerInset()
            .softTopScrollEdgeEffect()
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

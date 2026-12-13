import SwiftUI
import UIKit

/// Отдельный экран «Поиск раздач» (из шапки «Файлы SSD» и из карточки qBittorrent).
struct TorrentSearchView: View {
    var initialQuery: String = ""
    var initialCategory: String = "movie"
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    private var accent: Color { theme.accent ?? Color(red: 0.62, green: 0.44, blue: 0.98) }

    var body: some View {
        NavigationStack {
            ZStack {
                AuroraBackground(accent: accent).ignoresSafeArea()
                TorrentSearchPanel(initialQuery: initialQuery,
                                   initialCategory: initialCategory,
                                   embedded: false)
            }
            .navigationTitle("Поиск раздач")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }
    }
}

/// Мультипоиск фильмов, сериалов и музыки (FLAC / Hi-Res) с отправкой в qBittorrent
/// в один тап. Живёт и как отдельный экран, и прямо внутри «Файлов SSD».
struct TorrentSearchPanel: View {
    @EnvironmentObject var router: RouterClient
    @EnvironmentObject var theme: ThemeSettings

    var initialQuery: String = ""
    var initialCategory: String = "movie"
    var embedded: Bool = true

    @State private var query = ""
    @State private var cat = "movie"
    @State private var quality = "any"
    @State private var hits: [TorrentHit] = []
    @State private var sources: [String: String] = [:]
    @State private var searching = false
    @State private var errorText: String?
    @State private var lastQuery = ""
    @State private var progress: [String: TorrentProgress] = [:]
    @State private var adding: String?
    @State private var toast: String?
    @State private var startedAt: [String: Date] = [:]
    @State private var pollTask: Task<Void, Never>?
    @State private var didAutoSearch = false

    private var accent: Color { theme.accent ?? Color(red: 0.62, green: 0.44, blue: 0.98) }

    private let categories: [(id: String, title: String, icon: String)] = [
        ("movie", "Фильмы", "film"),
        ("tv", "Сериалы", "tv"),
        ("music", "Музыка", "music.note"),
        ("all", "Всё", "square.grid.2x2")
    ]

    private let qualities: [(id: String, title: String)] = [
        ("any", "Любое"),
        ("lossless", "Lossless"),
        ("flac", "FLAC"),
        ("hires", "24-bit Hi-Res"),
        ("4k", "4K")
    ]

    var body: some View {
        Group {
            if embedded {
                content
            } else {
                ScrollView { content }
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .onAppear {
            if query.isEmpty { query = initialQuery }
            cat = initialCategory
            if !didAutoSearch, query.trimmingCharacters(in: .whitespaces).count >= 2 {
                didAutoSearch = true
                Task { await runSearch() }
            }
        }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast)
                    .font(.system(size: 11.5, weight: .semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .glassPill(tint: accent, active: true)
                    .padding(.bottom, 18)
                    .transition(.opacity)
            }
        }
        .onDisappear { pollTask?.cancel() }
        .onChange(of: toast) { _, value in
            guard value != nil else { return }
            Task {
                try? await Task.sleep(nanoseconds: 2_200_000_000)
                if toast == value { withAnimation(.easeOut(duration: 0.2)) { toast = nil } }
            }
        }
    }

    private var content: some View {
        VStack(spacing: 9) {
                searchBar
                categoryChips
                qualityChips
                // v5.2.6: RuTracker в Safari — там вход и Cloudflare пускает,
                // а с роутера он часто закрыт. Кнопка есть всегда: и когда
                // раздачи нашлись, и когда «Ничего не нашлось».
                ruTrackerButton
                if searching {
                    HStack(spacing: 7) {
                        ProgressView().scaleEffect(0.7)
                        Text("Ищу на роутере — Knaben, APIBay…")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 4)
                }
                if let errorText {
                    Text(errorText)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                        .padding(.top, 4)
                }
                if !hits.isEmpty {
                    HStack {
                        Text("\(hits.count) раздач · по сидам")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            Haptics.tap()
                            quality = "any"
                            Task { await runSearch() }
                        } label: {
                            Text("Сбросить фильтр")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(accent)
                        }
                        .buttonStyle(.plain)
                        .opacity(quality == "any" ? 0 : 1)
                    }
                }
                if !hits.isEmpty && hits.count < 3 && !lastQuery.isEmpty && !searching {
                    Text("Мало результатов: у публичных трекеров русские названия чаще в латинице — попробуйте написать латиницей или включите VPN для RuTracker.")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 6)
                }
                ForEach(hits) { hit in
                    card(hit)
                }
                if hits.isEmpty && !searching && !lastQuery.isEmpty {
                    Text("Ничего не нашлось — попробуйте короче, латиницей или другую категорию.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.top, 10)
                }
                if let note = sourceNote {
                    HStack(alignment: .top, spacing: 4) {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.tertiary)
                        Text(note)
                            .font(.system(size: 9))
                            .foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, 6)
                }
                if !embedded { Color.clear.frame(height: 10) }
            }
        .padding(.horizontal, embedded ? 0 : 14)
        .padding(.top, embedded ? 2 : 10)
        .padding(.bottom, 26)
    }

    // MARK: Поля поиска

    private var searchBar: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            TextField("Фильм, сериал, альбом или исполнитель", text: $query)
                .font(.system(size: 12.5))
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .onSubmit { Task { await runSearch() } }
            if searching {
                ProgressView().scaleEffect(0.6)
            } else if !query.isEmpty {
                Button {
                    Haptics.tap()
                    query = ""
                    hits = []
                    lastQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
            Button {
                Haptics.select()
                Task { await runSearch() }
            } label: {
                Text("Найти")
                    .font(.system(size: 11.5, weight: .semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .foregroundStyle(accent)
                    .glassPill(tint: accent)
            }
            .buttonStyle(.plain)
            .disabled(searching || query.trimmingCharacters(in: .whitespaces).count < 2)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .glassCard(corner: 14, padding: 0)
    }

    // MARK: RuTracker в Safari

    /// Запрос для RuTracker: то, что набрано в строке поиска сейчас.
    private var ruTrackerQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var ruTrackerButton: some View {
        HStack(spacing: 8) {
            Button {
                Haptics.tap()
                openRuTracker()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "safari")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Открыть в RuTracker")
                        .font(.system(size: 11, weight: .semibold))
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 8, weight: .bold))
                        .opacity(0.75)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .foregroundStyle(accent)
                .glassPill(tint: accent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(ruTrackerQuery.isEmpty
                                ? "Открыть RuTracker в Safari"
                                : "Открыть RuTracker в Safari с запросом \(ruTrackerQuery)")
            Spacer(minLength: 4)
            Text(ruTrackerQuery.isEmpty ? "главная страница" : "поиск «\(ruTrackerQuery.prefix(18))»")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
    }

    /// Открывает RuTracker в системном Safari: там пользователь залогинен,
    /// а Cloudflare не считает запрос ботом, как запросы с роутера.
    private func openRuTracker() {
        let text = ruTrackerQuery
        let url: URL?
        if text.isEmpty {
            url = URL(string: "https://rutracker.org/forum/index.php")
        } else {
            var components = URLComponents(string: "https://rutracker.org/forum/tracker.php")
            components?.queryItems = [URLQueryItem(name: "nm", value: text)]
            url = components?.url
        }
        guard let url else { return }
        UIApplication.shared.open(url)
    }

    private var categoryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(categories, id: \.id) { item in
                    Button {
                        Haptics.select()
                        cat = item.id
                        if !lastQuery.isEmpty { Task { await runSearch() } }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: item.icon).font(.system(size: 9, weight: .bold))
                            Text(item.title).font(.system(size: 10.5, weight: .semibold))
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .foregroundStyle(cat == item.id ? accent : Color.secondary)
                        .glassPill(tint: accent, active: cat == item.id)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 1)
        }
    }

    private var qualityChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(qualities, id: \.id) { item in
                    Button {
                        Haptics.select()
                        quality = item.id
                        if !lastQuery.isEmpty { Task { await runSearch() } }
                    } label: {
                        Text(item.title)
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .foregroundStyle(quality == item.id ? .white : Color.secondary)
                            .glassPill(tint: quality == item.id ? accent : .gray,
                                       active: quality == item.id)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 1)
        }
    }

    // MARK: Карточка раздачи

    private func card(_ hit: TorrentHit) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 6) {
                Text(hit.name)
                    .font(.system(size: 12.2, weight: .medium))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 2)
                if hit.on_disk {
                    Label("Уже на диске", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.green)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.green.opacity(0.14), in: Capsule())
                        .fixedSize()
                }
            }

            if !hit.tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(hit.tags, id: \.self) { tag in
                            Text(tag)
                                .font(.system(size: 8.5, weight: .heavy))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2.5)
                                .foregroundStyle(tagTint(tag))
                                .background(tagTint(tag).opacity(0.15), in: Capsule())
                        }
                    }
                }
            }

            HStack(spacing: 9) {
                Label(hit.size_text.isEmpty ? "—" : hit.size_text, systemImage: "externaldrive")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                Label(hit.seedersText, systemImage: "arrow.up.circle.fill")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(hit.seeders > 5 ? .green : (hit.seeders > 0 ? .orange : .red))
                Label("\(hit.leechers)", systemImage: "arrow.down.circle")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 2)
                Text(sourceName(hit.source))
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.tertiary)
            }

            if let job = progress[hit.id] {
                if job.isFinished {
                    Label("Готово — уже на диске", systemImage: "checkmark.seal.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.green)
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Text("Качается \(job.percent)%")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(accent)
                            if !job.speedText.isEmpty {
                                Text("· \(job.speedText)")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(stateText(job.state))
                                .font(.system(size: 9))
                                .foregroundStyle(.tertiary)
                        }
                        ProgressView(value: max(0.01, job.progress / 100))
                            .progressViewStyle(.linear)
                            .tint(accent)
                            .frame(height: 3)
                    }
                }
            } else {
                HStack(spacing: 6) {
                    downloadButton(hit, folder: "/tmp/mountd/disk1_part1/Movies",
                                   title: "В Кино", icon: "film.fill",
                                   primary: hit.isVideo)
                    downloadButton(hit, folder: "/tmp/mountd/disk1_part1/Music",
                                   title: "В Музыку", icon: "music.note",
                                   primary: hit.isMusic)
                    Menu {
                        Button {
                            add(hit, folder: "/tmp/mountd/disk1_part1/Cloud", label: "Cloud")
                        } label: { Label("В Cloud", systemImage: "cloud") }
                        Button {
                            UIPasteboard.general.string = hit.magnet
                            Haptics.success()
                            toast = "Magnet скопирован"
                        } label: { Label("Скопировать magnet", systemImage: "link") }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 26, height: 24)
                    }
                    Spacer(minLength: 0)
                    if adding == hit.id {
                        ProgressView().scaleEffect(0.6)
                    }
                }
            }
        }
        .padding(11)
        .glassCard(corner: 14, padding: 0)
    }

    private func downloadButton(_ hit: TorrentHit, folder: String, title: String,
                                icon: String, primary: Bool) -> some View {
        Button {
            add(hit, folder: folder, label: title)
        } label: {
            Label(title, systemImage: icon)
                .font(.system(size: 10, weight: .semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .foregroundStyle(primary ? .white : accent)
                .background(primary ? accent : accent.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(adding != nil || !hit.canDownload)
        .opacity(hit.canDownload ? 1 : 0.4)
    }

    private func tagTint(_ tag: String) -> Color {
        switch tag {
        case "FLAC", "ALAC": return .yellow
        case "Hi-Res": return .purple
        case "Lossless", "DSD": return .teal
        case "4K", "HDR", "Remux", "1080p": return .blue
        case "Vinyl": return .brown
        default: return .secondary
        }
    }

    private func sourceName(_ value: String) -> String {
        switch value {
        case "knaben": return "KNABEN"
        case "apibay": return "APIBay"
        case "rutracker": return "RUTRACKER"
        case "rutor": return "RUTOR"
        default: return value.uppercased()
        }
    }

    private func stateText(_ state: String) -> String {
        switch state {
        case "downloading": return "качается"
        case "stalledDL": return "ждёт пиров"
        case "metaDL": return "метаданные"
        case "queuedDL": return "в очереди"
        case "checkingDL", "checkingUP": return "проверка"
        case "pausedDL": return "пауза"
        case "error", "missingFiles": return "ошибка"
        default: return state
        }
    }

    private var sourceNote: String? {
        var parts: [String] = []
        let good = ["knaben": "Knaben", "apibay": "APIBay"]
        let working = good.filter { sources[$0.key] == "ok" }.map { $0.value }
        if !working.isEmpty { parts.append("Источники: " + working.joined(separator: " + ")) }
        if sources["rutracker"] == "blocked" {
            parts.append("RuTracker: Cloudflare не пускает запросы с роутера (нужен VPN)")
        } else if sources["rutracker"] == "unreachable" {
            parts.append("RuTracker: нет связи")
        } else if sources["rutracker"] == "no_credentials" {
            parts.append("RuTracker: не настроен вход")
        }
        if sources["rutor"] == "needs_account" {
            parts.append("RuTor: нужен аккаунт для magnet-ссылок")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: Действия

    private func runSearch() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard text.count >= 2 else { return }
        searching = true
        errorText = nil
        lastQuery = text
        let result = await router.searchTorrents(text, cat: cat, quality: quality)
        hits = result.hits
        sources = result.sources
        errorText = result.error
        searching = false
        if hits.isEmpty && result.error == nil {
            errorText = nil
        }
    }

    private func add(_ hit: TorrentHit, folder: String, label: String) {
        guard hit.canDownload else {
            toast = "У этой раздачи нет magnet-ссылки"
            return
        }
        Haptics.select()
        adding = hit.id
        Task {
            let error = await router.addTorrent(magnet: hit.magnet, savePath: folder)
            adding = nil
            if let error {
                Haptics.error()
                toast = error
            } else {
                toast = "Добавлено: \(label.lowercased())"
                startedAt[hit.id] = Date()
                startPolling()
            }
        }
    }

    /// Пока экран открыт, раз в 4 секунды спрашиваем qBittorrent о прогрессе.
    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task {
            while !Task.isCancelled {
                let ids = Array(startedAt.keys)
                guard !ids.isEmpty else { return }
                let snapshot = await router.torrentStatus(hashes: ids)
                await MainActor.run {
                    withAnimation(.easeInOut(duration: 0.25)) { progress.merge(snapshot) { _, new in new } }
                }
                let allDone = ids.allSatisfy { snapshot[$0]?.isFinished == true }
                let tooOld = startedAt.values.allSatisfy { Date().timeIntervalSince($0) > 600 }
                if allDone || tooOld { return }
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
    }
}

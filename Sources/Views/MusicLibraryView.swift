import SwiftUI

// MARK: - Статистика прослушиваний

/// «Итоги»: сколько треков сыграно, любимые артисты и песни.
/// Считается на самом iPhone — так экран работает и без сети.
@MainActor
final class PlayStats: ObservableObject {
    static let shared = PlayStats()

    struct Snapshot: Codable {
        var total: Int = 0
        var songs: [String: Int] = [:]     // "артист|название" → прослушивания
        var artists: [String: Int] = [:]   // артист → прослушивания
        var titles: [String: String] = [:] // "артист|название" → человеческое название
        var last: [String] = []
    }

    @Published private(set) var data = Snapshot()
    private let key = "music.stats.v1"

    private init() {
        if let stored = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode(Snapshot.self, from: stored) {
            data = decoded
        }
    }

    func note(_ item: MediaItem, artist: String) {
        let name = item.title
        let who = artist.isEmpty ? "Неизвестный" : artist
        let composite = who + "|" + name
        data.total += 1
        data.songs[composite, default: 0] += 1
        data.artists[who, default: 0] += 1
        data.titles[composite] = name
        data.last.insert(composite, at: 0)
        if data.last.count > 40 { data.last.removeLast(data.last.count - 40) }
        persist()
    }

    func reset() {
        data = Snapshot()
        persist()
    }

    private func persist() {
        if let encoded = try? JSONEncoder().encode(data) {
            UserDefaults.standard.set(encoded, forKey: key)
        }
    }

    var topArtists: [(name: String, count: Int)] {
        data.artists.sorted { $0.value > $1.value }.prefix(10).map { ($0.key, $0.value) }
    }

    var topSongs: [(title: String, artist: String, count: Int)] {
        data.songs.sorted { $0.value > $1.value }.prefix(12).compactMap { entry in
            let parts = entry.key.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { return nil }
            return (String(parts[1]), String(parts[0]), entry.value)
        }
    }

    var totalPlays: Int { data.total }
    var uniqueSongs: Int { data.songs.count }
}

// MARK: - Музыка (Navidrome, в стиле Apple Music)

struct MusicLibraryView: View {
    @EnvironmentObject private var theme: ThemeSettings
    @ObservedObject private var nd = NavidromeClient.shared
    @ObservedObject private var player = MediaPlayer.shared

    enum MusicTab: String, CaseIterable, Identifiable {
        case home = "Главная"
        case tracks = "Треки"
        case artists = "Артисты"
        case albums = "Альбомы"
        case genres = "Жанры"
        case playlists = "Плейлисты"
        case starred = "Избранное"

        var id: String { rawValue }
    }

    /// Сортировка во вкладке «Треки».
    enum TrackSort: String, CaseIterable, Identifiable {
        case recent = "Добавлены недавно"
        case title = "По названию (А–Я)"
        case artist = "По артисту"
        case duration = "По длительности"

        var id: String { rawValue }

        var short: String {
            switch self {
            case .recent: return "Недавние"
            case .title: return "А–Я"
            case .artist: return "Артист"
            case .duration: return "Длительность"
            }
        }

        var icon: String {
            switch self {
            case .recent: return "clock.arrow.circlepath"
            case .title: return "textformat.abc"
            case .artist: return "person.wave.2"
            case .duration: return "timer"
            }
        }
    }

    @AppStorage("music.tab") private var tabRaw: String = MusicTab.home.rawValue
    @AppStorage("music.tracks.sort") private var trackSortRaw: String = TrackSort.recent.rawValue
    @State private var showConnect = false
    @State private var showStats = false
    @State private var query = ""
    @State private var searchSongs: [NDSong] = []
    @State private var searchAlbums: [NDAlbum] = []
    @State private var searchArtists: [NDArtist] = []
    @State private var searching = false
    @State private var openAlbum: NDAlbum?
    @State private var openArtist: NDArtist?
    @State private var openPlaylist: NDPlaylist?
    @State private var genreFilter: NDGenre?

    private var accent: Color { theme.button ?? theme.accent ?? Color(red: 0.90, green: 0.30, blue: 0.45) }
    private var tab: MusicTab { MusicTab(rawValue: tabRaw) ?? .home }
    private var trackSort: TrackSort { TrackSort(rawValue: trackSortRaw) ?? .recent }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if nd.isConfigured {
                    searchRow
                    tabRow
                    content
                } else {
                    connectPrompt
                }
            }
            // v4.1.3: сплошная непрозрачная подложка (системный цвет — 100% непрозрачный)
            // плюс аврора поверх. Без неё после закрытия вложенного плеера шторка
            // становилась полупрозрачной и сквозь неё просвечивал «Роутер» (IMG_1164).
            // 6.12: тот же слой — в нативном контейнере NavigationStack (edge-to-edge
            // под прозрачной шапкой и Liquid Glass шторкой).
            .auroraNavigationBackground(accent: accent, opacity: 0.55,
                                        base: Color(.systemGroupedBackground))
            .presentationBackground(Color(.systemGroupedBackground))
            .navigationTitle("Музыка")
            .navigationBarTitleDisplayMode(.inline)
            // v4.1.2: «Музыка» открывается шторкой поверх ContentView, поэтому общий
            // мини-плеер (он живёт в safeAreaInset у ContentView) под шторкой не виден.
            // Добавляем свою плашку внутри шторки: тап открывает NowPlayingView,
            // ✕ останавливает трек. Отступ у списков уже даёт .miniPlayerInset().
            .safeAreaInset(edge: .bottom, spacing: 0) {
                MiniPlayerBar(tabBarInset: 0)
                    .environmentObject(theme)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        Haptics.tap()
                        showStats = true
                    } label: {
                        Image(systemName: "chart.bar.xaxis")
                    }
                    .disabled(!nd.isConfigured)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Haptics.tap()
                        showConnect = true
                    } label: {
                        Image(systemName: "server.rack")
                    }
                }
            }
            .sheet(isPresented: $showConnect) { NavidromeConnectSheet() }
            .sheet(isPresented: $showStats) { MusicStatsView() }
            .sheet(item: $openAlbum) { album in
                AlbumDetailView(album: album, accent: accent)
            }
            .sheet(item: $openArtist) { artist in
                ArtistDetailView(artist: artist, accent: accent)
            }
            .sheet(item: $openPlaylist) { playlist in
                PlaylistDetailView(playlist: playlist, accent: accent)
            }
            .sheet(item: $genreFilter) { genre in
                GenreSongsView(genre: genre, accent: accent)
            }
            .task {
                guard nd.isConfigured else { return }
                await nd.loadHome()
                await nd.loadStarred()
            }
            .onChange(of: query) { _, value in
                Task { await runSearch(value) }
            }
        }
    }

    // MARK: Поиск

    private var searchRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
            TextField("Песни, альбомы, артисты", text: $query)
                .font(.system(size: 14))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !query.isEmpty {
                Button {
                    Haptics.tap()
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            if searching { ProgressView().controlSize(.mini) }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(Color.primary.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    private func runSearch(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else {
            searchSongs = []; searchAlbums = []; searchArtists = []
            searching = false
            return
        }
        searching = true
        // Небольшая пауза, чтобы не дёргать сервер на каждую букву.
        try? await Task.sleep(nanoseconds: 320_000_000)
        guard !Task.isCancelled, trimmed == query.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        let found = await nd.search(trimmed)
        searchSongs = found.songs
        searchAlbums = found.albums
        searchArtists = found.artists
        searching = false
    }

    // MARK: Вкладки

    private var tabRow: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(MusicTab.allCases) { item in
                        let active = (query.isEmpty ? tab : MusicTab.home) == item && (query.isEmpty || item == .home)
                        Button {
                            Haptics.tap()
                            query = ""
                            withAnimation(.easeInOut(duration: 0.18)) { tabRaw = item.rawValue }
                        } label: {
                            Text(item.rawValue)
                                .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .foregroundStyle(active ? accent : Color.primary.opacity(0.78))
                                .glassPill(tint: accent, active: active)
                        }
                        .buttonStyle(.plain)
                        .id(item)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 8)
            }
            .onAppear { proxy.scrollTo(tab, anchor: .center) }
            .onChange(of: tabRaw) { _, _ in
                withAnimation(.easeInOut(duration: 0.22)) { proxy.scrollTo(tab, anchor: .center) }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if !query.isEmpty {
            searchResults
        } else {
            switch tab {
            case .home: homeTab
            case .tracks: tracksTab
            case .artists: artistsTab
            case .albums: albumsTab
            case .genres: genresTab
            case .playlists: playlistsTab
            case .starred: starredTab
            }
        }
    }

    // MARK: Главная

    private var homeTab: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                if let error = nd.lastError {
                    banner(error)
                }
                if nd.loadingHome && nd.newest.isEmpty {
                    loadingRow
                }

                if !nd.recent.isEmpty {
                    shelf("Слушайте снова", albums: nd.recent)
                }
                if !nd.newest.isEmpty {
                    shelf("Новинки", albums: nd.newest)
                }
                if !nd.frequent.isEmpty {
                    shelf("Любимые альбомы", albums: nd.frequent)
                }

                statsCard

                if !nd.random.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        sectionTitle("Случайные альбомы", icon: "shuffle")
                        albumGrid(nd.random)
                    }
                }

                if nd.newest.isEmpty && !nd.loadingHome {
                    emptyHint("Пока пусто", "Проверь подключение к Navidrome — на сервере ещё нет музыки?")
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 28)
        }
        .refreshable { await nd.loadHome() }
        .miniPlayerInset()
    }

    private func shelf(_ title: String, albums: [NDAlbum]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle(title, icon: title == "Новинки" ? "sparkles" : "clock.arrow.circlepath")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(albums) { album in
                        Button {
                            Haptics.tap()
                            openAlbum = album
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                CoverImage(url: nd.coverURL(id: album.coverArt, size: 300),
                                           side: 150, corner: 12, tint: accent)
                                    .frame(width: 132, height: 132)
                                Text(album.name)
                                    .font(.system(size: 12, weight: .semibold))
                                    .lineLimit(1)
                                    .foregroundStyle(.primary)
                                Text(album.artist)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .frame(width: 132, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func albumGrid(_ albums: [NDAlbum]) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                  spacing: 14) {
            ForEach(albums) { album in
                Button {
                    Haptics.tap()
                    openAlbum = album
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        CoverImage(url: nd.coverURL(id: album.coverArt, size: 300),
                                   side: 200, corner: 12, tint: accent)
                            .aspectRatio(1.0, contentMode: ContentMode.fit)
                        Text(album.name)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                            .foregroundStyle(.primary)
                        Text(album.artist)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var statsCard: some View {
        Button {
            Haptics.tap()
            showStats = true
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(accent.opacity(0.18)).frame(width: 36, height: 36)
                    Image(systemName: "chart.bar.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(accent)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("Итоги")
                        .font(.system(size: 13, weight: .semibold))
                    Text("\(PlayStats.shared.totalPlays) прослушиваний · топ артистов и треков")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .padding(11)
            .glassCard(corner: 16, padding: 0)
        }
        .buttonStyle(.plain)
    }

    // MARK: Треки

    /// Все треки медиатеки, отсортированные выбранным способом.
    private var sortedTracks: [NDSong] {
        let songs = nd.allSongs
        switch trackSort {
        case .recent:
            return songs.sorted {
                let left = $0.created ?? .distantPast
                let right = $1.created ?? .distantPast
                if left == right { return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
                return left > right
            }
        case .title:
            return songs.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .artist:
            return songs.sorted {
                let left = $0.artist.isEmpty ? $0.album : $0.artist
                let right = $1.artist.isEmpty ? $1.album : $1.artist
                if left.localizedCaseInsensitiveCompare(right) == .orderedSame {
                    return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
                }
                return left.localizedCaseInsensitiveCompare(right) == .orderedAscending
            }
        case .duration:
            return songs.sorted { $0.duration > $1.duration }
        }
    }

    private var tracksTotalDuration: String {
        let total = nd.allSongs.reduce(0) { $0 + max(0, $1.duration) }
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        if hours > 0 { return "\(hours) ч \(minutes) мин" }
        return "\(minutes) мин"
    }

    private var tracksTab: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if let error = nd.lastError {
                        banner(error)
                    }

                    tracksHeader

                    if nd.loadingTracks && nd.allSongs.isEmpty {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(nd.tracksProgress.isEmpty ? "Загружаю треки…" : nd.tracksProgress)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 10)
                    }

                    if !nd.allSongs.isEmpty {
                        if trackSort == .title {
                            // Алфавитный список с заголовками букв: по ним
                            // правый индекс прыгает к нужному месту.
                            ForEach(trackSections) { section in
                                Text(section.letter)
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(accent)
                                    .padding(.top, 10)
                                    .padding(.leading, 2)
                                    .id("letter-\(section.letter)")
                                ForEach(section.songs) { song in
                                    songLine(song)
                                }
                            }
                        } else {
                            ForEach(sortedTracks) { song in
                                songLine(song)
                            }
                        }
                    } else if !nd.loadingTracks {
                        emptyHint("Треков нет", "Медиатека Navidrome пустая или ещё сканируется — потяни вниз, чтобы обновить.")
                    }
                }
                .padding(.leading, 14)
                // Справа оставляем полосу под алфавитный индекс, чтобы он
                // не закрывал «•••» и статус скачивания.
                .padding(.trailing, 26)
                .padding(.bottom, 28)
            }
            .refreshable { await nd.loadAllSongs(force: true) }
            .task { await nd.loadAllSongs() }
            .overlay(alignment: .trailing) {
                trackIndex(proxy)
            }
            .miniPlayerInset()
        }
    }

    /// Одна строка трека с разделителем — одинаково в алфавитном списке
    /// и в остальных сортировках.
    @ViewBuilder
    private func songLine(_ song: NDSong) -> some View {
        SongRow(song: song,
                accent: accent,
                highlight: player.current?.path == "nd:" + song.id) {
            play(sortedTracks, from: song)
        } onStar: {
            Task { await nd.setStar(songID: song.id, starred: !song.starred) }
        }
        Divider().opacity(0.22)
    }

    // MARK: Алфавитный индекс

    private struct TrackSection: Identifiable {
        let letter: String
        let songs: [NDSong]
        var id: String { letter }
    }

    /// Треки по первой букве названия: «#» — цифры, символы и всё небуквенное.
    private var trackSections: [TrackSection] {
        let songs = nd.allSongs.sorted {
            $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
        var order: [String] = []
        var buckets: [String: [NDSong]] = [:]
        for song in songs {
            let letter = Self.indexLetter(song.title)
            if buckets[letter] == nil { order.append(letter) }
            buckets[letter, default: []].append(song)
        }
        return order.map { TrackSection(letter: $0, songs: buckets[$0] ?? []) }
    }

    private static func indexLetter(_ title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "#" }
        let letter = String(first).uppercased()
        let isLetter = letter.range(of: "^[A-ZА-ЯЁ]$", options: .regularExpression) != nil
        return isLetter ? letter : "#"
    }

    /// Пока список отсортирован не по алфавиту, индекс переключает его
    /// на «По названию (А–Я)» и прыгает к выбранной букве.
    private func trackIndex(_ proxy: ScrollViewProxy) -> some View {
        VStack(spacing: 0) {
            ForEach(indexLetters, id: \.self) { letter in
                Button {
                    Haptics.select()
                    if trackSort == .title {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            proxy.scrollTo("letter-\(letter)", anchor: .top)
                        }
                    } else {
                        trackSortRaw = TrackSort.title.rawValue
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                proxy.scrollTo("letter-\(letter)", anchor: .top)
                            }
                        }
                    }
                } label: {
                    Text(letter)
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .foregroundStyle(accent.opacity(0.85))
                        .frame(width: 18, height: 12)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
        .padding(.trailing, 1)
        .opacity(nd.allSongs.isEmpty ? 0 : 1)
    }

    private var indexLetters: [String] {
        var letters = trackSections.map { $0.letter }
        if let index = letters.firstIndex(of: "#") {
            letters.remove(at: index)
            letters.insert("#", at: 0)
        }
        return letters
    }

    private var tracksHeader: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Text(nd.allSongs.isEmpty ? "— треков" : "\(nd.allSongs.count) треков")
                    .font(.system(size: 12, weight: .semibold))
                Text("·")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Text(tracksTotalDuration)
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Menu {
                    ForEach(TrackSort.allCases) { option in
                        Button {
                            Haptics.tap()
                            trackSortRaw = option.rawValue
                        } label: {
                            Label(option.rawValue,
                                  systemImage: trackSort == option ? "checkmark" : option.icon)
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: trackSort.icon)
                            .font(.system(size: 10, weight: .bold))
                        Text(trackSort.short)
                            .font(.system(size: 11, weight: .semibold))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .foregroundStyle(accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .glassPill(tint: accent, active: false)
                }
            }

            // Две крупные стеклянные пилюли, как в Apple Music: играть всё
            // и перемешать всё. Акцент — в цвете темы.
            HStack(spacing: 10) {
                Button {
                    Haptics.select()
                    playAllTracks(shuffled: false)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 15, weight: .bold))
                        Text("Играть")
                            .font(.system(size: 16, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .foregroundStyle(.white)
                    .background {
                        Capsule().fill(accent.opacity(0.88))
                    }
                    .glassPill(tint: accent, active: true)
                    .shadow(color: accent.opacity(0.35), radius: 12, y: 4)
                }
                .buttonStyle(.plain)
                .disabled(nd.allSongs.isEmpty)

                Button {
                    Haptics.select()
                    playAllTracks(shuffled: true)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "shuffle")
                            .font(.system(size: 15, weight: .bold))
                        Text("Перемешать")
                            .font(.system(size: 16, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .foregroundStyle(accent)
                    .background {
                        Capsule().fill(accent.opacity(0.12))
                    }
                    .glassPill(tint: accent, active: false)
                    .shadow(color: .black.opacity(0.06), radius: 10, y: 3)
                }
                .buttonStyle(.plain)
                .disabled(nd.allSongs.isEmpty)
            }
        }
        .padding(.bottom, 2)
    }

    /// Запуск всей отсортированной ленты: в очередь идёт ровно тот порядок, что на экране.
    private func playAllTracks(shuffled: Bool) {
        var songs = sortedTracks
        guard !songs.isEmpty else { return }
        if shuffled { songs.shuffle() }
        guard let first = songs.first else { return }
        player.play(items: songs.map { $0.mediaItem }, startingAt: first.mediaItem)
    }

    // MARK: Артисты

    private var artistsTab: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if nd.artists.isEmpty {
                    emptyHint("Артистов нет", "Медиатека ещё не просканирована или пустая.")
                }
                ForEach(nd.artists) { artist in
                    Button {
                        Haptics.tap()
                        openArtist = artist
                    } label: {
                        HStack(spacing: 10) {
                            CoverImage(url: nd.coverURL(id: artist.coverArt, size: 160),
                                       side: 88, corner: 22, tint: accent)
                                .frame(width: 44, height: 44)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(artist.name)
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .lineLimit(1)
                                Text("\(artist.albumCount) альбомов")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 7)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider().opacity(0.25)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 28)
        }
        .refreshable { await nd.loadArtists() }
        .task { if nd.artists.isEmpty { await nd.loadArtists() } }
        .miniPlayerInset()
    }

    // MARK: Альбомы

    private var albumsTab: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                      spacing: 14) {
                ForEach(nd.albums) { album in
                    Button {
                        Haptics.tap()
                        openAlbum = album
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            CoverImage(url: nd.coverURL(id: album.coverArt, size: 300),
                                       side: 200, corner: 12, tint: accent)
                                .aspectRatio(1.0, contentMode: ContentMode.fit)
                            Text(album.name)
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                                .foregroundStyle(.primary)
                            Text(album.artist)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 28)
            if nd.loadingAlbums {
                ProgressView().padding(.bottom, 20)
            }
        }
        .refreshable { await nd.loadAlbums() }
        .task { if nd.albums.isEmpty { await nd.loadAlbums() } }
        .miniPlayerInset()
    }

    // MARK: Жанры

    private var genresTab: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                if nd.genres.isEmpty {
                    emptyHint("Жанров нет", "В тегах треков на SSD не заполнен жанр — Navidrome не может сгруппировать музыку.")
                }
                ForEach(nd.genres) { genre in
                    Button {
                        Haptics.tap()
                        genreFilter = genre
                    } label: {
                        HStack(spacing: 10) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(accent.opacity(0.16))
                                    .frame(width: 40, height: 40)
                                Image(systemName: "guitars.fill")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(accent)
                            }
                            VStack(alignment: .leading, spacing: 1) {
                                Text(genre.name)
                                    .font(.system(size: 13.5, weight: .semibold))
                                Text("\(genre.songCount) треков · \(genre.albumCount) альбомов")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .background(Color.primary.opacity(0.05),
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 28)
        }
        .refreshable { await nd.loadGenres() }
        .task { if nd.genres.isEmpty { await nd.loadGenres() } }
        .miniPlayerInset()
    }

    // MARK: Плейлисты

    private var playlistsTab: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                if nd.playlists.isEmpty {
                    emptyHint("Плейлистов нет", "Плейлисты, созданные в Navidrome или другом клиенте, появятся здесь автоматически.")
                }
                ForEach(nd.playlists) { playlist in
                    Button {
                        Haptics.tap()
                        openPlaylist = playlist
                    } label: {
                        HStack(spacing: 10) {
                            CoverImage(url: nd.coverURL(id: playlist.coverArt, size: 160),
                                       side: 80, corner: 10, tint: accent)
                                .frame(width: 40, height: 40)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(playlist.name)
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .lineLimit(1)
                                Text("\(playlist.songCount) треков")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .background(Color.primary.opacity(0.05),
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 28)
        }
        .refreshable { await nd.loadPlaylists() }
        .task { if nd.playlists.isEmpty { await nd.loadPlaylists() } }
        .miniPlayerInset()
    }

    // MARK: Избранное

    private var starredTab: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if !nd.starred.isEmpty {
                    Button {
                        Haptics.select()
                        play(nd.starred, from: nil)
                    } label: {
                        Label("Слушать всё", systemImage: "play.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .foregroundStyle(.white)
                            .background(accent, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 10)
                }
                if nd.starred.isEmpty {
                    emptyHint("В избранном пусто", "Звёздочка на треке или в плеере отправит его в избранное Navidrome и в этот список.")
                }
                ForEach(nd.starred) { song in
                    SongRow(song: song, accent: accent, highlight: player.current?.path == "nd:" + song.id) {
                        play(nd.starred, from: song)
                    } onStar: {
                        Task { await nd.setStar(songID: song.id, starred: false) }
                    }
                    Divider().opacity(0.22)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 28)
        }
        .refreshable { await nd.loadStarred() }
        .task { await nd.loadStarred() }
        .miniPlayerInset()
    }

    // MARK: Поиск — результаты

    private var searchResults: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                if searchSongs.isEmpty && searchAlbums.isEmpty && searchArtists.isEmpty && !searching {
                    emptyHint("Ничего не нашлось", "Попробуй другое название или имя артиста.")
                }
                if !searchArtists.isEmpty {
                    sectionTitle("Артисты", icon: "person.wave.2")
                    ForEach(searchArtists) { artist in
                        Button {
                            Haptics.tap()
                            openArtist = artist
                        } label: {
                            Text(artist.name)
                                .font(.system(size: 13.5, weight: .semibold))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 8)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                if !searchAlbums.isEmpty {
                    sectionTitle("Альбомы", icon: "square.stack")
                    ForEach(searchAlbums) { album in
                        Button {
                            Haptics.tap()
                            openAlbum = album
                        } label: {
                            HStack(spacing: 9) {
                                CoverImage(url: nd.coverURL(id: album.coverArt, size: 160),
                                           side: 80, corner: 8, tint: accent)
                                    .frame(width: 40, height: 40)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(album.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                    Text(album.artist).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                if !searchSongs.isEmpty {
                    sectionTitle("Песни", icon: "music.note")
                    ForEach(searchSongs) { song in
                        SongRow(song: song, accent: accent, highlight: player.current?.path == "nd:" + song.id) {
                            play(searchSongs, from: song)
                        } onStar: {
                            Task { await nd.setStar(songID: song.id, starred: !song.starred) }
                        }
                        Divider().opacity(0.22)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 28)
        }
        .miniPlayerInset()
    }

    // MARK: Мелкие части

    private func sectionTitle(_ text: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(accent)
            Text(text)
                .font(.system(size: 14, weight: .bold))
            Spacer(minLength: 0)
        }
    }

    private var loadingRow: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Загружаю медиатеку…")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func emptyHint(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 13.5, weight: .semibold))
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .glassCard(corner: 15, padding: 0)
        .padding(.top, 6)
    }

    private func banner(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
            Text(text).font(.system(size: 11.5))
            Spacer(minLength: 0)
        }
        .foregroundStyle(.orange)
        .padding(10)
        .glassCard(corner: 13, tint: .orange, padding: 0)
    }

    private var connectPrompt: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: "music.note.house.fill")
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(accent)
                    Text("Музыка с Navidrome")
                        .font(.system(size: 20, weight: .bold))
                    Text("Витрина как в Apple Music: новинки, артисты, альбомы, жанры, плейлисты и избранное прямо из твоей медиатеки на Flint 4.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 18)

                VStack(alignment: .leading, spacing: 6) {
                    bullet("Поток без пережатия: FLAC и Hi-Res играют как есть")
                    bullet("Лайки и прослушивания синхронизируются с Navidrome")
                    bullet("Скачивание альбома целиком — слушать без Wi-Fi")
                }

                Button {
                    Haptics.select()
                    showConnect = true
                } label: {
                    Text("Подключить Navidrome")
                        .font(.system(size: 14, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .foregroundStyle(.white)
                        .background(accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                Text("Адрес по умолчанию — http://192.168.8.1:4533. Логин и пароль хранятся только в Keychain на iPhone.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 30)
        }
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(accent)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Запуск

    private func play(_ songs: [NDSong], from song: NDSong?) {
        let items = songs.map { $0.mediaItem }
        guard !items.isEmpty else { return }
        let start = song.flatMap { s in items.first { $0.path == "nd:" + s.id } } ?? items.first
        if let start {
            player.play(items: items, startingAt: start)
        }
    }
}

// MARK: - Строка трека

struct SongRow: View {
    let song: NDSong
    let accent: Color
    var highlight = false
    let onPlay: () -> Void
    let onStar: () -> Void

    @ObservedObject private var library = MediaLibrary.shared
    @ObservedObject private var player = MediaPlayer.shared

    private var url: URL? { NavidromeClient.shared.coverURL(id: song.coverArt, size: 160) }
    private var item: MediaItem { song.mediaItem }
    private var saved: Bool { library.isOffline(item) }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onPlay) {
                HStack(spacing: 10) {
                    ZStack {
                        CoverImage(url: url, side: 90, corner: 8, tint: accent)
                            .frame(width: 46, height: 46)
                        if highlight {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.black.opacity(0.35))
                                .frame(width: 46, height: 46)
                            Image(systemName: "waveform")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title)
                            .font(.system(size: 13.5, weight: highlight ? .bold : .semibold))
                            .foregroundStyle(highlight ? accent : Color.primary)
                            .lineLimit(1)
                        Text(song.artist.isEmpty ? song.album : song.artist)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 6)

                    if !song.qualityText.isEmpty {
                        Text(song.qualityText)
                            .font(.system(size: 8.5, weight: .bold, design: .rounded))
                            .foregroundStyle(accent.opacity(0.95))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    // Статус строки: скачан на iPhone или играет из сети.
                    Image(systemName: saved ? "arrow.down.circle.fill" : "icloud")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(saved ? accent : Color.secondary.opacity(0.55))
                        .frame(width: 18)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Всё остальное — в «•••», как в Apple Music: избранное, очередь,
            // следующая песня и скачивание на iPhone.
            Menu {
                Button {
                    onStar()
                } label: {
                    Label(song.starred ? "Убрать из избранного" : "В избранное",
                          systemImage: song.starred ? "star.slash" : "star")
                }
                Button {
                    Haptics.select()
                    player.playNext(item)
                } label: {
                    Label("Играть следующим", systemImage: "text.line.first.and.arrowtriangle.forward")
                }
                Button {
                    Haptics.select()
                    player.addToQueue([item])
                } label: { Label("Добавить в очередь", systemImage: "text.badge.plus") }
                Divider()
                if saved {
                    Button(role: .destructive) {
                        library.removeOffline(item)
                    } label: { Label("Удалить с iPhone", systemImage: "trash") }
                } else {
                    Button {
                        library.saveOffline([item])
                    } label: { Label("Скачать на iPhone", systemImage: "arrow.down.circle") }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.secondary.opacity(0.8))
                    .frame(width: 28, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 5)
    }

    static func clock(_ seconds: Int) -> String {
        let m = seconds / 60
        let s = seconds % 60
        return String(format: "%d:%02d", m, s)
    }
}

// MARK: - Альбом

struct AlbumDetailView: View {
    let album: NDAlbum
    let accent: Color

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var nd = NavidromeClient.shared
    @ObservedObject private var player = MediaPlayer.shared
    @ObservedObject private var library = MediaLibrary.shared

    @State private var songs: [NDSong] = []
    @State private var loading = true
    @State private var downloading = false

    private var savedCount: Int {
        songs.filter { library.isOffline($0.mediaItem) }.count
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top, spacing: 12) {
                        CoverImage(url: nd.coverURL(id: album.coverArt, size: 600),
                                   side: 300, corner: 14, tint: accent)
                            .frame(width: 128, height: 128)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(album.name)
                                .font(.system(size: 17, weight: .bold))
                                .fixedSize(horizontal: false, vertical: true)
                            Text(album.artist)
                                .font(.system(size: 12.5))
                                .foregroundStyle(accent)
                            Text(album.subtitle)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 2)
                            HStack(spacing: 6) {
                                chip("FLAC", accent)
                                chip("Lossless", .secondary)
                            }
                        }
                        Spacer(minLength: 0)
                    }

                    HStack(spacing: 8) {
                        Button {
                            Haptics.select()
                            playAll()
                        } label: {
                            Label("Слушать", systemImage: "play.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .foregroundStyle(.white)
                                .background(accent, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(songs.isEmpty)

                        Button {
                            Haptics.select()
                            Task { await downloadAll() }
                        } label: {
                            HStack(spacing: 5) {
                                if downloading {
                                    ProgressView().controlSize(.mini).tint(.primary)
                                } else {
                                    Image(systemName: savedCount == songs.count && !songs.isEmpty ? "checkmark.circle.fill" : "arrow.down.circle")
                                }
                                Text(downloading ? "Качаю…" : (savedCount > 0 ? "\(savedCount)/\(songs.count)" : "Скачать"))
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .foregroundStyle(accent)
                            .glassPill(tint: accent, active: false)
                        }
                        .buttonStyle(.plain)
                        .disabled(downloading || songs.isEmpty)

                        Button {
                            Haptics.tap()
                            Task {
                                await player.playRadio(from: songs.first?.mediaItem)
                                dismiss()
                            }
                        } label: {
                            Image(systemName: "dot.radiowaves.left.and.right")
                                .font(.system(size: 14, weight: .semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .foregroundStyle(accent)
                                .glassPill(tint: accent, active: false)
                        }
                        .buttonStyle(.plain)
                        .disabled(songs.isEmpty)
                    }

                    if loading {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Загружаю треки…").font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 10)
                    } else {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(songs.enumerated()), id: \.element.id) { pair in
                                SongRow(song: pair.element,
                                        accent: accent,
                                        highlight: player.current?.path == "nd:" + pair.element.id) {
                                    playAll(startingAt: pair.element)
                                } onStar: {
                                    Task { await nd.setStar(songID: pair.element.id, starred: !pair.element.starred) }
                                }
                                Divider().opacity(0.22)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 30)
            }
            .auroraNavigationBackground(accent: accent, opacity: 0.5)
            .navigationTitle(album.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .task {
                if let loaded = await nd.album(id: album.id) {
                    songs = loaded.songs ?? []
                } else {
                    songs = album.songs ?? []
                }
                loading = false
            }
        }
        .miniPlayerInset()
    }

    private func chip(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .bold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: Capsule())
    }

    private func playAll(startingAt song: NDSong? = nil) {
        let items = songs.map { $0.mediaItem }
        guard !items.isEmpty else { return }
        let start = song.flatMap { s in items.first { $0.path == "nd:" + s.id } } ?? items.first
        if let start { player.play(items: items, startingAt: start) }
    }

    private func downloadAll() async {
        guard !songs.isEmpty, !downloading else { return }
        downloading = true
        defer { downloading = false }
        MediaLibrary.shared.saveOffline(songs.map { $0.mediaItem })
        // Ждём, пока очередь скачивания опустеет (прогресс виден в строке).
        while !MediaLibrary.shared.saving.isEmpty {
            try? await Task.sleep(nanoseconds: 600_000_000)
        }
    }
}

// MARK: - Артист

struct ArtistDetailView: View {
    let artist: NDArtist
    let accent: Color

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var nd = NavidromeClient.shared
    @State private var albums: [NDAlbum] = []
    @State private var loading = true
    @State private var openAlbum: NDAlbum?

    var body: some View {
        NavigationStack {
            ScrollView {
                if loading {
                    ProgressView().padding(.top, 40)
                } else if albums.isEmpty {
                    Text("Альбомы не загрузились")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(.top, 40)
                } else {
                    albumGrid.padding(16)
                }
            }
            .auroraNavigationBackground(accent: accent, opacity: 0.5)
            .navigationTitle(artist.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Закрыть") { dismiss() } }
            }
            .sheet(item: $openAlbum) { album in
                AlbumDetailView(album: album, accent: accent)
            }
            .task {
                albums = await nd.artistAlbums(artistID: artist.id)
                loading = false
            }
        }
        .miniPlayerInset()
    }

    private var albumGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                  spacing: 14) {
            ForEach(albums) { album in
                albumCell(album)
            }
        }
    }

    private func albumCell(_ album: NDAlbum) -> some View {
        Button {
            Haptics.tap()
            openAlbum = album
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                CoverImage(url: nd.coverURL(id: album.coverArt, size: 300),
                           side: 200, corner: 12, tint: accent)
                    .aspectRatio(1.0, contentMode: ContentMode.fit)
                Text(album.name)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Text(album.subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Плейлист

struct PlaylistDetailView: View {
    let playlist: NDPlaylist
    let accent: Color

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var nd = NavidromeClient.shared
    @ObservedObject private var player = MediaPlayer.shared
    @State private var songs: [NDSong] = []
    @State private var loading = true

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Button {
                        Haptics.select()
                        play(from: nil)
                    } label: {
                        Label("Слушать всё", systemImage: "play.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .foregroundStyle(.white)
                            .background(accent, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(songs.isEmpty)

                    if loading {
                        ProgressView().padding(.top, 30)
                    }
                    LazyVStack(spacing: 0) {
                        ForEach(songs) { song in
                            SongRow(song: song, accent: accent,
                                    highlight: player.current?.path == "nd:" + song.id) {
                                play(from: song)
                            } onStar: {
                                Task { await nd.setStar(songID: song.id, starred: !song.starred) }
                            }
                            Divider().opacity(0.22)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 28)
            }
            .auroraNavigationBackground(accent: accent, opacity: 0.5)
            .navigationTitle(playlist.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Закрыть") { dismiss() } }
            }
            .task {
                songs = await nd.playlistSongs(id: playlist.id)
                loading = false
            }
        }
        .miniPlayerInset()
    }

    private func play(from song: NDSong?) {
        let items = songs.map { $0.mediaItem }
        guard !items.isEmpty else { return }
        let start = song.flatMap { s in items.first { $0.path == "nd:" + s.id } } ?? items.first
        if let start { player.play(items: items, startingAt: start) }
    }
}

// MARK: - Треки жанра

struct GenreSongsView: View {
    let genre: NDGenre
    let accent: Color

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var nd = NavidromeClient.shared
    @ObservedObject private var player = MediaPlayer.shared
    @State private var songs: [NDSong] = []
    @State private var loading = true

    var body: some View {
        NavigationStack {
            ScrollView {
                if loading {
                    ProgressView().padding(.top, 40)
                } else if songs.isEmpty {
                    Text("В этом жанре нет треков").foregroundStyle(.secondary).padding(.top, 40)
                }
                LazyVStack(spacing: 0) {
                    ForEach(songs) { song in
                        SongRow(song: song, accent: accent,
                                highlight: player.current?.path == "nd:" + song.id) {
                            let items = songs.map { $0.mediaItem }
                            if let start = items.first(where: { $0.path == "nd:" + song.id }) {
                                player.play(items: items, startingAt: start)
                            }
                        } onStar: {
                            Task { await nd.setStar(songID: song.id, starred: !song.starred) }
                        }
                        Divider().opacity(0.22)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 28)
            }
            .auroraNavigationBackground(accent: accent, opacity: 0.5)
            .navigationTitle(genre.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Закрыть") { dismiss() } }
            }
            .task {
                songs = await nd.songs(genre: genre.name)
                loading = false
            }
        }
        .miniPlayerInset()
    }
}

// MARK: - Итоги

struct MusicStatsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var theme: ThemeSettings
    @StateObject private var stats = PlayStats.shared

    private var accent: Color { theme.button ?? theme.accent ?? Color(red: 0.90, green: 0.30, blue: 0.45) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 10) {
                        statTile("\(stats.totalPlays)", "прослушиваний")
                        statTile("\(stats.uniqueSongs)", "уникальных треков")
                        statTile("\(stats.topArtists.count)", "артистов в топе")
                    }

                    if stats.topArtists.isEmpty {
                        Text("Пока нет статистики — включи любой трек, и он появится здесь.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .padding(.top, 6)
                    } else {
                        section("Топ артистов", icon: "person.2.fill")
                        ForEach(Array(stats.topArtists.enumerated()), id: \.offset) { pair in
                            HStack(spacing: 9) {
                                Text("\(pair.offset + 1)")
                                    .font(.system(size: 12, weight: .bold, design: .rounded))
                                    .foregroundStyle(accent)
                                    .frame(width: 18, alignment: .leading)
                                Text(pair.element.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                Spacer(minLength: 4)
                                Text("\(pair.element.count)")
                                    .font(.system(size: 11, design: .rounded).monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                        }

                        section("Топ треков", icon: "music.note.list")
                        ForEach(Array(stats.topSongs.enumerated()), id: \.offset) { pair in
                            HStack(spacing: 9) {
                                Text("\(pair.offset + 1)")
                                    .font(.system(size: 12, weight: .bold, design: .rounded))
                                    .foregroundStyle(accent)
                                    .frame(width: 18, alignment: .leading)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(pair.element.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                    Text(pair.element.artist).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                Text("\(pair.element.count)")
                                    .font(.system(size: 11, design: .rounded).monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                        }

                        Button(role: .destructive) {
                            Haptics.warning()
                            stats.reset()
                        } label: {
                            Text("Сбросить статистику")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .padding(.top, 8)
                    }
                }
                .padding(16)
            }
            .auroraNavigationBackground(accent: accent, opacity: 0.5)
            .navigationTitle("Итоги")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Закрыть") { dismiss() } }
            }
        }
    }

    private func statTile(_ value: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundStyle(accent)
            Text(caption)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
        .glassCard(corner: 13, padding: 0)
    }

    private func section(_ text: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 12, weight: .bold)).foregroundStyle(accent)
            Text(text).font(.system(size: 14, weight: .bold))
            Spacer(minLength: 0)
        }
        .padding(.top, 4)
    }
}

// MARK: - Подключение к Navidrome

struct NavidromeConnectSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var theme: ThemeSettings
    @ObservedObject private var nd = NavidromeClient.shared

    @State private var server = ""
    @State private var username = ""
    @State private var password = ""
    @State private var checking = false
    @State private var errorText: String?
    @State private var showPassword = false

    private var accent: Color { theme.button ?? theme.accent ?? Color(red: 0.90, green: 0.30, blue: 0.45) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 9) {
                        Image(systemName: "server.rack")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(accent)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Navidrome на Flint 4")
                                .font(.system(size: 15, weight: .semibold))
                            Text("Subsonic API · порт 4533")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                    }

                    field("Адрес сервера", text: $server, placeholder: "http://192.168.8.1:4533")
                    field("Логин Navidrome", text: $username, placeholder: "имя пользователя")

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Пароль Navidrome")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            Group {
                                if showPassword {
                                    TextField("пароль", text: $password)
                                } else {
                                    SecureField("пароль", text: $password)
                                }
                            }
                            .font(.system(size: 13, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            Button {
                                showPassword.toggle()
                                Haptics.tap()
                            } label: {
                                Image(systemName: showPassword ? "eye.slash" : "eye")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 30, height: 30)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 9)
                        .background(Color.primary.opacity(0.07),
                                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.16), lineWidth: 1))
                    }

                    if let errorText {
                        Text(errorText)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Button {
                        Haptics.select()
                        Task { await connect() }
                    } label: {
                        HStack(spacing: 6) {
                            if checking { ProgressView().controlSize(.small).tint(.white) }
                            Text(checking ? "Проверяю…" : "Подключить")
                                .font(.system(size: 16, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .foregroundStyle(.white)
                        .background(accent.opacity(canConnect ? 1 : 0.4),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(!canConnect || checking)

                    if nd.isConfigured {
                        Button(role: .destructive) {
                            Haptics.warning()
                            nd.forget()
                            password = ""
                            username = ""
                            dismiss()
                        } label: {
                            Text("Отключить Navidrome")
                                .font(.system(size: 13, weight: .semibold))
                        }
                    }

                    Text("Пароль нигде не сохраняется открытым текстом: он лежит в Keychain, а запросы подписываются токеном md5(пароль + соль).")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
            }
            .auroraNavigationBackground(accent: accent, opacity: 0.5)
            .navigationTitle("Подключение")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Закрыть") { dismiss() } }
            }
            .onAppear {
                server = nd.server
                username = nd.username
            }
        }
    }

    private var canConnect: Bool {
        !server.trimmingCharacters(in: .whitespaces).isEmpty
            && !username.trimmingCharacters(in: .whitespaces).isEmpty
            && !password.isEmpty
    }

    private func connect() async {
        checking = true
        errorText = nil
        let error = await nd.connect(server: server, username: username, password: password)
        checking = false
        if let error {
            errorText = error
            Haptics.warning()
        } else {
            Haptics.success()
            await nd.loadHome()
            await nd.loadStarred()
            dismiss()
        }
    }

    private func field(_ title: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
            TextField(placeholder, text: text)
                .font(.system(size: 13))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(title.contains("Адрес") ? .URL : .default)
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .background(Color.primary.opacity(0.07),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.16), lineWidth: 1))
        }
    }
}

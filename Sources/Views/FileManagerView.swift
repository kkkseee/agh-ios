import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import UIKit

// MARK: - Системный лист «Поделиться»

struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// MARK: - Фильтр медиа

enum MediaFilter: String, CaseIterable, Identifiable {
    case all, music, video

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "Все"
        case .music: return "Музыка"
        case .video: return "Видео"
        }
    }

    var icon: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .music: return "music.note"
        case .video: return "film"
        }
    }

    func matches(_ entry: FileEntry) -> Bool {
        if entry.dir { return true }
        switch self {
        case .all: return true
        case .music: return MediaKind.isAudio(entry.ext)
        case .video: return MediaKind.isVideo(entry.ext)
        }
    }
}

// MARK: - Файловый менеджер SSD

struct FileManagerView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @ObservedObject private var player = MediaPlayer.shared
    @ObservedObject private var library = MediaLibrary.shared

    @State private var path = ""
    @State private var showImporter = false
    @State private var photoItem: PhotosPickerItem?
    @State private var renameTarget: FileEntry?
    @State private var renameText = ""
    @State private var deleteTarget: FileEntry?
    @State private var showNewFolder = false
    @State private var folderName = ""
    @State private var shareItem: FileEntry?

    // v3.3
    @State private var filter: MediaFilter = .all
    @State private var searchText = ""
    @State private var searchResults: [FileEntry] = []
    @State private var searching = false
    @State private var searchTruncated = false
    @State private var searchTask: Task<Void, Never>?
    @State private var showOffline = false
    @State private var videoPlaying = false
    @State private var externalItem: MediaItem?
    @State private var resumeItem: MediaItem?
    @State private var toast: String?

    private var accent: Color { theme.accent ?? Color(red: 0.35, green: 0.68, blue: 0.50) }
    private var mediaTint: Color { Color(red: 0.20, green: 0.66, blue: 0.72) }

    /// Треки текущей папки: включил один — играет вся папка по порядку.
    private var audioQueue: [MediaItem] {
        (tools.files?.entries ?? [])
            .filter { !$0.dir && MediaKind.isAudio($0.ext) }
            .map { $0.media }
    }

    /// Видео текущей папки — для «следующей серии» (включая MKV/AVI через VLCKit).
    private var videoQueue: [MediaItem] {
        (tools.files?.entries ?? [])
            .filter { !$0.dir && MediaKind.isVideo($0.ext) }
            .map { $0.media }
    }

    private var entries: [FileEntry] {
        (tools.files?.entries ?? []).filter { filter.matches($0) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 8) {
                    spaceCard
                    searchBar
                    filterChips
                    if isSearching {
                        searchSection
                    } else {
                        if !library.favorites.isEmpty || !library.recent.isEmpty {
                            quickSection
                        }
                        crumbs
                        if !audioQueue.isEmpty {
                            playFolderCard
                        }
                        fileList
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 28)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .safeAreaInset(edge: .bottom, spacing: 0) {
                MiniPlayerBar()
                    .environmentObject(theme)
            }
            .navigationTitle(isSearching ? "Поиск по SSD" : titleForPath)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        Haptics.tap()
                        showOffline = true
                    } label: {
                        Image(systemName: library.offlineItems().isEmpty
                              ? "arrow.down.circle" : "arrow.down.circle.fill")
                    }
                    Menu {
                        Button {
                            folderName = "Новая папка"
                            showNewFolder = true
                        } label: { Label("Новая папка", systemImage: "folder.badge.plus") }
                        Button {
                            showImporter = true
                        } label: { Label("Загрузить файл", systemImage: "doc.badge.plus") }
                        PhotosPicker(selection: $photoItem, matching: .images) {
                            Label("Фото с iPhone", systemImage: "photo.badge.plus")
                        }
                        Divider()
                        Button {
                            Task { await tools.loadFiles(path: path) }
                        } label: { Label("Обновить", systemImage: "arrow.clockwise") }
                    } label: {
                        Image(systemName: "plus.circle")
                    }
                }
            }
            .task { await tools.loadFiles(path: path) }
            .onChange(of: photoItem) { item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        let name = "photo-\(Int(Date().timeIntervalSince1970)).jpg"
                        if await tools.upload(data: data, directory: path, name: name) {
                            await tools.loadFiles(path: path)
                        }
                    }
                    photoItem = nil
                }
            }
            .onChange(of: searchText) { _, value in
                scheduleSearch(value)
            }
            .onChange(of: filter) { _, _ in
                if !searchText.isEmpty { scheduleSearch(searchText) }
            }
            .onChange(of: toast) { _, value in
                guard value != nil else { return }
                Task {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    if toast == value {
                        withAnimation(.easeOut(duration: 0.2)) { toast = nil }
                    }
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.data, .audio, .image, .movie]) { result in
                handleImport(result)
            }
            .alert("Переименовать", isPresented: Binding(
                get: { renameTarget != nil },
                set: { if !$0 { renameTarget = nil } }
            )) {
                TextField("Имя", text: $renameText)
                Button("Переименовать") {
                    if let target = renameTarget {
                        Task {
                            _ = await tools.renameFile(target, to: renameText)
                            await tools.loadFiles(path: path)
                        }
                    }
                    renameTarget = nil
                }
                Button("Отмена", role: .cancel) { renameTarget = nil }
            }
            .alert("Новая папка", isPresented: $showNewFolder) {
                TextField("Имя", text: $folderName)
                Button("Создать") {
                    Task {
                        _ = await tools.makeFolder(in: path, name: folderName)
                        await tools.loadFiles(path: path)
                    }
                }
                Button("Отмена", role: .cancel) {}
            }
            .confirmationDialog("Удалить \(deleteTarget?.name ?? "")?",
                                isPresented: Binding(
                                    get: { deleteTarget != nil },
                                    set: { if !$0 { deleteTarget = nil } }
                                ),
                                titleVisibility: .visible) {
                Button("Удалить", role: .destructive) {
                    if let target = deleteTarget {
                        Task {
                            _ = await tools.deleteFile(target)
                            await tools.loadFiles(path: path)
                        }
                    }
                    deleteTarget = nil
                }
                Button("Отмена", role: .cancel) { deleteTarget = nil }
            } message: {
                Text(deleteTarget?.dir == true
                     ? "Папка удалится со всем содержимым. Это необратимо."
                     : "Файл удалится с SSD. Это необратимо.")
            }
            .sheet(item: $shareItem) { entry in
                if let url = tools.downloadURL(entry) {
                    ActivityView(items: [url])
                }
            }
            .sheet(item: $externalItem) { media in
                ExternalPlayerSheet(item: media)
                    .environmentObject(theme)
            }
            .sheet(isPresented: $showOffline) {
                OfflineCacheView()
                    .environmentObject(theme)
            }
            .fullScreenCover(isPresented: $videoPlaying) {
                VideoPlayerScreen()
                    .environmentObject(theme)
            }
            .alert("Продолжить просмотр?", isPresented: Binding(
                get: { resumeItem != nil },
                set: { if !$0 { resumeItem = nil } }
            ), presenting: resumeItem) { media in
                Button("Продолжить с \(NowPlayingView.clock(player.savedPosition(for: media.path)))") {
                    startVideo(media, from: player.savedPosition(for: media.path))
                    resumeItem = nil
                }
                Button("Сначала") {
                    player.clearPosition(for: media.path)
                    startVideo(media, from: 0)
                    resumeItem = nil
                }
                Button("Отмена", role: .cancel) { resumeItem = nil }
            } message: { media in
                Text("В прошлый раз остановились на \(NowPlayingView.clock(player.savedPosition(for: media.path))).")
            }
            .overlay(alignment: .bottom) {
                if let toast {
                    Text(toast)
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .glassPill(tint: mediaTint, active: true)
                        .padding(.bottom, 20)
                        .transition(.opacity)
                }
            }
        }
    }

    // MARK: - Поиск и фильтр

    private var isSearching: Bool {
        searchText.trimmingCharacters(in: .whitespaces).count >= 2
    }

    private var searchBar: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            TextField("Поиск по всей медиатеке SSD", text: $searchText)
                .font(.system(size: 12))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if searching {
                ProgressView().scaleEffect(0.6)
            } else if !searchText.isEmpty {
                Button {
                    Haptics.tap()
                    searchText = ""
                    searchResults = []
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .glassCard(corner: 14, padding: 0)
    }

    private var filterChips: some View {
        HStack(spacing: 6) {
            ForEach(MediaFilter.allCases) { value in
                Button {
                    Haptics.select()
                    filter = value
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: value.icon)
                            .font(.system(size: 9, weight: .bold))
                        Text(value.title)
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .foregroundStyle(filter == value ? mediaTint : Color.secondary)
                    .glassPill(tint: mediaTint, active: filter == value)
                }
                .buttonStyle(.plain)
            }
            Spacer()
            if !library.offlineItems().isEmpty {
                Text("офлайн: \(library.offlineText())")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var searchSection: some View {
        LazyVStack(spacing: 6) {
            HStack {
                Text(searching ? "Ищу…" : "Найдено \(searchResults.count)\(searchTruncated ? "+" : "")")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if searching == false && searchResults.isEmpty {
                    Text("попробуйте другое слово")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                }
            }
            ForEach(searchResults) { entry in
                row(entry)
            }
        }
        .padding(.top, 2)
    }

    private func scheduleSearch(_ value: String) {
        searchTask?.cancel()
        let query = value.trimmingCharacters(in: .whitespaces)
        guard query.count >= 2 else {
            searchResults = []
            searching = false
            return
        }
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            if Task.isCancelled { return }
            await MainActor.run { searching = true }
            let kind: String
            switch filter {
            case .all: kind = "all"
            case .music: kind = "audio"
            case .video: kind = "video"
            }
            let found = await tools.searchMedia(query, kind: kind, limit: 100)
            if Task.isCancelled { return }
            await MainActor.run {
                searchResults = found
                searching = false
                searchTruncated = found.count >= 100
            }
        }
    }

    // MARK: - Быстрый доступ

    private var quickSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !library.recent.isEmpty {
                chipRow(title: "Недавно", icon: "clock.arrow.circlepath", items: Array(library.recent.prefix(8)))
            }
            if !library.favorites.isEmpty {
                chipRow(title: "Избранное", icon: "star.fill", items: Array(library.favorites.prefix(10)))
            }
        }
    }

    private func chipRow(title: String, icon: String, items: [MediaItem]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(mediaTint.opacity(0.8))
                Text(title)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(items) { item in
                        Button {
                            Haptics.select()
                            start(item)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: MediaKind.isVideo(item.ext) ? "film" : "music.note")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(mediaTint)
                                Text(item.title)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .lineLimit(1)
                                    .foregroundStyle(.primary)
                                    .frame(maxWidth: 150, alignment: .leading)
                                if library.isOffline(item) {
                                    Image(systemName: "arrow.down.circle.fill")
                                        .font(.system(size: 8))
                                        .foregroundStyle(.green.opacity(0.8))
                                }
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .glassPill(tint: mediaTint)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 1)
            }
        }
    }

    // MARK: - Список файлов

    @ViewBuilder
    private var fileList: some View {
        if tools.isLoadingFiles {
            ProgressView().padding(.top, 24)
        } else {
            if entries.isEmpty {
                Text(filter == .all ? "Папка пуста" : "Нет файлов этого типа")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.top, 24)
            }
            ForEach(entries) { entry in
                row(entry)
            }
        }
    }

    private var titleForPath: String {
        let parts = path.split(separator: "/")
        return parts.last.map(String.init) ?? "SSD"
    }

    private var spaceCard: some View {
        HStack(spacing: 8) {
            StatTile(title: "Свободно",
                     value: String(format: "%.0f ГБ", tools.files?.space?.freeGb ?? 0),
                     caption: "из \(String(format: "%.0f ГБ", tools.files?.space?.totalGb ?? 0))",
                     tint: accent, icon: "externaldrive")
            StatTile(title: "Занято",
                     value: String(format: "%.0f%%", tools.files?.space?.usedPct ?? 0),
                     caption: "Kingston XS2000", tint: .orange, icon: "chart.pie")
            if let progress = tools.uploadProgress {
                StatTile(title: "Загрузка", value: "\(Int(progress * 100))%",
                         caption: "кусками по 48 КБ", tint: .blue, icon: "arrow.up.doc")
            }
        }
    }

    private var crumbs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                Button {
                    Task { path = ""; await tools.loadFiles(path: path) }
                } label: {
                    Text("SSD").font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .glassPill(tint: accent, active: path.isEmpty)
                }
                .buttonStyle(.plain)
                ForEach(pathParts.indices, id: \.self) { index in
                    let part = pathParts[index]
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.tertiary)
                    Text(part.title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .glassPill(tint: accent, active: part.path == path)
                        .onTapGesture {
                            Task { path = part.path; await tools.loadFiles(path: path) }
                        }
                }
            }
            .padding(.vertical, 1)
        }
    }

    private var pathParts: [(title: String, path: String)] {
        var result: [(String, String)] = []
        var acc: [String] = []
        for comp in path.split(separator: "/") {
            acc.append(String(comp))
            result.append((String(comp), acc.joined(separator: "/")))
        }
        return result
    }

    private var playFolderCard: some View {
        Button {
            guard let first = audioQueue.first else { return }
            Haptics.select()
            player.play(items: audioQueue, startingAt: first)
        } label: {
            HStack(spacing: 9) {
                ZStack {
                    Circle().fill(mediaTint.opacity(0.16)).frame(width: 34, height: 34)
                    Image(systemName: "play.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(mediaTint)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("Играть всю папку")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("\(audioQueue.count) треков · оригинальное качество без транскодинга")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "airplay.audio")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(mediaTint.opacity(0.8))
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .glassCard(corner: 14, tint: mediaTint, padding: 0)
        }
        .buttonStyle(.plain)
    }

    private func row(_ entry: FileEntry) -> some View {
        let media = entry.media
        let playable = !entry.dir && (media.isAudio || media.isVideo)
        let isCurrent = player.current?.path == entry.path
        let saved = library.isOffline(media)
        let savingProgress = library.progress[entry.path]
        return HStack(spacing: 10) {
            Image(systemName: entry.symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(isCurrent ? mediaTint : (entry.dir ? accent : Color.secondary))
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(entry.name)
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(1)
                    if isCurrent {
                        Image(systemName: "waveform")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(mediaTint)
                            .symbolEffect(.variableColor.iterative, isActive: player.isPlaying)
                    }
                    if saved {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(.green.opacity(0.85))
                    }
                    if library.isFavorite(media) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 8))
                            .foregroundStyle(.yellow.opacity(0.85))
                    }
                }
                HStack(spacing: 6) {
                    Text(entry.sizeText).font(.system(size: 10)).foregroundStyle(.secondary)
                    Text(ToolFormat.dayTime(Date(timeIntervalSince1970: TimeInterval(entry.mtime))))
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                    if media.isLossless {
                        Text("Lossless")
                            .font(.system(size: 8, weight: .heavy))
                            .foregroundStyle(.yellow)
                    }
                }
                if let savingProgress {
                    ProgressView(value: savingProgress)
                        .progressViewStyle(.linear)
                        .tint(mediaTint)
                        .frame(height: 3)
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: 4)
            if playable {
                Button {
                    Haptics.select()
                    start(media)
                } label: {
                    Image(systemName: media.isAudio ? "play.fill" : "play.rectangle.fill")
                        .font(.system(size: 12, weight: .bold))
                        .frame(width: 30, height: 30)
                        .foregroundStyle(mediaTint)
                        .background(mediaTint.opacity(0.12), in: Circle())
                        .overlay(Circle().strokeBorder(mediaTint.opacity(0.28), lineWidth: 0.8))
                }
                .buttonStyle(.plain)
            }
            Menu {
                if entry.dir {
                    Button {
                        Task { path = entry.path; await tools.loadFiles(path: path) }
                    } label: { Label("Открыть", systemImage: "folder") }
                } else {
                    if media.isAudio {
                        Button {
                            Haptics.select()
                            player.play(items: audioQueue.isEmpty ? [media] : audioQueue, startingAt: media)
                        } label: { Label("Играть", systemImage: "play.fill") }
                        Button {
                            guard let first = audioQueue.first else { return }
                            player.play(items: audioQueue, startingAt: first)
                        } label: { Label("Играть всю папку", systemImage: "music.note.list") }
                        Button {
                            player.playNext(media)
                            toast = "Играет следующим"
                        } label: { Label("Играть следующим", systemImage: "text.insert") }
                        Button {
                            player.addToQueue([media])
                            toast = "Добавлено в очередь"
                        } label: { Label("В очередь", systemImage: "text.badge.plus") }
                    }
                    if media.isVideo {
                        Button {
                            start(media)
                        } label: { Label("Смотреть здесь", systemImage: "play.rectangle") }
                        Button {
                            player.clearPosition(for: media.path)
                            Haptics.success()
                        } label: { Label("Забыть позицию", systemImage: "gobackward") }
                        if media.isForeignVideo {
                            Button {
                                externalItem = media
                            } label: { Label("Во внешнем плеере", systemImage: "play.rectangle.on.rectangle") }
                        }
                    }
                    if !media.isAudio && !media.isVideo {
                        Button {
                            Task {
                                let url = tools.downloadURL(entry)
                                if let url { await UIApplication.shared.open(url) }
                            }
                        } label: { Label("Открыть", systemImage: "eye") }
                    }
                    Divider()
                    Button {
                        library.toggleFavorite(media)
                        toast = library.isFavorite(media) ? "В избранном" : "Убрано из избранного"
                    } label: {
                        Label(library.isFavorite(media) ? "Убрать из избранного" : "В избранное",
                              systemImage: library.isFavorite(media) ? "star.slash" : "star")
                    }
                    if saved {
                        Button(role: .destructive) {
                            library.removeOffline(media)
                            toast = "Удалено из офлайна"
                        } label: { Label("Удалить из офлайна", systemImage: "trash") }
                    } else {
                        Button {
                            library.saveOffline([media])
                            toast = "Качаю в офлайн…"
                        } label: { Label("Сохранить в офлайн", systemImage: "arrow.down.circle") }
                    }
                    Button {
                        UIPasteboard.general.string = player.streamURL(media)?.absoluteString ?? ""
                        Haptics.success()
                        toast = "Ссылка скопирована"
                    } label: { Label("Скопировать ссылку", systemImage: "link") }
                    Divider()
                    Button {
                        shareItem = entry
                    } label: { Label("Поделиться", systemImage: "square.and.arrow.up") }
                }
                Button {
                    renameText = entry.name
                    renameTarget = entry
                } label: { Label("Переименовать", systemImage: "pencil") }
                Button(role: .destructive) {
                    deleteTarget = entry
                } label: { Label("Удалить", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .listRowSurface(corner: 14, tint: mediaTint, active: isCurrent)
        .contentShape(Rectangle())
        .onTapGesture {
            if entry.dir {
                Haptics.tap()
                Task { path = entry.path; await tools.loadFiles(path: path) }
            } else if media.isAudio || media.isVideo {
                Haptics.select()
                start(media)
            }
        }
    }

    // MARK: - Запуск

    /// Музыка — очередь папки, любое видео — здешний экран (AVPlayer или VLCKit).
    private func start(_ media: MediaItem) {
        library.noteOpened(media)
        if media.isAudio {
            let queue = audioQueue.isEmpty ? [media] : audioQueue
            player.play(items: queue, startingAt: media)
        } else {
            let saved = player.savedPosition(for: media.path)
            if saved > 5 {
                resumeItem = media
            } else {
                startVideo(media, from: 0)
            }
        }
    }

    private func startVideo(_ media: MediaItem, from seconds: Double) {
        let queue = videoQueue.contains(media) ? videoQueue : [media]
        player.play(items: queue, startingAt: media)
        if seconds > 1 { player.setPendingSeek(seconds) }
        videoPlaying = true
    }

    private func handleImport(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else { return }
            let name = url.lastPathComponent
            Task {
                if await tools.upload(data: data, directory: path, name: name) {
                    await tools.loadFiles(path: path)
                }
            }
        case .failure(let error):
            ErrorLogStore.shared.add(where_: "file_import", message: error.localizedDescription)
        }
    }
}

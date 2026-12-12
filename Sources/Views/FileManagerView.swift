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

// MARK: - Сортировка и область поиска (v4.0)

/// «На диске» / «В торрентах» прямо в строке поиска.
enum SearchScope: String, CaseIterable, Identifiable {
    case disk, torrents
    var id: String { rawValue }
    var title: String { self == .disk ? "На диске" : "В торрентах" }
    var icon: String { self == .disk ? "externaldrive" : "arrow.down.circle" }
}

/// Сортировка файлов SSD с сохранением выбора в @AppStorage.
enum FileSort: String, CaseIterable, Identifiable {
    case dateNew, dateOld, nameAZ, nameZA, sizeBig, sizeSmall, type

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dateNew: return "Новые сначала"
        case .dateOld: return "Старые сначала"
        case .nameAZ: return "Имя А–Я"
        case .nameZA: return "Имя Я–А"
        case .sizeBig: return "Крупные сначала"
        case .sizeSmall: return "Мелкие сначала"
        case .type: return "По типу (Lossless, видео)"
        }
    }

    var shortTitle: String {
        switch self {
        case .dateNew: return "Новые"
        case .dateOld: return "Старые"
        case .nameAZ: return "А–Я"
        case .nameZA: return "Я–А"
        case .sizeBig: return "Крупные"
        case .sizeSmall: return "Мелкие"
        case .type: return "По типу"
        }
    }

    var icon: String {
        switch self {
        case .dateNew, .dateOld: return "calendar"
        case .nameAZ, .nameZA: return "textformat.abc"
        case .sizeBig, .sizeSmall: return "arrow.up.arrow.down"
        case .type: return "square.stack.3d.up"
        }
    }

    var isDateSort: Bool { self == .dateNew || self == .dateOld }
}

private struct SSDListSection: Identifiable {
    let id: String
    let title: String
    let items: [FileEntry]
}

// MARK: - Файловый менеджер SSD

struct FileManagerView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @ObservedObject private var player = MediaPlayer.shared
    @ObservedObject private var library = MediaLibrary.shared
    // v5.2.4: снимки и 4K-видео ждут отправки на SSD, пока роутер не подтвердит файл.
    @ObservedObject private var uploads = UploadQueue.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var showCamera = false
    @State private var cameraMode: SSDCaptureMode = .photo

    @State private var path = ""
    @State private var showImporter = false
    @State private var photoItem: PhotosPickerItem?
    @State private var renameTarget: FileEntry?
    @State private var renameText = ""
    @State private var deleteTarget: FileEntry?
    @State private var showNewFolder = false
    @State private var folderName = ""
    @State private var shareItem: FileEntry?
    /// v4.2.4: просмотр PDF, картинок и текста внутри приложения.
    @State private var previewItem: FileEntry?

    // v4.0 — сортировка, торрент-поиск и «Недавно добавленные»
    @State private var scope: SearchScope = .disk
    @AppStorage("agh_ssd_sort") private var sortRaw: String = FileSort.dateNew.rawValue
    @State private var recentAdded: [FileEntry] = []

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

    /// Видео текущей папки — для «следующей серии» (включая MKV/AVI через KSPlayer).
    private var videoQueue: [MediaItem] {
        (tools.files?.entries ?? [])
            .filter { !$0.dir && MediaKind.isVideo($0.ext) }
            .map { $0.media }
    }

    private var entries: [FileEntry] {
        (tools.files?.entries ?? []).filter { filter.matches($0) }
    }

    var body: some View {
        dialogsScreen
            .overlay(alignment: .bottom) { toastBadge }
    }

    // MARK: - Экран (каждое выражение отдельно: иначе type-check timeout)

    /// Каркас без окон: список, шапка и панель.
    private var baseScreen: some View {
        NavigationStack {
            ScrollView {
                contentStack
                    .padding(.horizontal, 14)
                    .padding(.bottom, 28)
            }
            .miniPlayerInset(extra: 28)
            .background(backgroundLayer)
            .presentationBackground(Color(.systemGroupedBackground))
            .safeAreaInset(edge: .bottom, spacing: 0) {
                MiniPlayerBar()
                    .environmentObject(theme)
            }
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { fileManagerToolbar }
        }
    }

    private var navigationTitle: String {
        scope == .torrents ? "Поиск раздач" : (isSearching ? "Поиск по SSD" : titleForPath)
    }

    private var backgroundLayer: some View {
        ZStack {
            Color(.systemGroupedBackground)
            AuroraBackground(accent: accent).opacity(0.9)
        }
        .ignoresSafeArea()
    }

    @ToolbarContentBuilder
    private var fileManagerToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button("Закрыть") { dismiss() }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button {
                Haptics.select()
                scope = .torrents
            } label: {
                Image(systemName: "sparkle.magnifyingglass")
            }
            Button {
                Haptics.tap()
                showOffline = true
            } label: {
                Image(systemName: library.offlineItems().isEmpty
                      ? "arrow.down.circle" : "arrow.down.circle.fill")
            }
            addMenu
        }
    }

    private var addMenu: some View {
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
                openCamera(.photo)
            } label: { Label("Снять фото", systemImage: "camera") }
            Button {
                openCamera(.video)
            } label: { Label("Снять видео", systemImage: "video") }
            Divider()
            Button {
                Task { await tools.loadFiles(path: path) }
            } label: { Label("Обновить", systemImage: "arrow.clockwise") }
        } label: {
            Image(systemName: "plus.circle")
        }
    }

    private func openCamera(_ mode: SSDCaptureMode) {
        Haptics.tap()
        cameraMode = mode
        showCamera = true
    }

    private var toastBadge: some View {
        Group {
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

    /// Жизненный цикл и загрузки — отдельным выражением от окон.
    private var lifecycleScreen: some View {
        baseScreen
            .task {
                await tools.loadFiles(path: path)
                if recentAdded.isEmpty {
                    recentAdded = await tools.recentFiles(days: 14, limit: 40)
                }
                uploads.load()
                uploads.resume(tools: tools)
            }
            .onChange(of: uploads.finishedCount) { _, _ in
                Task { await tools.loadFiles(path: path) }
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                uploads.load()
                uploads.resume(tools: tools)
            }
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
                if scope == .disk { scheduleSearch(value) }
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
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: [.data, .audio, .image, .movie]) { result in
                handleImport(result)
            }
    }

    /// Окна, шторки и предупреждения — последним выражением.
    private var dialogsScreen: some View {
        lifecycleScreen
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
                shareSheet(entry)
            }
            .sheet(item: $previewItem) { entry in
                FilePreviewSheet(entry: entry)
                    .environmentObject(tools)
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
            .fullScreenCover(isPresented: $showCamera) {
                SSDCameraView(directory: path, initialMode: cameraMode)
                    .environmentObject(tools)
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
    }

    @ViewBuilder
    private func shareSheet(_ entry: FileEntry) -> some View {
        if let url = tools.downloadURL(entry) {
            ActivityView(items: [url])
        }
    }

    // MARK: - Содержимое (вынесено из body: большое выражение долго типизируется)

    @ViewBuilder
    private var contentStack: some View {
        LazyVStack(spacing: 8) {
            topCards
            if scope == .torrents {
                TorrentSearchPanel(initialQuery: searchText,
                                   initialCategory: torrentCategory,
                                   embedded: true)
            } else {
                diskStack
            }
        }
    }

    @ViewBuilder
    private var topCards: some View {
        spaceCard
        if !uploads.items.isEmpty {
            uploadQueueCard
        }
        searchBar
    }

    @ViewBuilder
    private var diskStack: some View {
        filterChips
        if isSearching {
            searchSection
        } else {
            if !library.favorites.isEmpty || !library.recent.isEmpty || !recentAdded.isEmpty {
                quickSection
            }
            crumbs
            if !audioQueue.isEmpty {
                playFolderCard
            }
            fileList
        }
    }

    // MARK: - Поиск и фильтр

    private var isSearching: Bool {
        searchText.trimmingCharacters(in: .whitespaces).count >= 2
    }

    private var searchBar: some View {
        VStack(spacing: 7) {
            HStack(spacing: 5) {
                ForEach(SearchScope.allCases) { value in
                    Button {
                        Haptics.select()
                        scope = value
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: value.icon)
                                .font(.system(size: 8.5, weight: .bold))
                            Text(value.title)
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .foregroundStyle(scope == value ? mediaTint : Color.secondary)
                        .background(scope == value ? mediaTint.opacity(0.16) : Color.clear,
                                    in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            if scope == .disk {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                TextField(scope == .disk ? "Поиск по всей медиатеке SSD"
                                         : "Что скачать: фильм, сериал или альбом",
                          text: $searchText)
                    .font(.system(size: 12))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit {
                        if scope == .torrents { /* панель ищет сама по кнопке */ }
                    }
                if searching && scope == .disk {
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
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .glassCard(corner: 14, padding: 0)
    }

    private var torrentCategory: String {
        switch filter {
        case .music: return "music"
        case .video: return "movie"
        case .all: return "all"
        }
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
            Spacer(minLength: 2)
            sortMenu
        }
    }

    /// Сортировка списка SSD: выбор запоминается в @AppStorage.
    private var sortMenu: some View {
        Menu {
            ForEach(FileSort.allCases) { value in
                Button {
                    Haptics.select()
                    sortRaw = value.rawValue
                } label: {
                    Label(value.title, systemImage: sort == value ? "checkmark" : value.icon)
                }
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 8.5, weight: .bold))
                Text(sort.shortTitle)
                    .font(.system(size: 9.5, weight: .semibold))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundStyle(mediaTint)
            .glassPill(tint: mediaTint)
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
            if !recentAdded.isEmpty {
                chipRow(title: "Недавно добавленные", icon: "sparkles",
                        items: Array(recentAdded.map { $0.media }.prefix(10)))
            }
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
            if sort.isDateSort {
                ForEach(fileSections) { section in
                    HStack(spacing: 5) {
                        Text(section.title.uppercased())
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.secondary)
                        Text("\(section.items.count)")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(.tertiary)
                        Spacer()
                    }
                    .padding(.top, 8)
                    .padding(.leading, 3)
                    ForEach(section.items) { entry in
                        row(entry)
                    }
                }
            } else {
                ForEach(sortedEntries) { entry in
                    row(entry)
                }
            }
        }
    }

    // MARK: Сортировка (v4.0)

    private var sort: FileSort { FileSort(rawValue: sortRaw) ?? .dateNew }

    private var sortedEntries: [FileEntry] {
        let list = entries
        switch sort {
        case .dateNew:
            return list.sorted { $0.mtime > $1.mtime }
        case .dateOld:
            return list.sorted { $0.mtime < $1.mtime }
        case .nameAZ:
            return list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .nameZA:
            return list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedDescending }
        case .sizeBig:
            return list.sorted { ($0.dir ? -1 : $0.size) > ($1.dir ? -1 : $1.size) }
        case .sizeSmall:
            return list.sorted { ($0.dir ? Int.max : $0.size) < ($1.dir ? Int.max : $1.size) }
        case .type:
            return list.sorted {
                let a = typeRank($0), b = typeRank($1)
                if a != b { return a < b }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
        }
    }

    /// Папки, затем Lossless, обычная музыка, видео, всё остальное.
    private func typeRank(_ entry: FileEntry) -> Int {
        if entry.dir { return 0 }
        let media = entry.media
        if media.isAudio { return media.isLossless ? 1 : 2 }
        if media.isVideo { return 3 }
        return 4
    }

    private var fileSections: [SSDListSection] {
        let ordered = sortedEntries
        guard sort.isDateSort else {
            return [SSDListSection(id: "all", title: "Все файлы", items: ordered)]
        }
        var buckets: [[FileEntry]] = [[], [], [], []]
        for entry in ordered {
            buckets[dateBucket(entry.mtime)].append(entry)
        }
        let names = ["Сегодня", "На этой неделе", "В этом месяце", "Ранее"]
        return (0..<4).compactMap { index in
            buckets[index].isEmpty ? nil
                : SSDListSection(id: names[index], title: names[index], items: buckets[index])
        }
    }

    private func dateBucket(_ mtime: Int) -> Int {
        let date = Date(timeIntervalSince1970: TimeInterval(mtime))
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return 0 }
        if let week = calendar.date(byAdding: .day, value: -7, to: Date()), date >= week { return 1 }
        if let month = calendar.date(byAdding: .month, value: -1, to: Date()), date >= month { return 2 }
        return 3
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

    // MARK: - Очередь съёмки (v5.2.4)

    /// Снятые фото и видео: прогресс идёт кусками, файл удаляется только после
    /// подтверждения роутера, а после обрыва связи продолжается с того же места.
    private var uploadQueueCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: uploads.busy ? "arrow.up.circle.fill" : "arrow.up.circle")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(mediaTint)
                Text(uploads.busy ? "Отправляю на SSD" : "Ждёт отправки на SSD")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if uploads.items.contains(where: { $0.failed != nil }) {
                    Button {
                        Haptics.select()
                        uploads.retryAll()
                        uploads.resume(tools: tools)
                    } label: {
                        Text("Повторить")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.orange)
                    }
                    .buttonStyle(.plain)
                }
            }
            ForEach(uploads.items) { item in
                HStack(spacing: 8) {
                    Image(systemName: item.kind == "photo" ? "photo" : "video")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(item.failed == nil ? mediaTint : .orange)
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.name)
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                        if let failed = item.failed {
                            Text(failed)
                                .font(.system(size: 9.5))
                                .foregroundStyle(.orange)
                                .lineLimit(2)
                        } else {
                            ProgressView(value: item.progress)
                                .progressViewStyle(.linear)
                                .tint(mediaTint)
                                .frame(height: 3)
                            Text(item.progress > 0 ? item.sentText : "Начну отправку…")
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                        }
                    }
                    if item.failed != nil {
                        Button {
                            Haptics.select()
                            uploads.retry(item)
                            uploads.resume(tools: tools)
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(mediaTint)
                        }
                        .buttonStyle(.plain)
                    }
                    Button {
                        Haptics.warning()
                        uploads.cancel(item, tools: tools)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("Файл лежит внутри приложения, пока роутер не подтвердит его целиком — свернёшь или закроешь, докачка продолжится.")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .glassCard(corner: 14, tint: mediaTint, padding: 0)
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
                            previewItem = entry
                        } label: { Label("Смотреть здесь", systemImage: "eye") }
                        Button {
                            Task {
                                let url = tools.downloadURL(entry)
                                if let url { await UIApplication.shared.open(url) }
                            }
                        } label: { Label("Во внешнем приложении", systemImage: "arrow.up.forward.app") }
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

    /// Музыка — очередь папки, любое видео — здешний экран (AVPlayer или KSPlayer).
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

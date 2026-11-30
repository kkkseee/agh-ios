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

// MARK: - Файловый менеджер SSD

struct FileManagerView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var path = "Music"
    @State private var showImporter = false
    @State private var photoItem: PhotosPickerItem?
    @State private var renameTarget: FileEntry?
    @State private var renameText = ""
    @State private var deleteTarget: FileEntry?
    @State private var showNewFolder = false
    @State private var folderName = ""
    @State private var shareItem: FileEntry?

    private var accent: Color { theme.accent ?? Color(red: 0.35, green: 0.68, blue: 0.50) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 8) {
                    spaceCard
                    crumbs
                    if tools.isLoadingFiles {
                        ProgressView().padding(.top, 24)
                    } else {
                        let entries = tools.files?.entries ?? []
                        if entries.isEmpty {
                            Text("Папка пуста")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .padding(.top, 24)
                        }
                        ForEach(entries) { entry in
                            row(entry)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 24)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle(titleForPath)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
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
                    Task { path = "Music"; await tools.loadFiles(path: path) }
                } label: {
                    Text("SSD").font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .glassPill(tint: accent, active: path == "Music")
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

    private func row(_ entry: FileEntry) -> some View {
        HStack(spacing: 10) {
            Image(systemName: entry.symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(entry.dir ? accent : Color.secondary)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.name)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(entry.sizeText).font(.system(size: 10)).foregroundStyle(.secondary)
                    Text(ToolFormat.dayTime(Date(timeIntervalSince1970: TimeInterval(entry.mtime))))
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
            Menu {
                if entry.dir {
                    Button {
                        Task { path = entry.path; await tools.loadFiles(path: path) }
                    } label: { Label("Открыть", systemImage: "folder") }
                } else {
                    Button {
                        Task {
                            let url = tools.downloadURL(entry)
                            if let url { await UIApplication.shared.open(url) }
                        }
                    } label: { Label("Открыть", systemImage: "eye") }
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
        .glassCard(corner: 14, padding: 0)
        .contentShape(Rectangle())
        .onTapGesture {
            guard entry.dir else { return }
            Haptics.tap()
            Task { path = entry.path; await tools.loadFiles(path: path) }
        }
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

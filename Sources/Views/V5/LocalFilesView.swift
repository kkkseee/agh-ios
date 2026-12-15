import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - v6.0 (build 57): «Локальные файлы (iPhone)»
//
// Свой файловый менеджер внутри приложения: любые файлы и любые расширения —
// `.conf`, `.yaml`, `.json`, `.list`, `.log`, `.txt` и всё остальное, что iOS
// отдаёт через «Открыть в…». Файл копируется в `Documents/LocalFiles`,
// открывается текстом в моноширинном шрифте, правится и сохраняется; двоичные
// можно отправить через «Поделиться» или открыть в другом приложении.
//
// Экран открывается из «Медиа → Локальные файлы», из «Другого» и сам собой,
// когда файл пришёл из Telegram, Safari или «Файлов».

struct LocalFilesView: View {
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = LocalFilesStore.shared

    /// Файл, который надо открыть сразу (пришёл извне).
    var initialFile: LocalFileItem? = nil

    @State private var showImporter = false
    @State private var search = ""
    @State private var openItem: LocalFileItem?
    @State private var renameTarget: LocalFileItem?
    @State private var renameText = ""
    @State private var deleteTarget: LocalFileItem?

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    private var shown: [LocalFileItem] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return store.items }
        return store.items.filter { $0.name.lowercased().contains(q) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if store.items.count > 6 {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                        TextField("Поиск по файлам", text: $search)
                            .font(.system(size: 12.5))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(.horizontal, 14)
                    .padding(.top, 6)
                }

                List {
                    Section {
                        if let error = store.lastError {
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.orange)
                                Text(error)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.orange)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }

                        if shown.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(store.items.isEmpty
                                     ? "Пока пусто."
                                     : "По запросу «\(search)» ничего нет.")
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text("Импортируйте файл из «Файлов» кнопкой сверху — или пришлите .conf из Telegram и выберите «Открыть в AdGuard Home».")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.vertical, 4)
                        }

                        ForEach(shown) { item in
                            Button {
                                Haptics.tap()
                                openItem = item
                            } label: {
                                row(item)
                            }
                            .buttonStyle(.plain)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    deleteTarget = item
                                } label: {
                                    Label("Удалить", systemImage: "trash")
                                }
                                Button {
                                    renameText = item.name
                                    renameTarget = item
                                } label: {
                                    Label("Имя", systemImage: "pencil")
                                }
                                .tint(.orange)
                            }
                        }
                    } header: {
                        Text(store.items.isEmpty ? "Локальные файлы" : "Файлов: \(store.items.count)")
                            .font(.system(size: 10.5, weight: .semibold))
                    } footer: {
                        Text("Папка приложения Documents/LocalFiles. Файлы не уходят в сеть: всё лежит только на этом iPhone.")
                            .font(.system(size: 9.5))
                    }
                }
                .listStyle(.insetGrouped)
                .glassListBackground()
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Локальные файлы")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Haptics.tap()
                        showImporter = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Импортировать файл")
                }
            }
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: [.item],
                          allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls):
                    var first: LocalFileItem?
                    for url in urls {
                        if let item = store.importFile(at: url), first == nil { first = item }
                    }
                    if let first { openItem = first }
                case .failure(let error):
                    store.lastError = "Импорт отменён: \(error.localizedDescription)"
                }
            }
            // Просмотр выбранного файла — шторкой (тот же приём, что у «Файлов SSD»
            // и «Предпросмотра»: без iOS 17-only API и без вложенной навигации).
            .sheet(item: $openItem) { item in
                NavigationStack {
                    LocalFileScreen(item: item)
                        .environmentObject(theme)
                }
                .presentationBackground(Color(.systemGroupedBackground))
            }
            .task {
                store.reload()
                if let initialFile { openItem = initialFile }
            }
            .alert("Переименовать файл", isPresented: Binding(
                get: { renameTarget != nil },
                set: { if !$0 { renameTarget = nil } })) {
                TextField("имя.conf", text: $renameText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Сохранить") {
                    guard let item = renameTarget else { return }
                    if store.rename(item, to: renameText) != nil { Haptics.success() }
                    renameTarget = nil
                }
                Button("Отмена", role: .cancel) { renameTarget = nil }
            }
            .confirmationDialog("Удалить файл?",
                                isPresented: Binding(
                                    get: { deleteTarget != nil },
                                    set: { if !$0 { deleteTarget = nil } }),
                                titleVisibility: .visible) {
                Button("Удалить", role: .destructive) {
                    guard let item = deleteTarget else { return }
                    store.delete(item)
                    deleteTarget = nil
                }
                Button("Отмена", role: .cancel) { deleteTarget = nil }
            } message: {
                Text(deleteTarget?.name ?? "")
            }
        }
    }

    private func row(_ item: LocalFileItem) -> some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(accent.opacity(0.14))
                Image(systemName: LocalFilesStore.icon(for: item))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accent)
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 1) {
                Text(item.name)
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 5) {
                    Text(item.ext.isEmpty ? "без расширения" : ".\(item.ext)")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("·").foregroundStyle(.tertiary)
                    Text(item.sizeText)
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                    Text("·").foregroundStyle(.tertiary)
                    Text(item.modified.formatted(date: .abbreviated, time: .shortened))
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }
}

// MARK: - Просмотр и правка одного файла

struct LocalFileScreen: View {
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = LocalFilesStore.shared

    @State private var item: LocalFileItem
    @State private var text = ""
    @State private var isText = true
    @State private var loaded = false
    @State private var dirty = false
    @State private var copied = false

    init(item: LocalFileItem) {
        _item = State(initialValue: item)
    }

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    var body: some View {
        VStack(spacing: 0) {
            if !isText {
                binaryCard
            } else {
                TextEditor(text: $text)
                    .font(.system(size: 12, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 10)
                    .onChange(of: text) { _, _ in
                        if loaded { dirty = true }
                    }
            }
            footer
        }
        .background(AuroraBackground(accent: accent).opacity(0.9))
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Закрыть") { dismiss() }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        UIPasteboard.general.string = text
                        Haptics.success()
                        copied = true
                    } label: {
                        Label("Копировать всё", systemImage: "doc.on.doc")
                    }
                    ShareLink(item: item.url) {
                        Label("Поделиться файлом", systemImage: "square.and.arrow.up")
                    }
                    Button {
                        UIPasteboard.general.string = item.url.absoluteString
                        Haptics.tap()
                    } label: {
                        Label("Копировать путь", systemImage: "link")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
            if isText {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        save()
                    } label: {
                        Text(dirty ? "Сохранить" : "Сохранено")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .disabled(!dirty)
                }
            }
        }
        .task { load() }
    }

    private var binaryCard: some View {
        VStack(spacing: 12) {
            Image(systemName: LocalFilesStore.icon(for: item))
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(accent)
            Text("Двоичный файл")
                .font(.system(size: 14, weight: .semibold))
            Text("\(item.sizeText). Такой файл нельзя показать текстом — отправьте его через «Поделиться» или откройте в другом приложении.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            ShareLink(item: item.url) {
                Label("Поделиться файлом", systemImage: "square.and.arrow.up")
                    .font(.system(size: 12.5, weight: .semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .foregroundStyle(accent)
                    .glassPill(tint: accent, active: false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Text(item.sizeText)
                .font(.system(size: 9.5).monospacedDigit())
                .foregroundStyle(.secondary)
            if isText {
                Text("· \(text.split(separator: "\n", omittingEmptySubsequences: false).count) строк")
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if copied {
                Label("Скопировано", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.green)
            }
            if dirty {
                Text("есть изменения")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial)
    }

    private func load() {
        guard !loaded else { return }
        if let body = store.readText(item) {
            text = body
            isText = true
        } else {
            text = ""
            isText = false
        }
        loaded = true
        dirty = false
    }

    private func save() {
        guard store.save(text: text, to: item) else {
            Haptics.error()
            return
        }
        Haptics.success()
        dirty = false
        if let fresh = store.items.first(where: { $0.url == item.url }) {
            item = fresh
        }
    }
}

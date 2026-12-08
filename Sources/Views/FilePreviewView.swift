import SwiftUI
import UIKit
import QuickLook

// MARK: - v4.2.4: предпросмотр файлов SSD внутри приложения

/// Просмотр PDF, картинок, текста и конфигов прямо в приложении: файл
/// скачивается в кэш, открывается QuickLook (PDFKit внутри) или как текст,
/// и отсюда же можно «Поделиться».
struct FilePreviewSheet: View {
    @EnvironmentObject var tools: ToolsClient
    @Environment(\.dismiss) private var dismiss

    let entry: FileEntry

    @State private var localURL: URL?
    @State private var text: String?
    @State private var isImage = false
    @State private var loading = true
    @State private var error: String?
    @State private var showShare = false

    private var accent: Color { Color(red: 0.36, green: 0.60, blue: 0.94) }

    private var ext: String { entry.ext.lowercased() }

    private var isText: Bool {
        ["txt", "json", "log", "yaml", "yml", "conf", "md", "ini", "cfg", "srt",
         "lrc", "csv", "xml", "sh", "list", "js"].contains(ext)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AuroraBackground(accent: accent).opacity(0.9)
                if loading {
                    VStack(spacing: 8) {
                        ProgressView()
                        Text("Скачиваю с SSD…")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                } else if let error {
                    VStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 22))
                            .foregroundStyle(.orange)
                        Text(error)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(24)
                } else if isText, let text {
                    ScrollView {
                        Text(text)
                            .font(.system(size: 11.5, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                    }
                    .background(Color.black.opacity(0.10))
                } else if let localURL, isImage {
                    ScrollView([.horizontal, .vertical]) {
                        AsyncImage(url: localURL) { phase in
                            switch phase {
                            case .success(let image):
                                image
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxWidth: .infinity)
                            case .failure:
                                Text("Не удалось показать картинку")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            default:
                                ProgressView()
                            }
                        }
                        .padding(8)
                    }
                } else if let localURL {
                    QuickLookPreview(url: localURL)
                        .ignoresSafeArea(edges: .bottom)
                }
            }
            .navigationTitle(entry.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 12) {
                        if localURL != nil {
                            Button {
                                showShare = true
                            } label: {
                                Image(systemName: "square.and.arrow.up")
                            }
                        }
                        Button {
                            Task { await load(force: true) }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .disabled(loading)
                    }
                }
            }
            .sheet(isPresented: $showShare) {
                if let localURL {
                    ActivityView(items: [localURL])
                }
            }
            .task { if localURL == nil { await load() } }
        }
    }

    private func load(force: Bool = false) async {
        if force { localURL = nil }
        loading = true
        error = nil
        defer { loading = false }
        guard let url = tools.downloadURL(entry) else {
            error = "Нет адреса файла — проверьте подключение к роутеру"
            return
        }
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("preview-" + entry.name)
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                error = "Роутер ответил HTTP \(http.statusCode)"
                return
            }
            try data.write(to: temp, options: .atomic)
            localURL = temp
            isImage = ["jpg", "jpeg", "png", "heic", "gif", "webp"].contains(ext)
            if isText {
                text = String(data: data, encoding: .utf8)
                    ?? String(data: data, encoding: .isoLatin1)
                    ?? "Файл не в UTF-8 — откройте через QuickLook"
            }
        } catch {
            self.error = "Скачать не получилось: \(error.localizedDescription)"
        }
    }
}

/// Быстрый просмотр iOS (PDF, офисные документы, видео, архивы).
struct QuickLookPreview: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }

        func previewController(_ controller: QLPreviewController,
                               previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}

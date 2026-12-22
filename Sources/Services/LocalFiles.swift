import Foundation
import SwiftUI
import UIKit

// MARK: - v6.0 (build 57): локальные файлы на iPhone
//
// Fibeo: «Раньше конфиги с расширением .conf открывались везде на айфоне —
// и в тг, и в файлах, сейчас не открываются. Добавь в наше приложение
// файловый менеджер, чтобы мог открывать любые файлы и любые расширения».
//
// Здесь — папка `Documents/LocalFiles` внутри контейнера приложения:
//   * туда копируется файл, который iOS отдаёт нам через «Открыть в…»
//     (Telegram, Safari, «Файлы», почта) — `openExternal`;
//   * оттуда же читает экран «Локальные файлы (iPhone)»;
//   * текст можно править и сохранять, остальное — отправить через «Поделиться».

/// Один файл в локальной папке приложения.
struct LocalFileItem: Identifiable, Hashable {
    let url: URL
    let size: Int64
    let modified: Date

    var name: String { url.lastPathComponent }
    var id: String { url.path }
    var ext: String { url.pathExtension.lowercased() }

    /// «12,4 КБ» — размер без лишних знаков.
    var sizeText: String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB]
        return formatter.string(fromByteCount: size)
    }
}

@MainActor
final class LocalFilesStore: ObservableObject {
    static let shared = LocalFilesStore()

    @Published var items: [LocalFileItem] = []
    /// Файл, который пришёл извне: экран откроется сразу на нём.
    @Published var pendingOpen: LocalFileItem?
    @Published var lastError: String?

    /// `Documents/LocalFiles` — видна и в «Файлах» (через `UIFileSharingEnabled`).
    let folder: URL

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        folder = docs.appendingPathComponent("LocalFiles", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // v6.17: листинг папки — не до первого кадра, а сразу после старта в фоне.
        Task { @MainActor [weak self] in self?.reload() }
    }

    func reload() {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey]
        guard let urls = try? fm.contentsOfDirectory(at: folder,
                                                     includingPropertiesForKeys: keys,
                                                     options: [.skipsHiddenFiles]) else {
            items = []
            return
        }
        var list: [LocalFileItem] = []
        for url in urls {
            let values = try? url.resourceValues(forKeys: Set(keys))
            if values?.isDirectory == true { continue }
            list.append(LocalFileItem(url: url,
                                      size: Int64(values?.fileSize ?? 0),
                                      modified: values?.contentModificationDate ?? .distantPast))
        }
        items = list.sorted { $0.modified > $1.modified }
    }

    /// Файл пришёл от другой программы (Telegram, Safari, «Файлы»). Копируем
    /// в свою папку и сразу показываем.
    func openExternal(_ url: URL) {
        guard let item = importFile(at: url) else { return }
        pendingOpen = item
    }

    /// v6.8: текст из буфера обмена → файл в LocalFiles и сразу во встроенном
    /// просмотрщике (`aghmanager://clipboard` для команды Shortcuts в LiveContainer).
    @discardableResult
    func importClipboard() -> LocalFileItem? {
        let pb = UIPasteboard.general
        guard pb.hasStrings, let raw = pb.string, !raw.isEmpty else {
            lastError = "В буфере обмена нет текста"
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var ext = "txt"
        if (trimmed.hasPrefix("{") && trimmed.hasSuffix("}"))
            || (trimmed.hasPrefix("[") && trimmed.hasSuffix("]")) {
            ext = "json"
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        let name = "clipboard-\(f.string(from: Date())).\(ext)"
        guard let item = save(data: Data(raw.utf8), name: name) else { return nil }
        pendingOpen = item
        return item
    }

    /// Копия внешнего файла в `Documents/LocalFiles`. Одноимённый не затирается:
    /// рядом появится «config 2.conf».
    @discardableResult
    func importFile(at url: URL) -> LocalFileItem? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let fm = FileManager.default
        var target = folder.appendingPathComponent(url.lastPathComponent)
        if fm.fileExists(atPath: target.path) {
            let base = url.deletingPathExtension().lastPathComponent
            let ext = url.pathExtension
            var n = 2
            repeat {
                let name = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
                target = folder.appendingPathComponent(name)
                n += 1
            } while fm.fileExists(atPath: target.path) && n < 999
        }
        do {
            try fm.copyItem(at: url, to: target)
            lastError = nil
            reload()
            return items.first { $0.url == target }
                ?? LocalFileItem(url: target, size: 0, modified: Date())
        } catch {
            lastError = "Не удалось открыть файл: \(error.localizedDescription)"
            return nil
        }
    }

    /// Файл из буфера или «Файлов» в виде данных (например, картинка).
    @discardableResult
    func save(data: Data, name: String) -> LocalFileItem? {
        var target = folder.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: target.path) {
            let base = (name as NSString).deletingPathExtension
            let ext = (name as NSString).pathExtension
            var n = 2
            repeat {
                let candidate = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
                target = folder.appendingPathComponent(candidate)
                n += 1
            } while FileManager.default.fileExists(atPath: target.path) && n < 999
        }
        do {
            try data.write(to: target, options: .atomic)
            lastError = nil
            reload()
            return items.first { $0.url == target }
        } catch {
            lastError = "Не удалось сохранить файл: \(error.localizedDescription)"
            return nil
        }
    }

    /// Текст файла или `nil`, если внутри двоичные данные. 6 МБ — предел
    /// для редактора: больше iOS будет думать дольше, чем полезно.
    func readText(_ item: LocalFileItem) -> String? {
        guard let data = try? Data(contentsOf: item.url) else { return nil }
        guard data.count <= 6_000_000 else { return nil }
        if data.isEmpty { return "" }
        // NUL в начале файла — почти всегда двоичный: .png, .ipa, .db.
        if data.prefix(4096).contains(0) { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    func save(text: String, to item: LocalFileItem) -> Bool {
        do {
            try text.write(to: item.url, atomically: true, encoding: .utf8)
            lastError = nil
            reload()
            return true
        } catch {
            lastError = "Не удалось сохранить: \(error.localizedDescription)"
            return false
        }
    }

    func delete(_ item: LocalFileItem) {
        do {
            try FileManager.default.removeItem(at: item.url)
            lastError = nil
            reload()
        } catch {
            lastError = "Не удалось удалить: \(error.localizedDescription)"
        }
    }

    /// Переименование в той же папке. `nil` — имя занято или пустое.
    @discardableResult
    func rename(_ item: LocalFileItem, to newName: String) -> LocalFileItem? {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !clean.contains("/") else { return nil }
        let target = folder.appendingPathComponent(clean)
        guard target != item.url else { return item }
        guard !FileManager.default.fileExists(atPath: target.path) else {
            lastError = "Файл «\(clean)» уже есть"
            return nil
        }
        do {
            try FileManager.default.moveItem(at: item.url, to: target)
            lastError = nil
            reload()
            return items.first { $0.url == target }
        } catch {
            lastError = "Не удалось переименовать: \(error.localizedDescription)"
            return nil
        }
    }

    /// Иконка по расширению: конфиги и код — текстом, архивы и медиа — своими.
    static func icon(for item: LocalFileItem) -> String {
        switch item.ext {
        case "conf", "cfg", "ini", "yaml", "yml", "json", "list", "txt", "log", "md", "sh", "py", "js", "swift", "xml", "plist":
            return "doc.text"
        case "pdf":
            return "doc.richtext"
        case "png", "jpg", "jpeg", "heic", "gif", "webp":
            return "photo"
        case "mp4", "mov", "mkv", "avi":
            return "film"
        case "mp3", "flac", "m4a", "wav":
            return "music.note"
        case "zip", "tar", "gz", "7z", "rar":
            return "archivebox"
        case "ipa", "appex":
            return "shippingbox"
        default:
            return "doc"
        }
    }
}

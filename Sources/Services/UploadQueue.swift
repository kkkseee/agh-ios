import Combine
import CryptoKit
import Foundation
import SwiftUI

// MARK: - v5.2.4: очередь загрузки на SSD
//
// Съёмка пишется в свою папку внутри приложения, а не в галерею iPhone: файл
// остаётся там до тех пор, пока роутер не подтвердит, что собран целиком.
// Отправка идёт сессией кусков (`upload_begin` → `upload_chunk` × N →
// `upload_finish`): каждый кусок — отдельный запрос, поэтому большого тела
// в памяти нет ни у приложения, ни у роутера, а после обрыва связи или
// перезапуска приложения загрузка продолжается с того же смещения.

/// Одна съёмка (фото или видео), которая ждёт отправки на SSD.
struct PendingUpload: Codable, Identifiable, Hashable {
    /// Он же upload_id на роутере: по нему находится недокачанный `.part`.
    let id: String
    var name: String
    /// Папка SSD, куда файл должен лечь («Movies», «Music», «» — корень).
    var directory: String
    var size: Int64
    /// Сколько байт роутер уже принял (переживает перезапуск приложения).
    var sent: Int64
    /// «photo» или «video» — только для подписи в очереди.
    var kind: String
    var createdAt: Date
    /// Последняя ошибка: пока не пусто, очередь этот файл не трогает.
    var failed: String?
    /// Имя файла внутри папки очереди (обычно совпадает с name).
    var fileName: String

    var progress: Double {
        size > 0 ? min(1, Double(sent) / Double(size)) : 0
    }

    var isDone: Bool { size > 0 && sent >= size }

    var sentText: String {
        "\(UploadQueue.human(sent)) из \(UploadQueue.human(size))"
    }
}

/// Разбор ответов `cgi-bin/files` для сессий загрузки.
private struct UploadReply: Decodable {
    var ok: Bool?
    var error: String?
    var offset: Int64?
    var size: Int64?
    var received: Int64?
    var done: Bool?
    var gone: Bool?
    var reset: Bool?
    var max: Int64?
    var path: String?
    var sha256: String?
}

@MainActor
final class UploadQueue: ObservableObject {
    static let shared = UploadQueue()

    /// Куски по 448 КБ: uhttpd рвёт соединение на теле больше ~500 КБ.
    private static let chunkSize = 448 * 1024
    /// Сколько раз пробуем один и тот же кусок, прежде чем отложить файл.
    private static let chunkAttempts = 3

    @Published private(set) var items: [PendingUpload] = []
    @Published private(set) var current: String?
    @Published private(set) var busy = false
    @Published private(set) var lastMessage: String?
    /// Растёт после каждой успешной отправки: экран SSD обновляет список.
    @Published private(set) var finishedCount = 0

    private let folderName = "PendingUploads"
    private var running = false
    private let session: URLSession

    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 40
        cfg.timeoutIntervalForResource = 600
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpMaximumConnectionsPerHost = 1
        session = URLSession(configuration: cfg)
    }

    // MARK: - Папки очереди

    private var rootURL: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(folderName, isDirectory: true)
    }

    private var indexURL: URL { rootURL.appendingPathComponent("index.json") }

    private func fileURL(_ item: PendingUpload) -> URL {
        rootURL.appendingPathComponent(item.id, isDirectory: true)
            .appendingPathComponent(item.fileName)
    }

    // MARK: - Чтение и запись

    /// Поднимает очередь с диска. Записи без файла выбрасываются.
    /// v6.17: чтение и декод index.json и проверка файлов — в фоне, не на
    /// главном потоке на холодном старте.
    func load() async {
        let loaded = await Self.readPendingUploads(indexURL: indexURL, rootURL: rootURL)
        guard let loaded else {
            if !items.isEmpty { save() }
            return
        }
        if items != loaded { items = loaded }
    }

    /// v6.17: фоновое чтение очереди (без главного актора).
    nonisolated static func readPendingUploads(indexURL: URL, rootURL: URL) async -> [PendingUpload]? {
        guard let data = try? Data(contentsOf: indexURL),
              let saved = try? JSONDecoder().decode([PendingUpload].self, from: data)
        else { return nil }
        return saved.filter { item in
            let url = rootURL.appendingPathComponent(item.id, isDirectory: true)
                .appendingPathComponent(item.fileName)
            return FileManager.default.fileExists(atPath: url.path)
        }
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(items)
            try data.write(to: indexURL, options: .atomic)
        } catch {
            ErrorLogStore.shared.add(where_: "upload_queue_save", message: error.localizedDescription)
        }
    }

    /// Кладёт снятый файл в очередь: с этого момента он наш, а не временный.
    @discardableResult
    func enqueue(copyOf url: URL, name: String, directory: String, kind: String) throws -> PendingUpload {
        let id = Self.newID()
        let folder = rootURL.appendingPathComponent(id, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let dest = folder.appendingPathComponent(name)
        do {
            try FileManager.default.moveItem(at: url, to: dest)
        } catch {
            try FileManager.default.copyItem(at: url, to: dest)
            try? FileManager.default.removeItem(at: url)
        }
        let size: Int64
        if let attributes = try? FileManager.default.attributesOfItem(atPath: dest.path),
           let number = attributes[.size] as? NSNumber {
            size = number.int64Value
        } else {
            size = 0
        }
        let item = PendingUpload(id: id, name: name, directory: directory, size: size,
                                 sent: 0, kind: kind, createdAt: Date(), failed: nil,
                                 fileName: name)
        items.append(item)
        save()
        return item
    }

    // MARK: - Действия

    func retry(_ item: PendingUpload) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].failed = nil
        save()
    }

    func retryAll() {
        for index in items.indices where items[index].failed != nil {
            items[index].failed = nil
        }
        save()
    }

    /// Убирает файл из очереди и просит роутер выбросить недокачанный кусок.
    func cancel(_ item: PendingUpload, tools: ToolsClient) {
        try? FileManager.default.removeItem(at: fileURL(item))
        try? FileManager.default.removeItem(at: rootURL.appendingPathComponent(item.id, isDirectory: true))
        items.removeAll { $0.id == item.id }
        save()
        Task { await abort(item.id, tools: tools) }
    }

    var failureText: String? {
        items.compactMap(\.failed).first
    }

    // MARK: - Отправка

    /// Запускает очередь, если есть что отправлять и она ещё не идёт.
    func resume(tools: ToolsClient) {
        guard !running else { return }
        guard items.contains(where: { $0.failed == nil && !$0.isDone }) else { return }
        running = true
        Task { await drain(tools: tools) }
    }

    private func drain(tools: ToolsClient) async {
        busy = true
        defer {
            busy = false
            current = nil
            running = false
        }
        while let item = items.first(where: { !$0.isDone && $0.failed == nil }) {
            current = item.id
            if await send(item, tools: tools) {
                finishedCount += 1
            } else if items.contains(where: { $0.id == item.id && $0.failed != nil }) {
                // ошибка записана — идём к следующему файлу
                continue
            } else {
                break
            }
        }
    }

    /// Один файл: сессия, куски, финальная сверка. true — файл на SSD.
    private func send(_ item: PendingUpload, tools: ToolsClient, secondTry: Bool = false) async -> Bool {
        guard let base = tools.url("/cgi-bin/files") else {
            markFailed(item, "Неверный адрес роутера")
            return false
        }
        guard let handle = try? FileHandle(forReadingFrom: fileURL(item)) else {
            markFailed(item, "Файл съёмки пропал")
            return false
        }
        defer { try? handle.close() }

        // 1. Начать или продолжить сессию: роутер сам скажет, сколько принял.
        let sessionReply: UploadReply?
        do {
            sessionReply = try await beginSession(item, base: base)
        } catch {
            sessionReply = nil
        }
        guard let begin = sessionReply else {
            markFailed(item, lastMessage ?? "Роутер не принял начало загрузки")
            return false
        }
        var offset = min(begin.offset ?? 0, item.size)
        if offset >= item.size && item.size > 0 {
            // файл уже целиком на роутере — только закрыть сессию
            return await finish(item, base: base, hashed: nil)
        }
        updateSent(item, offset)

        // 2. Куски. sha256 считаем только если начали с нуля — иначе он неполный.
        var hashed: SHA256? = offset == 0 ? SHA256() : nil
        do { try handle.seek(toOffset: UInt64(offset)) } catch {
            markFailed(item, "Не удалось прочитать файл съёмки")
            return false
        }
        var restarted = false
        while offset < item.size {
            let want = Int(min(Int64(Self.chunkSize), item.size - offset))
            guard let data = try? handle.read(upToCount: want), !data.isEmpty else {
                markFailed(item, "Файл съёмки короче ожидаемого")
                return false
            }
            hashed?.update(data: data)
            do {
                let reply = try await sendChunk(item, base: base, offset: offset, data: data)
                if reply.ok == false {
                    if reply.gone == true && !restarted {
                        // Роутер потерял сессию (например, убрал старую) — начинаем заново.
                        restarted = true
                        offset = 0
                        hashed = SHA256()
                        try? handle.seek(toOffset: 0)
                        updateSent(item, 0)
                        continue
                    }
                    if let expected = reply.offset, expected != offset, expected < item.size {
                        offset = expected
                        hashed = nil
                        updateSent(item, offset)
                        try? handle.seek(toOffset: UInt64(offset))
                        continue
                    }
                    markFailed(item, reply.error ?? "Кусок не принят")
                    return false
                }
                offset = reply.offset ?? (offset + Int64(data.count))
                updateSent(item, offset)
            } catch {
                markFailed(item, NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription)
                return false
            }
        }

        // 3. Финал: размер + sha256 (если считали целиком) и атомарная замена.
        var digest: String?
        if let hashed {
            digest = hashed.finalize().map { String(format: "%02x", $0) }.joined()
        }
        if await finish(item, base: base, hashed: digest) {
            return true
        }
        if items.first(where: { $0.id == item.id })?.failed == nil {
            if !secondTry {
                // Контрольная сумма не сошлась: роутер выбросил кусок — шлём файл заново.
                return await send(item, tools: tools, secondTry: true)
            }
            markFailed(item, "Файл не сошёлся по контрольной сумме")
        }
        return false
    }

    private func beginSession(_ item: PendingUpload, base: URL) async throws -> UploadReply? {
        let body: [String: Any] = [
            "action": "upload_begin",
            "path": item.directory,
            "name": item.name,
            "size": item.size,
            "upload_id": item.id,
        ]
        for attempt in 1...Self.chunkAttempts {
            do {
                let reply = try await postJSON(base, action: "upload_begin", body: body)
                if reply.ok != false { return reply }
                // «мало места», «плохое имя» и т.п. повторять бессмысленно
                lastMessage = reply.error
                return nil
            } catch {
                lastMessage = NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription
                if attempt < Self.chunkAttempts {
                    try? await Task.sleep(nanoseconds: UInt64(attempt) * 2_000_000_000)
                }
            }
        }
        return nil
    }

    private func sendChunk(_ item: PendingUpload, base: URL, offset: Int64,
                           data: Data) async throws -> UploadReply {
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)
        components?.query = "action=upload_chunk&upload_id=\(item.id)&offset=\(offset)"
        guard let url = components?.url else { throw ToolsError.badURL }
        var lastError: Error = ToolsError.badURL
        for attempt in 1...Self.chunkAttempts {
            do {
                return try await postData(url, data: data)
            } catch {
                lastError = error
                if attempt < Self.chunkAttempts {
                    try? await Task.sleep(nanoseconds: UInt64(attempt) * 1_500_000_000)
                }
            }
        }
        throw lastError
    }

    private func finish(_ item: PendingUpload, base: URL, hashed: String?) async -> Bool {
        var body: [String: Any] = ["action": "upload_finish", "upload_id": item.id]
        if let hashed { body["sha256"] = hashed }
        do {
            let reply = try await postJSON(base, action: "upload_finish", body: body)
            if reply.ok == true {
                removeLocal(item)
                lastMessage = "На SSD: \(reply.path ?? item.name)"
                return true
            }
            if reply.reset == true {
                // sha не сошёлся: файл удалён на роутере — начнём заново с нуля.
                updateSent(item, 0)
                return false
            }
            markFailed(item, reply.error ?? "Роутер не подтвердил файл")
            return false
        } catch {
            markFailed(item, NetworkErrorFilter.quietMessage(for: error) ?? error.localizedDescription)
            return false
        }
    }

    private func abort(_ id: String, tools: ToolsClient) async {
        guard let base = tools.url("/cgi-bin/files") else { return }
        _ = try? await postJSON(base, action: "upload_abort",
                                body: ["action": "upload_abort", "upload_id": id])
    }

    // MARK: - Служебное

    private func postJSON(_ base: URL, action: String, body: [String: Any]) async throws -> UploadReply {
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)
        components?.query = "action=\(action)"
        guard let url = components?.url else { throw ToolsError.badURL }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 40
        // v6.5: загрузка файлов — это запись в `files` CGI, нужен X-AGH-Token.
        for (key, value) in AGHTokenStore.shared.headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await session.data(for: request)
        try Self.check(response, data)
        return try Self.decode(data)
    }
    private func postData(_ url: URL, data: Data) async throws -> UploadReply {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        for (key, value) in AGHTokenStore.shared.headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let (reply, response) = try await session.upload(for: request, from: data)
        try Self.check(response, reply)
        return try Self.decode(reply)
    }

    private static func check(_ response: URLResponse, _ data: Data) throws {
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ToolsError.http(http.statusCode, String(data: data.prefix(120), encoding: .utf8) ?? "")
        }
    }

    private static func decode(_ data: Data) throws -> UploadReply {
        do {
            return try JSONDecoder().decode(UploadReply.self, from: data)
        } catch {
            throw ToolsError.decoding(String(describing: error).prefix(120).description)
        }
    }

    private func updateSent(_ item: PendingUpload, _ value: Int64) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        let clamped = max(0, min(item.size, value))
        guard items[index].sent != clamped else { return }
        items[index].sent = clamped
        save()
    }

    private func markFailed(_ item: PendingUpload, _ reason: String) {
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index].failed = reason
            save()
        }
        lastMessage = reason
        ErrorLogStore.shared.add(where_: "upload_queue", message: "\(item.name): \(reason)")
    }

    private func removeLocal(_ item: PendingUpload) {
        try? FileManager.default.removeItem(at: fileURL(item))
        try? FileManager.default.removeItem(at: rootURL.appendingPathComponent(item.id, isDirectory: true))
        items.removeAll { $0.id == item.id }
        save()
    }

    private static func newID() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }

    nonisolated static func human(_ bytes: Int64) -> String {
        let value = Double(bytes)
        if value < 1024 { return "\(bytes) Б" }
        if value < 1024 * 1024 { return String(format: "%.0f КБ", value / 1024) }
        if value < 1024 * 1024 * 1024 { return String(format: "%.1f МБ", value / 1024 / 1024) }
        return String(format: "%.2f ГБ", value / 1024 / 1024 / 1024)
    }
}

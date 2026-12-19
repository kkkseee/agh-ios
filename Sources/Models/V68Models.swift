import Foundation

// MARK: - v6.8: пульт ТВ (`/cgi-bin/tv_remote`)
//
// Серверная часть — CGI на `Flint 4` (`pyatv` для Apple TV 4K и `bscpylgtv`
// для LG C3). Всё локально в домашней сети, ключи сопряжения хранятся на
// роутере; приложение только шлёт кнопки и читает статус.

/// Приложение на ТВ (запуск одной кнопкой).
struct TVRemoteApp: Decodable, Hashable {
    var id: String?
    var key: String?
    var name: String?
    var title: String?
    var app: String?
    var appId: String?
    var bundle: String?
    var bundleId: String?
    var url: String?
    var icon: String?

    /// Что отправить на роутер для запуска: bundle id / app id.
    var launchID: String {
        let candidates = [bundleId, bundle, appId, app, key, id]
        return candidates.compactMap { $0 }
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
    }

    var titleText: String {
        let t = (name ?? title ?? "").trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? launchID : t
    }
}

/// Одно ТВ в ответе CGI: Apple TV 4K или LG C3.
struct TVRemoteDevice: Decodable, Hashable {
    var id: String?
    var key: String?
    var device: String?
    var target: String?
    var name: String?
    var title: String?
    var ip: String?
    var host: String?
    var address: String?
    var paired: Bool?
    var online: Bool?
    var connected: Bool?
    var status: String?
    var state: String?
    var model: String?
    var version: String?
    var apps: [TVRemoteApp]?
    var error: String?

    var ident: String { (id ?? key ?? device ?? target ?? "").lowercased() }
    var isAppleTV: Bool { ident.contains("apple") || ident.contains("atv") }
    var isLG: Bool { ident.contains("lg") || ident.contains("webos") }

    var titleText: String {
        let t = (title ?? name ?? "").trimmingCharacters(in: .whitespaces)
        if !t.isEmpty { return t }
        if isAppleTV { return "Apple TV 4K" }
        if isLG { return "LG C3" }
        return ident.isEmpty ? "ТВ" : ident
    }

    var isOnline: Bool {
        if let online { return online }
        if let connected { return connected }
        let st = (status ?? state ?? "").lowercased()
        return st == "online" || st == "on" || st == "connected" || st == "ok"
    }

    var isPaired: Bool { paired == true }

    var appsList: [TVRemoteApp] { apps ?? [] }
}

struct TVRemoteStatusResponse: Decodable {
    var ok: Bool?
    var devices: [TVRemoteDevice]?
    var appletv: TVRemoteDevice?
    var appleTv: TVRemoteDevice?
    var lg: TVRemoteDevice?
    var tv: TVRemoteDevice?
    var error: String?
    var message: String?

    /// Все ТВ одним списком — как бы их ни прислал CGI.
    var all: [TVRemoteDevice] {
        var out: [TVRemoteDevice] = []
        var seen = Set<String>()
        func add(_ raw: TVRemoteDevice?, fallbackID: String) {
            guard var d = raw else { return }
            if d.ident.isEmpty { d.id = fallbackID }
            let key = d.ident.isEmpty ? fallbackID : d.ident
            if seen.insert(key).inserted { out.append(d) }
        }
        for d in (devices ?? []) { add(d, fallbackID: d.ident) }
        add(appletv, fallbackID: "appletv")
        add(appleTv, fallbackID: "appletv")
        add(lg, fallbackID: "lg")
        add(tv, fallbackID: "tv")
        return out
    }
}

struct TVRemoteActionResponse: Decodable {
    var ok: Bool?
    var error: String?
    var message: String?
    var prompt: String?
    var instructions: String?
    var pin: String?
    var code: String?
    var session: String?
    var state: String?
    var status: String?
    var needPin: Bool?
    var paired: Bool?
    var pairedDevices: [String]?
    var result: String?
    var device: TVRemoteDevice?
    var devices: [TVRemoteDevice]?
}

// MARK: - v6.8: скачивание видео по ссылке (`/cgi-bin/ytdl`)

struct VideoInfoEntry: Decodable, Hashable {
    var id: String?
    var title: String?
    var url: String?
    var webpageUrl: String?
    var duration: Double?
    var uploader: String?
    var thumbnail: String?
    var durationString: String?

    var ident: String {
        [id, url, webpageUrl, title].compactMap { $0 }.first { !$0.isEmpty } ?? title ?? ""
    }
}

struct VideoInfoResponse: Decodable {
    var ok: Bool?
    var url: String?
    var id: String?
    var title: String?
    var duration: Double?
    var durationString: String?
    var uploader: String?
    var channel: String?
    var thumbnail: String?
    var viewCount: Int?
    var webpageUrl: String?
    var extractor: String?
    var error: String?
    var entries: [VideoInfoEntry]?
}

struct YtdlJob: Decodable, Hashable {
    var id: String?
    var job: String?
    var jobId: String?
    var url: String?
    var title: String?
    var status: String?
    var state: String?
    var percent: Double?
    var progress: Double?
    var speed: String?
    var eta: String?
    var file: String?
    var path: String?
    var filename: String?
    var dest: String?
    var mode: String?
    var quality: String?
    var error: String?
    var message: String?
    var size: String?
    var total: Double?
    var downloaded: Double?
    var pid: Int?
    var startedAt: Int?
    var finishedAt: Int?
    var ts: Int?
    var time: String?
    var exitCode: Int?

    var ident: String {
        if let v = [id, job, jobId].compactMap({ $0 }).first(where: { !$0.isEmpty }) { return v }
        if let v = [path, file, title, url].compactMap({ $0 }).first(where: { !$0.isEmpty }) { return v }
        return "\(startedAt ?? ts ?? 0)"
    }

    var stateText: String { (status ?? state ?? "").lowercased() }

    var isActive: Bool {
        let s = stateText
        if s.contains("download") || s.contains("process") || s.contains("extract") { return true }
        return ["queued", "pending", "starting", "running", "active", "waiting"].contains(s)
    }

    var isDone: Bool {
        ["done", "finished", "complete", "completed", "ok", "success"].contains(stateText)
    }

    var isError: Bool {
        if (error?.isEmpty == false) { return true }
        if let code = exitCode, code != 0 { return true }
        return ["error", "failed", "fail", "canceled", "cancelled"].contains(stateText)
    }

    /// Процент 0…100 (сервер может отдавать `percent` или `progress` 0…1).
    var percentValue: Double? {
        if let p = percent { return min(100, max(0, p > 100 ? 100 : p)) }
        if let p = progress { return p <= 1.0 ? min(100, max(0, p * 100)) : min(100, max(0, p)) }
        return nil
    }

    var statusText: String {
        if isError { return "ошибка" }
        if isDone { return "готово" }
        if isActive {
            let s = stateText
            if s.contains("download") { return "скачивается" }
            if s.contains("extract") || s.contains("process") { return "обработка" }
            if s == "queued" || s == "pending" || s == "waiting" { return "в очереди" }
            return "в работе"
        }
        return stateText.isEmpty ? "—" : stateText
    }

    var titleText: String {
        let t = (title ?? "").trimmingCharacters(in: .whitespaces)
        if !t.isEmpty { return t }
        let p = (file ?? path ?? filename ?? "").trimmingCharacters(in: .whitespaces)
        if !p.isEmpty { return (p as NSString).lastPathComponent }
        let u = (url ?? "").trimmingCharacters(in: .whitespaces)
        return u.isEmpty ? "Загрузка" : u
    }
}

struct YtdlActionResponse: Decodable {
    var ok: Bool?
    var error: String?
    var message: String?
    var id: String?
    var jobId: String?
    var job: YtdlJob?
    var jobs: [YtdlJob]?
    var info: VideoInfoResponse?
    var status: String?
}

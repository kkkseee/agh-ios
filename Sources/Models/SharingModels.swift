import Foundation

// MARK: - v6.5: общий доступ к SSD — ссылки (`/cgi-bin/links`) и SFTPGo

/// Состояние службы Локатора на роутере (`/cgi-bin/locator?action=service`).
struct LocatorServiceState: Decodable {
    var ok: Bool?
    var running: Bool?
    var enabled: Bool?
    var action: String?
    var error: String?
}

/// Одна ссылка «поделиться файлом» (`/cgi-bin/links?action=list`).
struct FileShareLink: Decodable, Identifiable, Hashable {
    var token: String
    var path: String?
    var name: String?
    var size: Int?
    var expires: Int?
    var downloads: Int?
    var used: Int?
    var alive: Bool?
    var url: String?
    var manifest: String?
    var itms: String?

    var id: String { token }
    var fileName: String { (path as NSString?)?.lastPathComponent ?? (name ?? token) }
    var isAlive: Bool { alive ?? true }

    var expiresText: String {
        guard let expires, expires > 0 else { return "бессрочно" }
        let date = Date(timeIntervalSince1970: TimeInterval(expires))
        let left = date.timeIntervalSinceNow
        if left <= 0 { return "истекла" }
        let days = Int(left / 86_400)
        let hours = Int((left - Double(days) * 86_400) / 3600)
        return days > 0 ? "ещё \(days) дн." : "ещё \(max(hours, 1)) ч"
    }

    var downloadsText: String {
        let max = downloads ?? 0
        let used = used ?? 0
        return max > 0 ? "\(used)/\(max) скачиваний" : "\(used) скачиваний"
    }
}

struct FileShareLinks: Decodable {
    var ok: Bool?
    var host: String?
    var links: [FileShareLink]?
    var error: String?
    var token: String?
    var url: String?
    var manifest: String?
    var itms: String?
}

/// Пользователь SFTPGo (доступ к папке SSD по SFTP).
struct SftpUser: Decodable, Identifiable, Hashable {
    var name: String
    var path: String?
    var readonly: Bool?
    var disabled: Bool?
    var expires: Int?
    var managed: Bool?

    var id: String { name }
    var title: String { name }
    var folder: String { (path ?? "/").isEmpty ? "/" : (path ?? "/") }
    var permission: String { (readonly ?? true) ? "только чтение" : "чтение и запись" }

    var expiresText: String {
        guard let expires, expires > 0 else { return "бессрочно" }
        let date = Date(timeIntervalSince1970: TimeInterval(expires))
        if date.timeIntervalSinceNow <= 0 { return "истёк" }
        let days = Int(date.timeIntervalSinceNow / 86_400)
        return days > 0 ? "ещё \(days) дн." : "истекает сегодня"
    }
}

/// Ссылка SFTPGo на папку (`/share/<token>`).
struct SftpShare: Decodable, Hashable {
    var id: String?
    var name: String?
    var user: String?
    var paths: [String]?
    var expires: Int?
    var password: Bool?
    var downloads: Int?
    var token: String?
    var url: String?

    var ident: String { id ?? token ?? name ?? "share" }
    var folder: String { paths?.first ?? "/" }

    var expiresText: String {
        guard let expires, expires > 0 else { return "бессрочно" }
        let date = Date(timeIntervalSince1970: TimeInterval(expires))
        if date.timeIntervalSinceNow <= 0 { return "истекла" }
        let days = Int(date.timeIntervalSinceNow / 86_400)
        return days > 0 ? "ещё \(days) дн." : "истекает сегодня"
    }
}

extension SftpShare: Equatable {
    static func == (lhs: SftpShare, rhs: SftpShare) -> Bool { lhs.ident == rhs.ident }
}

struct SftpgoState: Decodable {
    var ok: Bool?
    var running: Bool?
    var port: Int?
    var sftpPort: Int?
    var lanExposed: Bool?
    var publicBase: String?
    var space: DiskSpace?
    var users: [SftpUser]?
    var shares: [SftpShare]?
    var usersError: String?
    var error: String?
    var name: String?
    var path: String?
    var write: Bool?
    var days: Int?
    var password: String?
    var id: String?
    var url: String?
}

/// Ответ на создание/удаление в links и sftpgo.
struct SharingActionReply: Decodable {
    var ok: Bool?
    var error: String?
    var token: String?
    var url: String?
    var itms: String?
    var name: String?
    var id: String?
    var password: String?
}

import Foundation

/// Лёгкий журнал реальных ошибок приложения (сеть, API, декодирование).
/// Держит последние 150 записей, чистит секреты, умеет отправить их на SSD
/// роутера в `.agh_logs/app_errors.log` (лимит 1 МБ на стороне роутера).
final class ErrorLogStore: ObservableObject {
    static let shared = ErrorLogStore()

    struct Entry: Identifiable, Codable, Hashable {
        var id = UUID()
        var at: Date
        var where_: String
        var message: String

        var shortTime: String {
            let f = DateFormatter()
            f.dateFormat = "dd.MM HH:mm:ss"
            return f.string(from: at)
        }

        enum CodingKeys: String, CodingKey {
            case id, at, message
            case where_ = "where"
        }
    }

    @Published private(set) var entries: [Entry] = []
    @Published private(set) var lastPushed: Date?
    @Published private(set) var lastPushCount: Int = 0

    private let key = "ghm_error_log_v1"
    private let maxEntries = 150

    private init() {
        load()
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([Entry].self, from: data) else { return }
        entries = decoded
    }

    private func save() {
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    /// Убирает из строки токены, sid, пароли и длинные случайные хвосты.
    static func sanitize(_ text: String) -> String {
        var s = text
        let rules: [(String, String)] = [
            ("(?i)(Admin-Token|sid|token|password|passwd|bearer|apikey|api_key)=[^&\\s\"']+", "$1=***"),
            ("(?i)(Authorization: ?Bearer )[A-Za-z0-9._\\-]+", "$1***"),
            ("(?i)pk_[a-z0-9]+", "pk_***")
        ]
        for (pattern, template) in rules {
            if let re = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(s.startIndex..., in: s)
                s = re.stringByReplacingMatches(in: s, range: range, withTemplate: template)
            }
        }
        if s.count > 300 { s = String(s.prefix(300)) + "…" }
        return s
    }

    /// Добавить ошибку. Одинаковые сообщения чаще раза в 30 секунд не дублируются.
    func add(where_: String, message: String) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in
                self?.add(where_: where_, message: message)
            }
            return
        }
        let clean = ErrorLogStore.sanitize(message)
        if let last = entries.last, last.where_ == where_, last.message == clean,
           Date().timeIntervalSince(last.at) < 30 {
            return
        }
        entries.append(Entry(at: Date(), where_: where_, message: clean))
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
        save()
    }

    func clear() {
        entries = []
        save()
    }

    func textDump() -> String {
        entries.map { "\($0.shortTime)  \($0.where_)  \($0.message)" }.joined(separator: "\n")
    }

    var payload: [[String: Any]] {
        entries.suffix(40).map {
            let f = ISO8601DateFormatter()
            return ["at": f.string(from: $0.at), "where": $0.where_, "message": $0.message]
        }
    }

    func markPushed(_ count: Int) {
        lastPushed = Date()
        lastPushCount = count
    }
}

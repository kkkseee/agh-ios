import SwiftUI

// MARK: - «С улицы»: общие помощники журнала
//
// v5.2.2 (build 45): отдельного окна «С улицы» в журнале больше нет — Fibeo
// попросил его убрать. Соединения клиентов xray_sr теперь живут прямо в единой
// ленте журнала (`V5JournalFeed`), а здесь осталось только то, что нужно обоим
// экранам: сверка домена с журналом AdGuard Home и время записи в поясе iPhone.

/// Сверка домена с журналом AdGuard Home: другого признака блокировки у
/// туннеля нет.
enum StreetBlockCheck {
    @MainActor
    static func blockedSet(client: AGHClient) -> Set<String> {
        blockedSet(from: client.queryLog)
    }

    /// v6.20: тот же набор по снимку живого журнала — можно звать в фоне.
    static func blockedSet(from items: [QueryLogItem]) -> Set<String> {
        Set(items.filter { $0.isBlocked }.map { $0.question.name.lowercased() })
    }

    /// v6.20: `||example.com^` блокирует и поддомены — вместо полного перебора
    /// множества (O(N) с аллокацией на каждую запись) проверяем суффиксы домена
    /// после каждой точки: `a.b.example.com` → `b.example.com`, `example.com`, `com`.
    static func isBlocked(_ domain: String, set: Set<String>) -> Bool {
        let d = domain.lowercased()
        if set.contains(d) { return true }
        var start = d.startIndex
        while start < d.endIndex, let dot = d[start...].firstIndex(of: ".") {
            let next = d.index(after: dot)
            if next < d.endIndex, set.contains(String(d[next...])) { return true }
            start = next
        }
        return false
    }
}

// MARK: - Время записи «с улицы»

extension StreetDomain {
    /// Время обращения в поясе iPhone. `ts` — настоящий epoch (CGI считает его
    /// из UTC-строки лога), поэтому он главный; `date`/`time` — только запасной
    /// путь, если роутер не прислал `ts`, и тогда они читаются как UTC.
    var localDate: Date? {
        if let stamp = ts, stamp > 0 {
            return Date(timeIntervalSince1970: TimeInterval(stamp))
        }
        guard let day = date, let clock = time else { return nil }
        let year = Calendar.current.component(.year, from: Date())
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy dd.MM HH:mm:ss"
        return f.date(from: "\(year) \(day) \(clock)")
    }

    /// «11.12 17:01:14» — как в журнале Flint 4.
    var localStamp: String {
        guard let sameDate = localDate else { return [date, time].compactMap { $0 }.joined(separator: " ") }
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "dd.MM HH:mm:ss"
        return f.string(from: sameDate)
    }

    /// Только время — для плотных строк.
    var localTime: String {
        guard let sameDate = localDate else { return time ?? "—" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "HH:mm:ss"
        return f.string(from: sameDate)
    }
}

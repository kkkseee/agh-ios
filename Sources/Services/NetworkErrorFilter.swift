import Foundation

/// Отмена задачи — не ошибка: SwiftUI гасит `.task` при уходе с экрана,
/// URLSession отвечает `URLError.cancelled`, и раньше это всплывало
/// красным баннером «отменено».
enum NetworkErrorFilter {
    static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return true }
        return false
    }

    /// Текст для баннера или nil, если ошибку показывать не нужно.
    /// Реальные ошибки (не отмена) попадают в лёгкий журнал приложения —
    /// оттуда их можно отправить на SSD роутера в «Диагностике».
    static func message(for error: Error) -> String? {
        if isCancellation(error) { return nil }
        let text = error.localizedDescription
        ErrorLogStore.shared.add(where_: "network", message: text)
        return text
    }

    /// Текст без записи в журнал (для мест, где ошибка ожидаема).
    static func quietMessage(for error: Error) -> String? {
        isCancellation(error) ? nil : error.localizedDescription
    }
}

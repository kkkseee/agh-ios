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
    static func message(for error: Error) -> String? {
        isCancellation(error) ? nil : error.localizedDescription
    }
}

import Foundation
import Network

// MARK: - v4.2.3: замер TCP-задержки прямо с iPhone

/// «Пинг» до порта без ICMP: `NWConnection` устанавливает TCP-соединение и
/// засекает время до состояния `.ready`. Работает и по Wi-Fi, и по мобильной
/// сети — то есть меряет именно тот путь, которым потом пойдёт трафик.
enum TCPPing {
    /// Миллисекунды до установки TCP-соединения; `nil` — не успели за `timeout`.
    static func measure(host: String, port: UInt16 = 443,
                        timeout: TimeInterval = 3) async -> Int? {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return nil }
        let started = Date()
        let queue = DispatchQueue(label: "agh.tcpping.\(host)", qos: .userInitiated)

        return await withCheckedContinuation { (continuation: CheckedContinuation<Int?, Never>) in
            let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
            let lock = NSLock()
            var finished = false

            func finish(_ value: Int?) {
                lock.lock()
                if finished {
                    lock.unlock()
                    return
                }
                finished = true
                lock.unlock()
                connection.stateUpdateHandler = nil
                connection.cancel()
                continuation.resume(returning: value)
            }

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    let ms = Int((Date().timeIntervalSince(started) * 1000).rounded())
                    finish(ms)
                case .failed, .cancelled:
                    finish(nil)
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { finish(nil) }
        }
    }
}

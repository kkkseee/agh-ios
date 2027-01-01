import SwiftUI
import UIKit
import QuartzCore
import Darwin

// MARK: - v6.28–6.29: лёгкий монитор фризов Журнала (CADisplayLink, 120 Гц)

/// Один зафиксированный фриз — кадр дольше бюджета 120 Гц.
struct V5LogHitchSample: Identifiable {
    let id = UUID()
    let date: Date
    let ms: Double
    /// v6.29: имя самого тяжёлого спана, завершившегося в этом кадре
    /// (`update`, `applyUpdate`, `applySnapshot`, `reconfigure`, `restoreAnchor`,
    /// `cellConfigure`, `iconLookup`, `derive`, `applyAppearance`) или `frame`.
    let spanName: String
    /// v6.29: точная длительность этого спана в миллисекундах (nil — спанов
    /// в кадре не было).
    let spanMs: Double?
    /// v6.32: ВСЕ main-thread спаны кадра (список `name:X.X`), а не только
    /// самый тяжёлый.
    let spans: [String]
    /// v6.32: фаза прокрутки в момент кадра — `drag` / `decel` / `idle`.
    let phase: String
    /// v6.32: скорость прокрутки ленты, pt/s.
    let speed: Double
    /// v6.32: contentOffset.y ленты в момент кадра.
    let offsetY: Double
    /// v6.32: реальная частота этого кадра из `targetTimestamp - timestamp`, Гц.
    let hz: Int
    /// v6.32: сколько раз пересобрался `LogV5View.body` с прошлого кадра.
    let bodyDelta: Int
    /// v6.33: кто заказал эти пересборки — `client`, `nextdns`, `derived`,
    /// `scroll`, `theme`, `tools` или `local` (внутреннее @State/действие).
    let bodyReasons: [String]
    /// v6.33: скачок ленты больше 3000 pt за кадр (тап «↑ N новых») —
    /// вместо абсурдной скорости `-1159046pt/s` показываем `jump`.
    let isJump: Bool
    /// Готовая строка причины: «applySnapshot (31.4 мс)» или «frame».
    var reason: String {
        if let spanMs, spanName != "frame" {
            return "\(spanName) (\(String(format: "%.1f", spanMs)) мс)"
        }
        return "frame"
    }

    /// v6.33: фаза + скорость (или `jump` при скачке к началу ленты).
    var motion: String {
        if isJump { return "\(phase) jump" }
        return "\(phase) \(String(format: "%.0f", speed))pt/s"
    }

    /// v6.32: подробная строка диагностики кадра для отчёта: фаза, скорость,
    /// offset, частота, `body+N(who)` (если N > 0) и все спаны кадра.
    var detail: String {
        var parts: [String] = [
            "\(motion) y=\(String(format: "%.1f", offsetY))",
            "\(hz)Гц",
        ]
        if bodyDelta > 0 {
            let who = bodyReasons.isEmpty ? "" : "(\(bodyReasons.joined(separator: ",")))"
            parts.append("body+\(bodyDelta)\(who)")
        }
        parts.append(spans.isEmpty ? "frame" : spans.joined(separator: " "))
        return parts.joined(separator: " · ")
    }
}

/// v6.29: один замер спана (≥ 2 мс) с точным временем завершения — по нему
/// кадр-фриз находит самую тяжёлую фазу.
struct V5LogSpanRecord {
    let name: String
    let ms: Double
    let endTime: CFTimeInterval
    /// v6.30: спан фоновой работы (`derive` в `Task.detached`) — не блокирует
    /// main thread и не может быть причиной фриза кадра.
    let isBackground: Bool
}

/// v6.29: потокобезопасный приёмник спанов `beginSpan`/`endSpan`: писать
/// можно и с главного актора (UIKit-лента), и из фоновой сборки `derive`.
/// Выключенный монитор не пишет ничего (проверка одного флага).
final class V5LogSpanRecorder: @unchecked Sendable {
    static let shared = V5LogSpanRecorder()
    /// Спаны короче 2 мс не записываются — не интересны и не копятся.
    static let minSpanMs: Double = 2.0
    /// Кольцевой буфер последних спанов (v6.32: 32 вместо 16 — чтобы в кадр
    /// с applySnapshot поместились все спаны, а не только последние 16).
    private static let capacity = 32

    private let lock = NSLock()
    private var enabled = false
    private var recent: [V5LogSpanRecord] = []
    private var phaseMax: [String: Double] = [:]
    private var phaseTotal: [String: Double] = [:]
    private var phaseCount: [String: Int] = [:]
    /// v6.32: число пересборок `LogV5View.body` с момента включения/сброса.
    private var bodyCount = 0
    /// v6.33: метки причин пересборок со времён последнего тика (ожидают
    /// ближайшего `noteBodyTick`) и сводка по ним для отчёта.
    private var pendingReasons: [String: Int] = [:]
    private var totalReasons: [String: Int] = [:]
    /// v6.33: история пересборок с причинами — чтобы привязать `body+N` к
    /// кадру и показать `body+2(client,derived)`.
    private var bodyEvents: [(time: CFTimeInterval, tags: [String])] = []
    private static let bodyEventCapacity = 64

    private init() {}

    var isEnabled: Bool {
        lock.lock()
        let on = enabled
        lock.unlock()
        return on
    }

    func setEnabled(_ on: Bool) {
        lock.lock()
        enabled = on
        lock.unlock()
    }

    func reset() {
        lock.lock()
        recent.removeAll()
        phaseMax.removeAll()
        phaseTotal.removeAll()
        phaseCount.removeAll()
        bodyCount = 0
        pendingReasons.removeAll()
        totalReasons.removeAll()
        bodyEvents.removeAll()
        lock.unlock()
    }

    /// v6.32: лёгкий инкремент пересборки `LogV5View.body`. Выключенный
    /// монитор ничего не пишет — одна проверка флага, без аллокаций.
    /// v6.33: сюда же привязываются накопленные метки причин (`noteBodyReason`):
    /// если меток не было — пересборка записывается как `local`.
    func noteBodyTick() {
        lock.lock()
        defer { lock.unlock() }
        guard enabled else { return }
        bodyCount += 1
        let tags: [String]
        if pendingReasons.isEmpty {
            tags = ["local"]
        } else {
            tags = pendingReasons.keys.sorted()
        }
        for tag in tags { totalReasons[tag, default: 0] += 1 }
        pendingReasons.removeAll(keepingCapacity: true)
        bodyEvents.append((CACurrentMediaTime(), tags))
        if bodyEvents.count > Self.bodyEventCapacity {
            bodyEvents.removeFirst(bodyEvents.count - Self.bodyEventCapacity)
        }
    }

    /// v6.33: метка причины пересборки `LogV5View.body` (`client`, `nextdns`,
    /// `derived`, `scroll`, `theme`, `tools`, `local`). Выключенный монитор
    /// ничего не пишет — одна проверка флага.
    func noteBodyReason(_ tag: String) {
        lock.lock()
        defer { lock.unlock() }
        guard enabled else { return }
        pendingReasons[tag, default: 0] += 1
    }

    /// v6.33: причины пересборок в интервале `(from, to]` — для `body+N(who)`.
    func bodyReasons(from: CFTimeInterval, to: CFTimeInterval) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        var out: [String] = []
        for ev in bodyEvents where ev.time > from && ev.time <= to {
            for tag in ev.tags where !out.contains(tag) { out.append(tag) }
        }
        return out
    }

    /// v6.33: сводка «источники» для отчёта: (тег, число пересборок) по убыванию.
    func reasonSummary(limit: Int = 6) -> [(tag: String, count: Int)] {
        lock.lock()
        defer { lock.unlock() }
        // v6.33: явными шагами — цепочка map/sorted/prefix/map не проходит
        // type-check в reasonable time на Xcode 26.
        var rows: [(tag: String, count: Int)] = []
        rows.reserveCapacity(totalReasons.count)
        for (tag, count) in totalReasons {
            rows.append((tag: tag, count: count))
        }
        rows.sort { (a, b) -> Bool in
            if a.count != b.count { return a.count > b.count }
            return a.tag < b.tag
        }
        if rows.count > limit { rows.removeLast(rows.count - limit) }
        return rows
    }

    /// v6.32: текущее число пересборок `LogV5View.body`.
    func bodyCountSnapshot() -> Int {
        lock.lock()
        let c = bodyCount
        lock.unlock()
        return c
    }

    func record(name: String, ms: Double, endTime: CFTimeInterval, background: Bool = false) {
        lock.lock()
        defer { lock.unlock() }
        guard enabled else { return }
        recent.append(V5LogSpanRecord(name: name, ms: ms, endTime: endTime, isBackground: background))
        if recent.count > Self.capacity { recent.removeFirst(recent.count - Self.capacity) }
        // v6.30: фоновая статистика хранится под префиксом `bg:` — в топ
        // фаз main thread она не попадает.
        let statKey = background ? "bg:\(name)" : name
        if let prev = phaseMax[statKey] {
            if ms > prev { phaseMax[statKey] = ms }
        } else {
            phaseMax[statKey] = ms
        }
        phaseTotal[statKey, default: 0] += ms
        phaseCount[statKey, default: 0] += 1
    }

    /// Самый тяжёлый спан MAIN-потока, завершившийся в интервале `(from, to]`.
    /// v6.30: фоновые спаны (`derive`) пропускаются — они не блокируют кадр.
    func heaviestSpan(from: CFTimeInterval, to: CFTimeInterval) -> V5LogSpanRecord? {
        lock.lock()
        defer { lock.unlock() }
        var best: V5LogSpanRecord?
        for s in recent where !s.isBackground && s.endTime > from && s.endTime <= to {
            if best == nil || s.ms > best!.ms { best = s }
        }
        return best
    }

    /// v6.32: ВСЕ main-thread спаны, завершившиеся в интервале `(from, to]`,
    /// в порядке завершения — для списка `name:X.X` в отчёте.
    func mainSpans(from: CFTimeInterval, to: CFTimeInterval) -> [V5LogSpanRecord] {
        lock.lock()
        defer { lock.unlock() }
        return recent.filter { !$0.isBackground && $0.endTime > from && $0.endTime <= to }
    }

    /// Топ фаз по суммарному времени: (имя, максимум, число замеров, сумма).
    /// v6.30: только main thread (без `bg:`-записей).
    func topPhases(limit: Int = 5) -> [(name: String, maxMs: Double, count: Int, totalMs: Double)] {
        lock.lock()
        defer { lock.unlock() }
        let rows = phaseTotal.compactMap { (key, total) -> (name: String, maxMs: Double, count: Int, totalMs: Double)? in
            guard !key.hasPrefix("bg:") else { return nil }
            return (name: key,
                    maxMs: phaseMax[key] ?? 0,
                    count: phaseCount[key] ?? 0,
                    totalMs: total)
        }
        return Array(rows.sorted { $0.totalMs > $1.totalMs }.prefix(limit))
    }

    /// v6.30: фоновые фазы (`derive`) — отдельный список для поля `bg:`.
    func backgroundPhases(limit: Int = 3) -> [(name: String, maxMs: Double, count: Int, totalMs: Double)] {
        lock.lock()
        defer { lock.unlock() }
        let rows = phaseTotal.compactMap { (key, total) -> (name: String, maxMs: Double, count: Int, totalMs: Double)? in
            guard key.hasPrefix("bg:") else { return nil }
            return (name: String(key.dropFirst(3)),
                    maxMs: phaseMax[key] ?? 0,
                    count: phaseCount[key] ?? 0,
                    totalMs: total)
        }
        return Array(rows.sorted { $0.totalMs > $1.totalMs }.prefix(limit))
    }
}

/// Монитор фризов на `CADisplayLink` (RunLoop `.common`): меряет реальные
/// интервалы между кадрами, пока открыт Журнал и включён тумблер
/// `showHitchLogger`. Записывает только кадры > 10.5 мс (бюджет 120 Гц =
/// 8.33 мс) в кольцевой буфер (последние 30).
///
/// v6.29: к каждому фризу прикрепляется **самый тяжёлый спан** (`beginSpan`/
/// `endSpan`), завершившийся в этом кадре, с точной длительностью в мс
/// (`18:57:52  50.0 мс  applySnapshot (31.4 мс)`). В отчёт добавлен топ-5
/// самых тяжёлых фаз. `@Published` чипа обновляется **не чаще раза в
/// секунду** (`revision`), а не на каждый фриз — монитор не пересобирает
/// SwiftUI в том же кадре и не мешает сам себе.
/// Выключен — `CADisplayLink` не создаётся вовсе (нулевая нагрузка).
@MainActor
final class V5LogHitchMonitor: NSObject, ObservableObject {
    static let shared = V5LogHitchMonitor()

    /// Порог фриза: 10.5 мс (бюджет 120 Гц — 8.33 мс, 60 Гц — 16.6 мс).
    static let thresholdMs: Double = 10.5
    /// v6.31: порог «реального» пропущенного кадра — больше 20 мс
    /// (штатные 80 Гц = 12.5 мс так не считаются).
    static let severeThresholdMs: Double = 20.0
    private static let capacity = 30
    /// v6.32: худшие реальные просадки > 20 мс за сессию (топ-10) — их не
    /// вытесняют кадры 12.5 мс от 80 Гц из кольцевого буфера `samples`.
    private static let worstCapacity = 10

    /// v6.29: единственный `@Published` — тик отрисовки чипа и листа. Меняется
    /// максимум раз в секунду и только когда поменялся totalCount/maxMs/частота.
    @Published private(set) var revision = 0

    // Рабочие значения (меняются без @Published — копятся до отрисовки).
    private(set) var samples: [V5LogHitchSample] = []
    /// v6.32: худшие просадки > 20 мс, отсортированы по убыванию `ms`.
    private(set) var worstSamples: [V5LogHitchSample] = []
    private(set) var totalCount = 0
    /// v6.31: сколько кадров дольше 20 мс (реальные пропущенные кадры).
    private(set) var severeCount = 0
    private(set) var maxMs: Double = 0
    /// Фактическая частота кадров (120 / 90 / 60 Гц) — для подписи чипа.
    private(set) var averageHz: Int = 120
    /// v6.32: частота экрана из `link.targetTimestamp - link.timestamp`.
    private(set) var screenHz: Int = 120
    private(set) var isRunning = false

    /// v6.32: контекст ленты для шапки отчёта (заполняется в applySnapshot —
    /// не в скролле; три Int без аллокаций).
    private(set) var contextRows = 0
    private(set) var contextSections = 0
    private(set) var contextTotalRows = 0

    /// v6.32: слабый указатель на ленту — из него в кадре читаются фаза,
    /// скорость и contentOffset.y (в scrollViewDidScroll ничего не делаем).
    private weak var scrollView: UIScrollView?
    private var lastScrollY: Double = 0
    private var lastBodySeen = 0

    private var link: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0
    private var lastMarkName = "frame"
    private var lastMarkTime: CFTimeInterval = 0
    private var frameCount = 0
    private var frameTimeSum: CFTimeInterval = 0
    /// v6.29: время последней публикации `revision` и флаг «есть что показать».
    private var lastFlush: CFTimeInterval = 0
    private var dirty = false

    private override init() { super.init() }

    /// v6.32: лёгкий инкремент пересборки `LogV5View.body` — безопасно звать
    /// из любого потока; при выключенном мониторе ничего не происходит.
    nonisolated static func noteBodyTick() {
        V5LogSpanRecorder.shared.noteBodyTick()
    }

    /// v6.33: метка причины пересборки `LogV5View.body` — потокобезопасно
    /// (из `.onReceive(client.objectWillChange)` и т. п.); при выключенном
    /// мониторе — одна проверка флага без аллокаций.
    nonisolated static func noteBodyReason(_ tag: String) {
        V5LogSpanRecorder.shared.noteBodyReason(tag)
    }

    /// v6.32: контекст ленты из `applySnapshot`: видимые строки, секции и
    /// всего строк (до фильтра/лимита).
    func setContext(rows: Int, sections: Int, total: Int) {
        contextRows = rows
        contextSections = sections
        contextTotalRows = total
    }

    /// v6.32: привязать ленту (UICollectionView) для чтения фазы/скорости/offset
    /// в коллбэке CADisplayLink. Слабый указатель — вью держится сама.
    func attachScrollView(_ view: UIScrollView?) {
        scrollView = view
        lastScrollY = Double(view?.contentOffset.y ?? 0)
    }

    // MARK: v6.29: парные замеры длительности фаз

    /// Начать замер участка. Выключенный монитор возвращает 0 после одной
    /// проверки флага — нулевая нагрузка. Можно звать из фона (`derive`).
    nonisolated static func beginSpan(_ name: String) -> CFTimeInterval {
        guard V5LogSpanRecorder.shared.isEnabled else { return 0 }
        return CACurrentMediaTime()
    }

    /// Закончить замер участка: спан ≥ 2 мс пишется в кольцевой буфер
    /// (последние 16) и в статистику фаз для топа отчёта.
    nonisolated static func endSpan(_ name: String, start: CFTimeInterval, background: Bool = false) {
        guard start > 0 else { return }
        let recorder = V5LogSpanRecorder.shared
        guard recorder.isEnabled else { return }
        let now = CACurrentMediaTime()
        let ms = (now - start) * 1000
        guard ms >= V5LogSpanRecorder.minSpanMs else { return }
        recorder.record(name: name, ms: ms, endTime: now, background: background)
    }

    /// Включить монитор (идемпотентно).
    func start() {
        guard link == nil else { return }
        let l = CADisplayLink(target: self, selector: #selector(tick(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        link = l
        lastTimestamp = 0
        lastMarkName = "frame"
        lastMarkTime = 0
        frameCount = 0
        frameTimeSum = 0
        lastFlush = 0
        dirty = false
        lastScrollY = Double(scrollView?.contentOffset.y ?? 0)
        lastBodySeen = V5LogSpanRecorder.shared.bodyCountSnapshot()
        V5LogSpanRecorder.shared.setEnabled(true)
        isRunning = true
    }

    /// Выключить монитор.
    func stop() {
        link?.invalidate()
        link = nil
        V5LogSpanRecorder.shared.setEnabled(false)
        isRunning = false
        lastTimestamp = 0
    }

    /// Отметить событие (оставлено для совместимости с прежними метками).
    func mark(_ name: String) {
        guard isRunning else { return }
        lastMarkName = name
        lastMarkTime = CACurrentMediaTime()
    }

    func reset() {
        samples.removeAll()
        worstSamples.removeAll()
        totalCount = 0
        severeCount = 0
        maxMs = 0
        averageHz = 120
        screenHz = 120
        frameCount = 0
        frameTimeSum = 0
        lastMarkName = "frame"
        lastMarkTime = 0
        lastFlush = 0
        dirty = false
        lastBodySeen = 0
        V5LogSpanRecorder.shared.reset()
        revision &+= 1
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        // v6.32: частота экрана — из расписания CADisplayLink (120 / 80 / 60 Гц).
        let targetInterval = link.targetTimestamp - link.timestamp
        if targetInterval > 0.0001 {
            screenHz = max(1, Int((1.0 / targetInterval).rounded()))
        }
        let frameHz = screenHz
        // v6.32: фаза, скорость и offset — из слабого указателя на ленту,
        // без DispatchQueue и @Published.
        let sv = scrollView
        let y = Double(sv?.contentOffset.y ?? 0)
        let phase: String
        if sv?.isDragging == true {
            phase = "drag"
        } else if sv?.isDecelerating == true {
            phase = "decel"
        } else {
            phase = "idle"
        }
        let bodyNow = V5LogSpanRecorder.shared.bodyCountSnapshot()
        let bodyDelta = max(0, bodyNow - lastBodySeen)
        lastBodySeen = bodyNow
        guard lastTimestamp > 0 else {
            lastTimestamp = now
            lastScrollY = y
            return
        }
        let delta = now - lastTimestamp
        let prev = lastTimestamp
        lastTimestamp = now
        // v6.33: скачок больше 3000 pt за кадр — это тап «↑ N новых»
        // (scrollToItem к началу ленты), а не прокрутка: скорость не считаем,
        // в отчёте — `jump` вместо `-1159046pt/s`.
        let dy = y - lastScrollY
        let isJump = abs(dy) > 3000
        let speed = (delta > 0 && !isJump) ? dy / delta : 0
        lastScrollY = y
        // Пришёл из фона / был сон — это не фриз прокрутки.
        if delta > 0.5 { return }
        frameCount += 1
        frameTimeSum += delta
        if frameCount >= 120 {
            let avg = frameTimeSum / Double(frameCount)
            if avg > 0 {
                let hz = Int((1.0 / avg).rounded())
                let clamped = hz >= 100 ? 120 : (hz >= 75 ? 90 : 60)
                if clamped != averageHz {
                    averageHz = clamped
                    dirty = true
                }
            }
            frameCount = 0
            frameTimeSum = 0
        }
        // v6.29: кадр дольше порога — фриз. Причина — самый тяжёлый спан,
        // завершившийся в этом кадре; если спанов не было — `frame`.
        // v6.32: сохраняем ВСЕ main-thread спаны кадра, фазу, скорость,
        // offset, реальную частоту кадра и дельту bodyCount.
        if delta * 1000 > Self.thresholdMs {
            let ms = delta * 1000
            let records = V5LogSpanRecorder.shared.mainSpans(from: prev, to: now)
            let span = records.max { $0.ms < $1.ms }
            let spans = records.map { "\($0.name):\(String(format: "%.1f", $0.ms))" }
            let reasons: [String] = bodyDelta > 0
                ? V5LogSpanRecorder.shared.bodyReasons(from: prev, to: now) : []
            let sample = V5LogHitchSample(date: Date(), ms: ms,
                                          spanName: span?.name ?? "frame",
                                          spanMs: span?.ms,
                                          spans: spans,
                                          phase: phase,
                                          speed: speed,
                                          offsetY: y,
                                          hz: frameHz,
                                          bodyDelta: bodyDelta,
                                          bodyReasons: reasons,
                                          isJump: isJump)
            samples.append(sample)
            if samples.count > Self.capacity { samples.removeFirst(samples.count - Self.capacity) }
            totalCount += 1
            if ms > Self.severeThresholdMs {
                severeCount += 1
                // v6.32: худшие > 20 мс — в отдельный топ по убыванию, чтобы
                // штатные 12.5 мс от 80 Гц не вытесняли их из буфера.
                worstSamples.append(sample)
                worstSamples.sort { $0.ms > $1.ms }
                if worstSamples.count > Self.worstCapacity {
                    worstSamples.removeLast(worstSamples.count - Self.worstCapacity)
                }
            }
            if ms > maxMs { maxMs = ms }
            dirty = true
        }
        // v6.29: публикуем не чаще раза в секунду — монитор не дёргает SwiftUI
        // на каждом фризе и не мешает сам себе во время прокрутки.
        if dirty && (lastFlush == 0 || now - lastFlush >= 1.0) {
            lastFlush = now
            dirty = false
            revision &+= 1
        }
    }

    /// Текст компактного чипа: «120Hz · 2 фриза · 18 мс».
    var chipText: String {
        if totalCount == 0 { return "\(averageHz)Hz · 0 фризов" }
        return "\(averageHz)Hz · \(totalCount) \(pluralHitches(totalCount)) · \(Int(maxMs.rounded())) мс"
    }

    private func pluralHitches(_ n: Int) -> String {
        let m10 = n % 100
        let m = n % 10
        if m10 >= 11 && m10 <= 14 { return "фризов" }
        if m == 1 { return "фриз" }
        if m >= 2 && m <= 4 { return "фриза" }
        return "фризов"
    }

    /// Текстовый отчёт для «Скопировать отчёт».
    var report: String {
        let df = Self.timeFormatter
        var lines: [String] = []
        lines.append("Монитор фризов AdGuard Home Manager 6.40")
        lines.append("Лента: видимых строк \(contextRows) · секций \(contextSections) · всего строк \(contextTotalRows)")
        if let mb = Self.footprintMB() {
            lines.append("Память процесса: \(String(format: "%.1f", mb)) МБ (phys_footprint)")
        } else {
            lines.append("Память процесса: н/д (phys_footprint)")
        }
        lines.append("Частота экрана: \(screenHz) Гц (targetTimestamp), средняя: \(averageHz) Гц")
        // v6.33: рядом с числом пересборок — кто их заказал (сводка по причинам).
        let bodyCount = V5LogSpanRecorder.shared.bodyCountSnapshot()
        let sources = V5LogSpanRecorder.shared.reasonSummary(limit: 6)
        var sourcesText = ""
        if !sources.isEmpty {
            var parts: [String] = []
            for item in sources {
                parts.append("\(item.tag):\(item.count)")
            }
            sourcesText = " · источники: " + parts.joined(separator: " ")
        }
        lines.append("Пересборок LogV5View.body: \(bodyCount)\(sourcesText)")
        lines.append("Порог: > \(String(format: "%.1f", Self.thresholdMs)) мс (бюджет 120 Гц = 8.33 мс)")
        lines.append("Всего фризов: \(totalCount), максимум: \(String(format: "%.1f", maxMs)) мс")
        lines.append("> 20 мс: \(severeCount) (реальных фризов)")
        // v6.32: сначала худшие реальные просадки > 20 мс — отдельный блок,
        // отсортированный по убыванию (12.5 мс от 80 Гц сюда не попадают).
        lines.append("Топ > 20 мс (худшие 10):")
        if worstSamples.isEmpty {
            lines.append("  нет")
        } else {
            for s in worstSamples {
                lines.append("  \(df.string(from: s.date))  \(String(format: "%5.1f", s.ms)) мс  \(s.detail)")
            }
        }
        // v6.32: потом последние 20 кадров со всеми спанами, фазой, скоростью,
        // Hz и body+N.
        let recent = Array(samples.suffix(20).reversed())
        if recent.isEmpty {
            lines.append("Последние 20: фризов нет")
        } else {
            lines.append("Последние 20:")
            for s in recent {
                lines.append("  \(df.string(from: s.date))  \(String(format: "%5.1f", s.ms)) мс  \(s.detail)")
            }
        }
        let top = V5LogSpanRecorder.shared.topPhases(limit: 5)
        if !top.isEmpty {
            let parts = top.map { "\($0.name) max \(String(format: "%.1f", $0.maxMs)) мс ×\($0.count)" }
            lines.append("Топ: " + parts.joined(separator: " · "))
        }
        // v6.30: фоновая сборка `derive` — отдельное поле, не причина фриза.
        let bg = V5LogSpanRecorder.shared.backgroundPhases(limit: 3)
        if !bg.isEmpty {
            let parts = bg.map { "\($0.name) max \(String(format: "%.1f", $0.maxMs)) мс ×\($0.count)" }
            lines.append("bg: " + parts.joined(separator: " · "))
        }
        return lines.joined(separator: "\n")
    }

    /// v6.32: текущая память процесса (`phys_footprint` из `task_vm_info`) в МБ.
    /// Снимается только в момент копирования отчёта — не в кадре.
    private static func footprintMB() -> Double? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size
                                            / MemoryLayout<natural_t>.size)
        let kr: kern_return_t = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }
        return Double(info.phys_footprint) / 1_048_576.0
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss"
        return f
    }()
}

// MARK: - Компактный чип в левом нижнем углу Журнала

@MainActor
struct V5LogHitchChip: View {
    @ObservedObject private var monitor = V5LogHitchMonitor.shared
    let accent: Color
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 4) {
                Image(systemName: "speedometer")
                    .font(.system(size: 10.5, weight: .bold))
                Text(monitor.chipText)
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .lineLimit(1)
            }
            .foregroundStyle(monitor.totalCount > 0 ? Color.orange : Color.secondary)
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(Color(uiColor: .secondarySystemGroupedBackground).opacity(0.92), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.7))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Монитор фризов: \(monitor.chipText). Открыть отчёт")
    }
}

// MARK: - Лист монитора фризов

@MainActor
struct V5LogHitchSheet: View {
    @ObservedObject private var monitor = V5LogHitchMonitor.shared
    @Environment(\.dismiss) private var dismiss
    let accent: Color
    @State private var copied = false

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Монитор фризов")
                        .font(.system(size: 18, weight: .bold))
                    Text("Порог > \(String(format: "%.1f", V5LogHitchMonitor.thresholdMs)) мс · всего \(monitor.totalCount) · макс \(String(format: "%.1f", monitor.maxMs)) мс")
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Готово") {
                    Haptics.tap()
                    dismiss()
                }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(accent)
            }
            .padding(.top, 14)

            if monitor.samples.isEmpty {
                Spacer()
                Text("Фризов нет — кадры в пределах бюджета 120 Гц.")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                NativeScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(monitor.samples.reversed())) { s in
                            HStack(spacing: 10) {
                                Text(Self.time.string(from: s.date))
                                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 64, alignment: .leading)
                                Text(String(format: "%.1f мс", s.ms))
                                    .font(.system(size: 12.5, weight: .bold).monospacedDigit())
                                    .foregroundStyle(s.ms > 24 ? Color.red : Color.orange)
                                    .frame(width: 74, alignment: .trailing)
                                Text(s.reason)
                                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 7)
                            Divider().opacity(0.3)
                        }
                    }
                }
            }

            HStack(spacing: 10) {
                Button {
                    Haptics.tap()
                    monitor.reset()
                    copied = false
                } label: {
                    Text("Сбросить")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(Color.primary.opacity(0.08),
                                    in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    Haptics.success()
                    UIPasteboard.general.string = monitor.report
                    copied = true
                } label: {
                    Text(copied ? "Скопировано" : "Скопировать отчёт")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(accent,
                                    in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(.bottom, 12)
        }
        .padding(.horizontal, 16)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private static let time: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss"
        return f
    }()
}

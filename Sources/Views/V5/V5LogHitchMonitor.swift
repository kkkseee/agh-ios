import SwiftUI
import UIKit
import QuartzCore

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
    /// Готовая строка причины: «applySnapshot (31.4 мс)» или «frame».
    var reason: String {
        if let spanMs, spanName != "frame" {
            return "\(spanName) (\(String(format: "%.1f", spanMs)) мс)"
        }
        return "frame"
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
    /// Кольцевой буфер последних спанов.
    private static let capacity = 16

    private let lock = NSLock()
    private var enabled = false
    private var recent: [V5LogSpanRecord] = []
    private var phaseMax: [String: Double] = [:]
    private var phaseTotal: [String: Double] = [:]
    private var phaseCount: [String: Int] = [:]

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
        lock.unlock()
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

    /// v6.29: единственный `@Published` — тик отрисовки чипа и листа. Меняется
    /// максимум раз в секунду и только когда поменялся totalCount/maxMs/частота.
    @Published private(set) var revision = 0

    // Рабочие значения (меняются без @Published — копятся до отрисовки).
    private(set) var samples: [V5LogHitchSample] = []
    private(set) var totalCount = 0
    /// v6.31: сколько кадров дольше 20 мс (реальные пропущенные кадры).
    private(set) var severeCount = 0
    private(set) var maxMs: Double = 0
    /// Фактическая частота кадров (120 / 90 / 60 Гц) — для подписи чипа.
    private(set) var averageHz: Int = 120
    private(set) var isRunning = false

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
        totalCount = 0
        severeCount = 0
        maxMs = 0
        averageHz = 120
        frameCount = 0
        frameTimeSum = 0
        lastMarkName = "frame"
        lastMarkTime = 0
        lastFlush = 0
        dirty = false
        V5LogSpanRecorder.shared.reset()
        revision &+= 1
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        guard lastTimestamp > 0 else {
            lastTimestamp = now
            return
        }
        let delta = now - lastTimestamp
        let prev = lastTimestamp
        lastTimestamp = now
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
        if delta * 1000 > Self.thresholdMs {
            let ms = delta * 1000
            let span = V5LogSpanRecorder.shared.heaviestSpan(from: prev, to: now)
            let sample = V5LogHitchSample(date: Date(), ms: ms,
                                          spanName: span?.name ?? "frame",
                                          spanMs: span?.ms)
            samples.append(sample)
            if samples.count > Self.capacity { samples.removeFirst(samples.count - Self.capacity) }
            totalCount += 1
            if ms > Self.severeThresholdMs { severeCount += 1 }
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
        lines.append("Монитор фризов AdGuard Home Manager 6.31")
        lines.append("Порог: > \(String(format: "%.1f", Self.thresholdMs)) мс (бюджет 120 Гц = 8.33 мс)")
        lines.append("Всего фризов: \(totalCount), максимум: \(String(format: "%.1f", maxMs)) мс")
        lines.append("> 20 мс: \(severeCount) (реальных фризов)")
        if samples.isEmpty {
            lines.append("Фризов нет.")
        } else {
            lines.append("Последние \(samples.count):")
            for s in samples.reversed() {
                lines.append("  \(df.string(from: s.date))  \(String(format: "%5.1f", s.ms)) мс  \(s.reason)")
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
                ScrollView {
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

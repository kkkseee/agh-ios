import SwiftUI
import UIKit
import QuartzCore

// MARK: - v6.28: лёгкий монитор фризов Журнала (CADisplayLink, 120 Гц)

/// Один зафиксированный фриз — кадр дольше бюджета 120 Гц.
struct V5LogHitchSample: Identifiable {
    let id = UUID()
    let date: Date
    let ms: Double
    /// Последнее отмеченное событие перед фризом: `update`, `applySnapshot`,
    /// `derive`, `cellConfigure`, `reconfigure`, `scrollPhase`, `restoreAnchor`,
    /// `icon`, `scrollToTop`… или `frame` — если меток в этом кадре не было.
    let reason: String
}

/// Монитор фризов на `CADisplayLink` (RunLoop `.common`): меряет реальные
/// интервалы между кадрами, пока открыт Журнал и включён тумблер
/// `showHitchLogger`. Записывает только кадры > 10.5 мс (бюджет 120 Гц =
/// 8.33 мс) в кольцевой буфер (последние 30) с названием последнего события
/// (`mark`), чтобы было видно, что именно вызвало задержку.
/// Выключен — `CADisplayLink` не создаётся вовсе (нулевая нагрузка).
@MainActor
final class V5LogHitchMonitor: NSObject, ObservableObject {
    static let shared = V5LogHitchMonitor()

    /// Порог фриза: 10.5 мс (бюджет 120 Гц — 8.33 мс, 60 Гц — 16.6 мс).
    static let thresholdMs: Double = 10.5
    private static let capacity = 30

    @Published private(set) var samples: [V5LogHitchSample] = []
    @Published private(set) var totalCount = 0
    @Published private(set) var maxMs: Double = 0
    /// Фактическая частота кадров (120 / 90 / 60 Гц) — для подписи чипа.
    @Published private(set) var averageHz: Int = 120
    @Published private(set) var isRunning = false

    private var link: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0
    private var lastMarkName = "frame"
    private var lastMarkTime: CFTimeInterval = 0
    private var frameCount = 0
    private var frameTimeSum: CFTimeInterval = 0

    private override init() { super.init() }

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
        isRunning = true
    }

    /// Выключить монитор.
    func stop() {
        link?.invalidate()
        link = nil
        isRunning = false
        lastTimestamp = 0
    }

    /// Отметить событие, которое может вызвать задержку кадра.
    func mark(_ name: String) {
        guard isRunning else { return }
        lastMarkName = name
        lastMarkTime = CACurrentMediaTime()
    }

    func reset() {
        samples.removeAll()
        totalCount = 0
        maxMs = 0
        frameCount = 0
        frameTimeSum = 0
        lastMarkName = "frame"
        lastMarkTime = 0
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
                averageHz = hz >= 100 ? 120 : (hz >= 75 ? 90 : 60)
            }
            frameCount = 0
            frameTimeSum = 0
        }
        guard delta * 1000 > Self.thresholdMs else { return }
        let ms = delta * 1000
        let reason = lastMarkTime >= prev ? lastMarkName : "frame"
        let sample = V5LogHitchSample(date: Date(), ms: ms, reason: reason)
        samples.append(sample)
        if samples.count > Self.capacity { samples.removeFirst(samples.count - Self.capacity) }
        totalCount += 1
        if ms > maxMs { maxMs = ms }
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
        lines.append("Монитор фризов AdGuard Home Manager 6.28")
        lines.append("Порог: > \(Int(Self.thresholdMs)) мс (бюджет 120 Гц = 8.33 мс)")
        lines.append("Всего фризов: \(totalCount), максимум: \(String(format: "%.1f", maxMs)) мс")
        if samples.isEmpty {
            lines.append("Фризов нет.")
        } else {
            lines.append("Последние \(samples.count):")
            for s in samples.reversed() {
                lines.append("  \(df.string(from: s.date))  \(String(format: "%5.1f", s.ms)) мс  \(s.reason)")
            }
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
                    Text("Порог > \(Int(V5LogHitchMonitor.thresholdMs)) мс · всего \(monitor.totalCount) · макс \(String(format: "%.1f", monitor.maxMs)) мс")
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

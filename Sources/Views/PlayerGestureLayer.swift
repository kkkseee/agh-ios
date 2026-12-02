import AVFoundation
import MediaPlayer
import SwiftUI
import UIKit

// MARK: - Системная громкость

/// Громкость iPhone для свайпа справа: у MPVolumeView нет публичного API,
/// поэтому держим его скрытый экземпляр и двигаем внутренний ползунок.
final class SystemVolume {
    static let shared = SystemVolume()

    private let volumeView = MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 40, height: 40))
    private weak var cachedSlider: UISlider?

    private var slider: UISlider? {
        if let cachedSlider { return cachedSlider }
        return volumeView.subviews.compactMap { $0 as? UISlider }.first
    }

    func attach() {
        guard slider == nil || slider?.window == nil else { return }
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
              let window = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first
        else { return }
        if volumeView.superview == nil {
            volumeView.alpha = 0.01
            window.addSubview(volumeView)
        }
        cachedSlider = volumeView.subviews.compactMap { $0 as? UISlider }.first
    }

    var value: Float {
        attach()
        return slider?.value ?? 0.5
    }

    func set(_ newValue: Float) {
        attach()
        slider?.value = max(0, min(1, newValue))
    }
}

// MARK: - Жесты поверх видео

/// Слой управления видео как в Infuse: свайп по левой половине — яркость,
/// по правой — громкость, по горизонтали — перемотка, двойной тап — ±10 с,
/// удержание — 2x. Кнопка замка защищает от случайных касаний.
struct PlayerGestureLayer: View {
    var position: Double
    var duration: Double
    var onSeek: (Double) -> Void
    var onHold: (Bool) -> Void
    @Binding var locked: Bool

    @State private var hud: String?
    @State private var hudTask: Task<Void, Never>?
    @State private var dragActive = false
    @State private var startBrightness: CGFloat = 0
    @State private var startVolume: Float = 0
    @State private var startSeek: Double = 0
    @State private var seekTarget: Double = 0

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .center) {
                if !locked {
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(drag(in: geo.size))
                        .simultaneousGesture(
                            SpatialTapGesture(count: 2).onEnded { value in
                                handleDoubleTap(value.location, in: geo.size)
                            }
                        )
                        .simultaneousGesture(
                            LongPressGesture(minimumDuration: 0.5)
                                .onEnded { _ in
                                    Haptics.select()
                                    onHold(true)
                                    flash("2× скорость")
                                }
                        )
                }

                if let hud {
                    Text(hud)
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.black.opacity(0.6), in: Capsule())
                        .transition(.opacity)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private func drag(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 16)
            .onChanged { value in
                if !dragActive {
                    dragActive = true
                    startBrightness = UIScreen.main.brightness
                    startVolume = SystemVolume.shared.value
                    startSeek = position
                    seekTarget = position
                }
                let dx = value.translation.width
                let dy = value.translation.height
                if abs(dx) > abs(dy) {
                    guard duration > 0 else { return }
                    let delta = Double(dx / max(1, size.width)) * 120
                    seekTarget = max(0, min(duration, startSeek + delta))
                    hud = clockText(seekTarget)
                } else if value.startLocation.x < size.width / 2 {
                    let delta = -dy / max(1, size.height)
                    UIScreen.main.brightness = max(0.02, min(1, startBrightness + delta))
                    hud = "Яркость \(Int(UIScreen.main.brightness * 100))%"
                } else {
                    let delta = Float(-dy / max(1, size.height))
                    SystemVolume.shared.set(startVolume + delta)
                    hud = "Громкость \(Int(SystemVolume.shared.value * 100))%"
                }
            }
            .onEnded { value in
                let dx = value.translation.width
                let dy = value.translation.height
                if abs(dx) > abs(dy), duration > 0 {
                    onSeek(seekTarget)
                    Haptics.tap()
                }
                dragActive = false
                hideHudSoon()
                _ = dy
            }
    }

    private func handleDoubleTap(_ location: CGPoint, in size: CGSize) {
        let step: Double = location.x < size.width / 2 ? -10 : 10
        onSeek(max(0, position + step))
        flash(step > 0 ? "+10 с" : "−10 с")
        Haptics.tap()
    }

    private func clockText(_ seconds: Double) -> String {
        let total = Int(max(0, seconds))
        return "\(total / 60):\(String(format: "%02d", total % 60))"
    }

    private func flash(_ text: String) {
        withAnimation(.easeOut(duration: 0.15)) { hud = text }
        hideHudSoon()
    }

    private func hideHudSoon() {
        hudTask?.cancel()
        hudTask = Task {
            try? await Task.sleep(nanoseconds: 1_100_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { hud = nil }
        }
    }
}

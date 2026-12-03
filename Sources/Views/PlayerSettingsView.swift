import SwiftUI
import UIKit

/// «Настройки воспроизведения» — шторка в стиле самого плеера (v4.0).
/// Без пауз, Автомикс, плавный переход 0–12 с, музыка нон-стоп и звуковой отклик.
struct PlayerSettingsSheet: View {
    @ObservedObject private var player = MediaPlayer.shared
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    private var tint: Color { theme.button ?? theme.accent ?? Color(red: 0.62, green: 0.44, blue: 0.98) }

    var body: some View {
        NavigationStack {
            ZStack {
                AuroraBackground(accent: tint).ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 12) {
                        header
                        transitionsCard
                        playbackCard
                        lyricsSyncCard
                        footer
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 28)
                }
            }
            .navigationTitle("Настройки воспроизведения")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Готово") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(tint.opacity(0.18))
                    .frame(width: 40, height: 40)
                Image(systemName: "waveform.badge.magnifyingglass")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(tint)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Как играет музыка")
                    .font(.system(size: 14, weight: .semibold))
                Text("Переходы, очередь и отклик на кнопки")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(12)
        .glassCard(corner: 16, padding: 0)
    }

    private var transitionsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Переходы между треками", icon: "arrow.left.arrow.right")

            toggleRow(title: "Без пауз",
                      subtitle: "Предзагрузка следующего трека — тишины на стыке нет",
                      icon: "hourglass",
                      isOn: $player.gapless)

            Divider().opacity(0.35)

            toggleRow(title: "Автомикс",
                      subtitle: "Плавные переходы и пропуск тишины на стыках",
                      icon: "wand.and.stars",
                      isOn: $player.automix)

            Divider().opacity(0.35)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("Плавный переход между треками", systemImage: "slider.horizontal.3")
                        .font(.system(size: 12.5, weight: .medium))
                    Spacer()
                    Text(player.crossfadeSeconds == 0 ? "Выкл."
                         : "\(player.crossfadeSeconds) сек")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(player.crossfadeSeconds == 0 ? Color.secondary : tint)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(tint.opacity(player.crossfadeSeconds == 0 ? 0 : 0.14),
                                    in: Capsule())
                }
                Slider(value: Binding(
                    get: { Double(player.crossfadeSeconds) },
                    set: { player.crossfadeSeconds = Int($0.rounded()) }
                ), in: 0...12, step: 1)
                .tint(tint)
                .onChange(of: player.crossfadeSeconds) { _, _ in Haptics.select() }
                HStack {
                    Text("0").font(.system(size: 9)).foregroundStyle(.tertiary)
                    Spacer()
                    Text("Кроссфейд: трек затухает, следующий уже играет")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                    Spacer()
                    Text("12").font(.system(size: 9)).foregroundStyle(.tertiary)
                }
            }
        }
        .padding(13)
        .glassCard(corner: 16, padding: 0)
    }

    private var playbackCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Настройки воспроизведения", icon: "play.circle")

            toggleRow(title: "Музыка нон-стоп",
                      subtitle: "Когда папка закончилась — добирает похожие треки с SSD",
                      icon: "infinity",
                      isOn: $player.nonStop)

            Divider().opacity(0.35)

            toggleRow(title: "Звуковой отклик",
                      subtitle: "Мягкий сигнал при смене трека в наушниках",
                      icon: "headphones",
                      isOn: $player.soundFeedback)
        }
        .padding(13)
        .glassCard(corner: 16, padding: 0)
    }

    /// v4.1.6: «Синхронизация текста» — единственное честное место подстройки.
    /// Шаг 0,1 с, диапазон −3…+3 с, значение сохраняется в UserDefaults.
    private var lyricsSyncCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Синхронизация текста", icon: "text.alignleft")

            HStack(spacing: 8) {
                stepButton("−0,1 с", icon: "minus") { player.nudgeLyrics(by: -0.1) }
                Spacer(minLength: 4)
                VStack(spacing: 1) {
                    Text(offsetText)
                        .font(.system(size: 19, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(isNeutralOffset ? Color.primary : tint)
                        .contentTransition(.numericText())
                    Text(isNeutralOffset ? "строго по таймкодам" : "сдвиг текста")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                stepButton("+0,1 с", icon: "plus") { player.nudgeLyrics(by: 0.1) }
            }

            Slider(value: Binding(
                get: { player.lyricsOffset },
                set: { player.lyricsOffset = ($0 * 10).rounded() / 10 }
            ), in: -3...3, step: 0.1)
            .tint(tint)

            HStack {
                Text("−3 с").font(.system(size: 9)).foregroundStyle(.tertiary)
                Spacer()
                Text("текст спешит ←  →  текст отстаёт")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                Spacer()
                Text("+3 с").font(.system(size: 9)).foregroundStyle(.tertiary)
            }

            HStack(alignment: .top, spacing: 8) {
                Text("Если слова убегают вперёд голоса — сдвигай вправо, если отстают — влево. Сдвиг действует на все песни.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button {
                    player.resetLyricsOffset()
                    Haptics.select()
                } label: {
                    Text("Сброс")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(isNeutralOffset ? Color.secondary : tint)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(tint.opacity(isNeutralOffset ? 0 : 0.14), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(isNeutralOffset)
            }
        }
        .padding(13)
        .glassCard(corner: 16, padding: 0)
    }

    private var isNeutralOffset: Bool { abs(player.lyricsOffset) < 0.05 }

    /// «0,0 с» / «+0,3 с» / «−1,2 с» — с запятой, как принято в русском.
    private var offsetText: String {
        let value = player.lyricsOffset
        if abs(value) < 0.05 { return "0,0 с" }
        return String(format: "%+.1f с", value).replacingOccurrences(of: ".", with: ",")
    }

    private func stepButton(_ title: String, icon: String,
                            action: @escaping () -> Void) -> some View {
        Button {
            action()
            Haptics.select()
        } label: {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 9, weight: .bold))
                Text(title)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(tint.opacity(0.14), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Image(systemName: "hand.tap.fill")
                .font(.system(size: 9, weight: .bold))
            Text("Тактильный отклик включён на всех кнопках плеера и на ползунке перемотки.")
                .font(.system(size: 9.5))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(.tertiary)
        .padding(.horizontal, 4)
    }

    private func sectionTitle(_ text: String, icon: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(tint)
            Text(text.uppercased())
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(.secondary)
            Spacer()
        }
    }

    private func toggleRow(title: String, subtitle: String, icon: String,
                           isOn: Binding<Bool>) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 22)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                Text(subtitle)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(tint)
                .onChange(of: isOn.wrappedValue) { _, _ in Haptics.select() }
        }
    }
}

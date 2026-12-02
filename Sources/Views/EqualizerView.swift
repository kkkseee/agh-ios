import SwiftUI

/// 10-полосный эквалайзер в стиле «Настроек звука»: пресеты и ручные полосы.
struct EqualizerView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var theme: ThemeSettings
    @ObservedObject private var eq = AudioEqualizer.shared

    private var accent: Color { theme.button ?? theme.accent ?? Color(red: 0.20, green: 0.66, blue: 0.72) }

    private func bandTitle(_ index: Int) -> String {
        let hz = AudioEqualizer.bands[index]
        if hz >= 1000 {
            let value = hz / 1000
            return value == value.rounded() ? "\(Int(value))к" : String(format: "%.1fк", value)
        }
        return "\(Int(hz))"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Toggle(isOn: $eq.enabled) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Эквалайзер")
                                .font(.system(size: 14, weight: .semibold))
                            Text("Звук обрабатывается на iPhone после декодера — качество FLAC не меняется")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .tint(accent)

                    Toggle(isOn: $eq.normalize) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Выравнивание громкости")
                                .font(.system(size: 14, weight: .semibold))
                            Text("Тихие треки громче, громкие — без перегруза (как ReplayGain)")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .tint(accent)

                    if eq.enabled {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Пресет")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.secondary)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                                ForEach(AudioEqualizer.Preset.allCases) { preset in
                                    Button {
                                        Haptics.select()
                                        eq.preset = preset
                                    } label: {
                                        Text(preset.rawValue)
                                            .font(.system(size: 11.5, weight: eq.preset == preset ? .semibold : .regular))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 7)
                                            .frame(maxWidth: .infinity)
                                            .foregroundStyle(eq.preset == preset ? accent : Color.primary.opacity(0.8))
                                            .glassPill(tint: accent, active: eq.preset == preset)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Полосы")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("±12 дБ")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                            }
                            ForEach(0..<10, id: \.self) { index in
                                HStack(spacing: 8) {
                                    Text(bandTitle(index))
                                        .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .frame(width: 34, alignment: .leading)
                                    Slider(value: Binding(
                                        get: { Double(eq.gains.indices.contains(index) ? eq.gains[index] : 0) },
                                        set: { value in eq.setGain(Float(value), at: index) }
                                    ), in: -12...12, step: 0.5)
                                    .tint(accent)
                                    Text(String(format: "%+.1f", Double(eq.gains.indices.contains(index) ? eq.gains[index] : 0)))
                                        .font(.system(size: 10, design: .rounded).monospacedDigit())
                                        .foregroundStyle(accent)
                                        .frame(width: 38, alignment: .trailing)
                                }
                            }
                            Button {
                                Haptics.tap()
                                eq.reset()
                            } label: {
                                Text("Сбросить полосы")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(accent)
                            }
                            .padding(.top, 2)
                        }
                        .padding(12)
                        .glassCard(corner: 16, padding: 0)

                        Text("Переключение полос перезапускает текущий трек с того же места — это нормально: AVPlayer пересобирает звуковой микс.")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Text("Эквалайзер действует на музыку (SSD и Navidrome). Видео идёт через VLC без обработки.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                .padding(16)
            }
            .background {
                ZStack {
                    Color(.systemGroupedBackground)
                    AuroraBackground(accent: accent).opacity(0.5)
                }
                .ignoresSafeArea()
            }
            .presentationBackground(Color(.systemGroupedBackground))
            .navigationTitle("Эквалайзер")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Закрыть") { dismiss() } }
            }
        }
    }
}

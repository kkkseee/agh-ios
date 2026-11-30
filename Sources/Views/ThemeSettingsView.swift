import SwiftUI

/// Экран «Оформление»: режим темы, цвет акцента, кнопок и текста.
/// Открывается и из настроек AdGuard Home, и из настроек NextDNS.
struct ThemeSettingsView: View {
    @EnvironmentObject var theme: ThemeSettings

    var body: some View {
        Form {
            Section {
                Picker("Режим", selection: Binding(
                    get: { theme.mode },
                    set: { theme.mode = $0 }
                )) {
                    ForEach(AppThemeMode.allCases) { m in
                        Text(m.title).tag(m)
                    }
                }
                .pickerStyle(.segmented)

                HStack(spacing: 8) {
                    ForEach(AppThemeMode.allCases) { m in
                        Label(m.title, systemImage: m.icon)
                            .font(.caption2)
                            .foregroundStyle(theme.mode == m ? Color.accentColor : Color.secondary)
                    }
                }

                Button("Тема как в iPhone") {
                    theme.mode = .system
                }
                .font(.caption)
            } header: {
                Text("Тема")
            } footer: {
                Text("«Системная» — светлая или тёмная, как выбрано в iPhone (в том числе автоматически по расписанию).")
            }

            Section {
                colorRow(title: "Цвет акцента",
                         hint: "Вкладки, переключатель источника, ссылки и заголовки",
                         hex: Binding(get: { theme.accentHex }, set: { theme.accentHex = $0 }),
                         fallback: Color(red: 0.41, green: 0.76, blue: 0.49))

                colorRow(title: "Цвет кнопок",
                         hint: "Кнопки, тумблеры и сегменты внутри экранов",
                         hex: Binding(get: { theme.buttonHex }, set: { theme.buttonHex = $0 }),
                         fallback: Color(red: 0.20, green: 0.60, blue: 0.98))

                colorRow(title: "Цвет текста",
                         hint: "Основной текст; вторичный подстраивается сам",
                         hex: Binding(get: { theme.textHex }, set: { theme.textHex = $0 }),
                         fallback: .primary)
            } header: {
                Text("Цвета")
            } footer: {
                Text("Пустой цвет (кнопка «Сбросить») — цвет по умолчанию: свой для каждого источника (AdGuard Home, NextDNS, Роутер).")
            }

            Section {
                Button(role: .destructive) {
                    theme.resetColors()
                } label: {
                    Label("Сбросить цвета", systemImage: "arrow.uturn.backward")
                }
                .disabled(!theme.hasCustomColors)
            }

            Section {
                preview
            } header: {
                Text("Как выглядит")
            }
        }
        .navigationTitle("Оформление")
    }

    private func colorRow(title: String, hint: String, hex: Binding<String>, fallback: Color) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(hint)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !hex.wrappedValue.isEmpty {
                Button {
                    hex.wrappedValue = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            ColorPicker("", selection: Binding(
                get: { Color(hexString: hex.wrappedValue) ?? fallback },
                set: { hex.wrappedValue = $0.hexString }
            ), supportsOpacity: false)
            .labelsHidden()
        }
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Заголовок")
                .font(.headline)
                .foregroundStyle(theme.text ?? .primary)
            Text("Обычный текст и пояснение под ним")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Button("Кнопка") {}
                    .buttonStyle(.borderedProminent)
                    .tint(theme.button)
                Button("Вторая") {}
                    .buttonStyle(.bordered)
                    .tint(theme.button)
            }
            ProgressView(value: 0.6)
                .tint(theme.accent)
        }
        .padding(.vertical, 4)
    }
}

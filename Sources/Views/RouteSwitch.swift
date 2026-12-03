import SwiftUI

// MARK: - v4.2.0: бейдж «Дом / Tailscale» и выбор маршрута

/// Компактный индикатор на главном экране: одним взглядом видно, через какой
/// адрес приложение говорит с роутером. Нажатие открывает настройки маршрута.
struct RouteBadge: View {
    @EnvironmentObject var route: RouteManager
    @EnvironmentObject var theme: ThemeSettings
    @State private var showSheet = false

    private var tint: Color {
        switch route.active {
        case .home: return .green
        case .tailscale: return .purple
        case .unknown: return .orange
        }
    }

    var body: some View {
        Button {
            Haptics.tap()
            showSheet = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: route.active.icon)
                    .font(.system(size: 10, weight: .bold))
                Text(route.title)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                if route.mode == .auto {
                    Text("авто")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                if route.isResolving {
                    ProgressView()
                        .scaleEffect(0.45)
                        .frame(width: 9, height: 9)
                } else {
                    Circle()
                        .fill(route.reachable ? Color.green : Color.orange)
                        .frame(width: 5, height: 5)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .foregroundStyle(tint)
            .glassPill(tint: tint, active: false)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Маршрут: \(route.title), \(route.host)")
        .sheet(isPresented: $showSheet) {
            RouteSettingsSheet()
                .environmentObject(route)
                .environmentObject(theme)
        }
    }
}

/// Шторка настроек маршрута: Авто / Дом / Tailscale, проверка и адрес ПК.
struct RouteSettingsSheet: View {
    @EnvironmentObject var route: RouteManager
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var pcAddress = ""
    @State private var testing = false

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(RouteMode.allCases) { item in
                        Button {
                            Task { await route.setMode(item) }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: item.icon)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(route.mode == item ? accent : .secondary)
                                    .frame(width: 18)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(.primary)
                                    Text(item.subtitle)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if route.mode == item {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(accent)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("Маршрут")
                } footer: {
                    Text("«Авто» проверяет домашний Wi-Fi (1,2 с) и Tailscale (2,5 с) при запуске, при выходе из фона и при смене сети — и переключает все адреса сам.")
                        .font(.caption2)
                }

                Section("Сейчас") {
                    row("Адрес", route.host)
                    row("Режим", route.mode.title)
                    row("Состояние", route.reachable ? "отвечает" : "не отвечает")
                    row("Проверено", timeText)
                    Button {
                        Haptics.tap()
                        testing = true
                        Task {
                            await route.resolve(force: true)
                            testing = false
                        }
                    } label: {
                        HStack {
                            Label("Проверить снова", systemImage: "arrow.clockwise")
                            Spacer()
                            if testing { ProgressView().scaleEffect(0.7) }
                        }
                    }
                    .disabled(testing)
                }

                Section {
                    TextField("100.x.y.z", text: $pcAddress)
                        .font(.system(size: 13, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.numbersAndPunctuation)
                    Button("Сохранить адрес") {
                        route.setPCTailscaleAddress(pcAddress)
                        pcAddress = route.pcTailscaleAddress()
                        Haptics.success()
                    }
                    if !route.pcTailscaleAddress().isEmpty {
                        Button("Очистить", role: .destructive) {
                            route.setPCTailscaleAddress("")
                            pcAddress = ""
                        }
                    }
                } header: {
                    Text("Адрес ПК на улице")
                } footer: {
                    Text("Дома экран ПК подключается к \(RouteManager.pcLanIP). На улице — к этому Tailscale-адресу (если он пуст, остаётся домашний: он работает, когда роутер отдаёт подсеть 192.168.8.0/24 в Tailscale).")
                        .font(.caption2)
                }
            }
            .glassListBackground()
            .navigationTitle("Адрес роутера")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .onAppear {
                pcAddress = route.pcTailscaleAddress()
            }
        }
    }

    private var timeText: String {
        guard route.lastResolved != .distantPast else { return "ещё не проверяли" }
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f.string(from: route.lastResolved)
    }

    private func row(_ name: String, _ value: String) -> some View {
        HStack {
            Text(name)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
                .font(.system(size: 12.5, design: .monospaced))
        }
    }
}

/// Секция «Адрес роутера» для вкладки «Управление».
struct RouteSettingsSection: View {
    @EnvironmentObject var route: RouteManager

    var body: some View {
        Section {
            Picker(selection: Binding(
                get: { route.mode },
                set: { value in Task { await route.setMode(value) } }
            )) {
                ForEach(RouteMode.allCases) { item in
                    Text(item.title).tag(item)
                }
            } label: {
                Label("Маршрут", systemImage: route.active.icon)
            }
            HStack {
                Text("Сейчас")
                Spacer()
                Text("\(route.title) · \(route.host)")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(route.reachable ? Color.green : Color.orange)
            }
            Button {
                Haptics.tap()
                Task { await route.resolve(force: true) }
            } label: {
                Label("Проверить адрес", systemImage: "arrow.clockwise")
            }
        } header: {
            Text("Адрес роутера")
        } footer: {
            Text("Авто: дома — 192.168.8.1, на улице — Tailscale 100.85.221.84. Переключаются AdGuard Home, CGI, Navidrome, qBittorrent и медиа с SSD.")
                .font(.caption2)
        }
    }
}

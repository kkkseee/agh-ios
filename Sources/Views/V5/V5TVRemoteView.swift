import SwiftUI
import UIKit

// MARK: - v6.8: пульт ТВ (Apple TV 4K и LG C3)
//
// Серверная часть — CGI `/cgi-bin/tv_remote` на Flint 4 (`pyatv` для Apple TV
// и `bscpylgtv` для LG webOS). Всё строго в домашней LAN, ключи сопряжения
// лежат на роутере. Первый запуск — одноразовая привязка: на Apple TV вводится
// код с экрана, на LG подтверждается запрос на ТВ.

struct V5TVRemoteView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var selectedID = ""
    @State private var pinText = ""
    @State private var pairStarted = false

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    private var devices: [TVRemoteDevice] { tools.tvRemoteDevices }

    private var selected: TVRemoteDevice? {
        if let found = devices.first(where: { $0.ident == selectedID }) { return found }
        return devices.first
    }

    private func deviceKey(_ device: TVRemoteDevice) -> String {
        if !device.ident.isEmpty { return device.ident }
        if device.isAppleTV { return "appletv" }
        if device.isLG { return "lg" }
        return "tv"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    headerCard
                    if devices.isEmpty {
                        emptyCard
                    } else {
                        devicePicker
                        if let device = selected {
                            if device.isPaired {
                                statusLine(device)
                                remoteCard(device)
                                if device.isLG { hdmiCard(device) }
                                appsCard(device)
                            } else {
                                pairingCard(device)
                            }
                        }
                    }
                    if let error = tools.tvRemoteError, !error.isEmpty {
                        noteLine(error, color: .orange)
                    }
                    if let msg = tools.tvRemoteMessage, !msg.isEmpty {
                        noteLine(msg, color: accent)
                    }
                    noteCard
                }
                .padding(.horizontal, 14)
                .padding(.top, 6)
                .padding(.bottom, 28)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Пульт ТВ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Haptics.tap()
                        Task { await reload() }
                    } label: {
                        if tools.isLoadingTVRemote {
                            ProgressView().scaleEffect(0.7)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .accessibilityLabel("Обновить статус ТВ")
                }
            }
            .task {
                if tools.tvRemoteDevices.isEmpty { await reload() }
            }
            .refreshable { await reload() }
        }
    }

    private func reload() async {
        _ = await tools.loadTVRemoteStatus()
        if selectedID.isEmpty, let first = tools.tvRemoteDevices.first {
            selectedID = first.ident
        }
    }

    // MARK: - Шапка

    private var headerCard: some View {
        HStack(spacing: 9) {
            ZStack {
                Circle().fill(accent.opacity(0.14)).frame(width: 32, height: 32)
                Image(systemName: "appletv.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(accent)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text("Пульт ТВ")
                    .font(.system(size: 13.5, weight: .bold))
                Text("Apple TV 4K и LG C3 · локально через Flint 4 (`/cgi-bin/tv_remote`)")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if tools.isLoadingTVRemote {
                ProgressView().scaleEffect(0.75)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Устройства не найдены")
                .font(.system(size: 13, weight: .bold))
            Text("Нажми «Обновить». Если роутер ещё не привязан к ТВ — привязка начнётся здесь же. Apple TV 4K должен быть в той же сети (192.168.8.114), LG C3 — включён.")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Haptics.tap()
                Task { await reload() }
            } label: {
                Label("Обновить", systemImage: "arrow.clockwise")
                    .font(.system(size: 12.5, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .foregroundStyle(accent)
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    // MARK: - Выбор устройства

    private var devicePicker: some View {
        HStack(spacing: 8) {
            ForEach(Array(devices.enumerated()), id: \.offset) { _, device in
                let key = deviceKey(device)
                let active = key == deviceKey(selected ?? device)
                Button {
                    Haptics.select()
                    selectedID = key
                    pinText = ""
                    pairStarted = false
                    tools.tvRemoteError = nil
                    tools.tvRemoteMessage = nil
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: device.isAppleTV ? "appletv.fill" : "tv.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(active ? accent : .secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(device.titleText)
                                .font(.system(size: 12.5, weight: .bold))
                                .lineLimit(1)
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(device.isOnline ? Color.green : Color.secondary.opacity(0.6))
                                    .frame(width: 6, height: 6)
                                Text(device.isPaired ? (device.isOnline ? "онлайн" : "офлайн") : "не привязан")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(device.isOnline ? .green : .secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard(corner: 14, tint: active ? accent : .secondary, padding: 0)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(active ? accent.opacity(0.55) : Color.clear, lineWidth: 1.2)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func statusLine(_ device: TVRemoteDevice) -> some View {
        HStack(spacing: 6) {
            PulseDot(color: device.isOnline ? .green : .secondary, size: 6)
            Text(device.isOnline ? "На связи" : "Не в сети — включи ТВ и обнови")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(device.isOnline ? .green : .secondary)
            if let ip = device.ip ?? device.host ?? device.address, !ip.isEmpty {
                Text("· \(ip)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            if let model = device.model, !model.isEmpty {
                Text("· \(model)")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
    }

    // MARK: - Мастер привязки

    private func pairingCard(_ device: TVRemoteDevice) -> some View {
        let key = deviceKey(device)
        let apple = device.isAppleTV
        let response = tools.tvPairResult
        // CGI сам говорит, нужен ли код с экрана (`pin_required`).
        let needsPin = response?.pinRequired ?? apple
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                ZStack {
                    Circle().fill(Color.orange.opacity(0.14)).frame(width: 32, height: 32)
                    Image(systemName: "link.badge.plus")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.orange)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("Привязка · \(device.titleText)")
                        .font(.system(size: 13.5, weight: .bold))
                    Text("Одноразово — ключ останется на Flint 4")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }

            if apple {
                Text("1. Нажми «Начать привязку».\n2. На экране Apple TV появится код.\n3. Введи код сюда и нажми «Подтвердить».")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("1. Нажми «Начать привязку».\n2. На экране LG появится запрос «Разрешить подключение» — подтверди пультом.\n3. Нажми «Проверить и завершить».")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let prompt = response?.prompt ?? response?.instructions ?? response?.message, !prompt.isEmpty {
                Text(prompt)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accent)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                Haptics.tap()
                pairStarted = true
                Task { _ = await tools.tvPairStart(device: key) }
            } label: {
                HStack(spacing: 8) {
                    if tools.tvRemoteWorking {
                        ProgressView().scaleEffect(0.8).frame(width: 14, height: 14)
                    } else {
                        Image(systemName: "play.circle.fill").font(.system(size: 13, weight: .semibold))
                    }
                    Text(pairStarted ? "Начать привязку заново" : "Начать привязку")
                        .font(.system(size: 13, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .foregroundStyle(accent)
            }
            .buttonStyle(.plain)
            .disabled(tools.tvRemoteWorking)

            if pairStarted {
                if needsPin {
                    TextField("Код с экрана Apple TV", text: $pinText)
                        .font(.system(size: 18, weight: .bold, design: .monospaced))
                        .multilineTextAlignment(.center)
                        .keyboardType(.numberPad)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 10)
                        .background(Color.primary.opacity(0.06),
                                    in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .onChange(of: pinText) { _, newValue in
                            let clean = String(newValue.filter { $0.isNumber }.prefix(6))
                            if clean != newValue { pinText = clean }
                        }
                }
                Button {
                    Haptics.success()
                    let session = tools.tvPairResult?.session ?? ""
                    Task {
                        _ = await tools.tvPairFinish(device: key,
                                                     pin: needsPin ? pinText : "",
                                                     session: session)
                    }
                } label: {
                    HStack(spacing: 8) {
                        if tools.tvRemoteWorking {
                            ProgressView().scaleEffect(0.8).frame(width: 14, height: 14)
                        } else {
                            Image(systemName: "checkmark.circle.fill").font(.system(size: 13, weight: .semibold))
                        }
                        Text(needsPin ? "Подтвердить код" : "Проверить и завершить")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(Color.green.opacity(0.15), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .foregroundStyle(.green)
                }
                .buttonStyle(.plain)
                .disabled(tools.tvRemoteWorking || (needsPin && pinText.isEmpty))
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: .orange, padding: 0)
    }

    // MARK: - Пульт

    private func remoteCard(_ device: TVRemoteDevice) -> some View {
        return VStack(spacing: 10) {
            // D-pad: вверх / влево / OK / вправо / вниз
            VStack(spacing: 6) {
                remoteKeyButton(device, key: "up", icon: "chevron.up", highlight: true)
                HStack(spacing: 6) {
                    remoteKeyButton(device, key: "left", icon: "chevron.left", highlight: true)
                    remoteKeyButton(device, key: "select", title: "OK", highlight: true, wide: true)
                    remoteKeyButton(device, key: "right", icon: "chevron.right", highlight: true)
                }
                remoteKeyButton(device, key: "down", icon: "chevron.down", highlight: true)
            }
            .padding(.vertical, 4)

            Divider().opacity(0.25)

            HStack(spacing: 6) {
                remoteKeyButton(device, key: "back", icon: "arrow.uturn.backward", title: "Назад")
                remoteKeyButton(device, key: "home", icon: "house.fill", title: "Дом")
                remoteKeyButton(device, key: "menu", icon: "line.3.horizontal", title: "Меню")
                remoteKeyButton(device, key: "play_pause", icon: "playpause.fill", title: "Пауза")
            }

            Divider().opacity(0.25)

            HStack(spacing: 6) {
                remoteKeyButton(device, key: "volume_down", icon: "speaker.minus.fill", title: "Тише")
                // Mute есть только у LG (у Apple TV в pyatv нет отдельной кнопки mute).
                if device.isLG {
                    remoteKeyButton(device, key: "mute", icon: "speaker.slash.fill", title: "Звук")
                }
                remoteKeyButton(device, key: "volume_up", icon: "speaker.plus.fill", title: "Громче")
            }

            HStack(spacing: 6) {
                remoteKeyButton(device, key: "power", icon: "power", title: "Питание", tint: .red)
                Spacer(minLength: 0)
                if let last = tools.tvWorkingKey, !last.isEmpty {
                    Text("→ \(last)")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: accent, padding: 0)
    }

    private func remoteKeyButton(_ device: TVRemoteDevice, key: String,
                                 icon: String? = nil, title: String? = nil,
                                 highlight: Bool = false, wide: Bool = false,
                                 tint: Color? = nil,
                                 input: String = "", workingTag: String? = nil) -> some View {
        let tag = workingTag ?? (input.isEmpty ? key : "\(key):\(input)")
        let working = tools.tvWorkingKey == tag
        let color = tint ?? (highlight ? accent : Color.secondary)
        return Button {
            Haptics.tap()
            Task { _ = await tools.tvRemoteKey(device: deviceKey(device), key: key, input: input) }
        } label: {
            VStack(spacing: 3) {
                if working {
                    ProgressView().scaleEffect(0.6).frame(width: 16, height: 16)
                } else if let icon {
                    Image(systemName: icon)
                        .font(.system(size: highlight ? 15 : 13, weight: .semibold))
                }
                if let title {
                    Text(title)
                        .font(.system(size: 8.5, weight: .semibold))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: wide ? 120 : .infinity, minHeight: 40)
            .padding(.vertical, 4)
            .foregroundStyle(color)
            .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(tools.tvRemoteWorking)
    }

    // MARK: - HDMI (LG)

    private func hdmiCard(_ device: TVRemoteDevice) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "Входы HDMI", icon: "cable.connector", tint: .indigo)
            HStack(spacing: 6) {
                ForEach(1...4, id: \.self) { n in
                    remoteKeyButton(device, key: "set_input", icon: nil, title: "HDMI \(n)",
                                    tint: .indigo, input: "HDMI_\(n)",
                                    workingTag: "set_input:HDMI_\(n)")
                }
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: .indigo, padding: 0)
    }

    // MARK: - Приложения

    private func appButtons(for device: TVRemoteDevice) -> [(name: String, id: String)] {
        let list = device.appsList
            .map { (name: $0.titleText, id: $0.launchID) }
            .filter { !$0.id.isEmpty }
        if !list.isEmpty { return list }
        if device.isLG {
            // CGI сам переводит короткие имена (LG_APPS: youtube/netflix/prime/disney)
            return [
                ("YouTube", "youtube"),
                ("Netflix", "netflix"),
                ("Prime Video", "prime"),
                ("Disney+", "disney"),
            ]
        }
        if device.isAppleTV {
            return [
                ("YouTube", "com.google.ios.youtube"),
                ("Netflix", "com.netflix.Netflix"),
                ("Apple TV", "com.apple.TV"),
                ("Spotify", "com.spotify.client"),
                ("Twitch", "tv.twitch"),
            ]
        }
        return []
    }

    private func appsCard(_ device: TVRemoteDevice) -> some View {
        let apps = appButtons(for: device)
        return VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "Приложения", icon: "square.grid.2x2.fill", tint: .pink)
            if apps.isEmpty {
                Text("Список приложений появится здесь.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 6)], spacing: 6) {
                    ForEach(Array(apps.enumerated()), id: \.offset) { _, app in
                        let working = tools.tvWorkingKey == "app:\(app.id)"
                        Button {
                            Haptics.tap()
                            Task { _ = await tools.tvRemoteLaunch(device: deviceKey(device), app: app.id) }
                        } label: {
                            HStack(spacing: 5) {
                                if working {
                                    ProgressView().scaleEffect(0.6).frame(width: 12, height: 12)
                                } else {
                                    Image(systemName: "play.rectangle.fill")
                                        .font(.system(size: 11, weight: .semibold))
                                }
                                Text(app.name)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .padding(.horizontal, 6)
                            .foregroundStyle(accent)
                            .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(tools.tvRemoteWorking)
                    }
                }
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: .pink, padding: 0)
    }

    // MARK: - Мелочи

    private var noteCard: some View {
        Text("Пульт работает только в домашней сети: Flint 4 шлёт команды Apple TV 4K и LG C3 напрямую, наружу ничего не открыто. Ключи сопряжения хранятся только на роутере (`/etc/tv_remote_keys.json`, права 600).")
            .font(.system(size: 9.5))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }

    private func noteLine(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .fixedSize(horizontal: false, vertical: true)
    }
}

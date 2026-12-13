import SwiftUI
import UIKit
import CoreImage

// MARK: - v5.2.5 (build 48): ссылки VLESS с 7 тумблерами
//
// Экран открывается из «Другое → Снаружи и ПК → Доступ с улицы».
// Список ссылок — карточка `VLESSDevicesCard`, создание — `VLESSAddSheet`,
// карточка ссылки с QR, «Поделиться» и разрешениями — `VLESSLinkSheet`.
// Каждое переключение тумблера сразу уходит на роутер (`update_perms`):
// там пересобираются правила xray и вход перезапускается на пару секунд.

/// Бейдж ссылки: «WS» / «XHTTP».
struct VLESSBadge: View {
    let text: String
    var tint: Color
    var filled: Bool = false

    var body: some View {
        Text(text)
            .font(.system(size: 8.5, weight: .bold))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .foregroundStyle(filled ? .white : tint)
            .background(filled ? AnyShapeStyle(tint)
                               : AnyShapeStyle(tint.opacity(0.14)), in: Capsule())
    }
}

// MARK: - QR-код

/// Крупный чёткий QR из `CIQRCodeGenerator` — без сторонних библиотек.
struct VLESSQRCodeView: View {
    let text: String
    var size: CGFloat = 232

    private var image: UIImage? {
        let data = Data(text.utf8)
        guard !data.isEmpty, let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scale = size / max(output.extent.width, 1) * 2
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let context = CIContext(options: nil)
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.white)
            if let image {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .padding(10)
            } else {
                Image(systemName: "qrcode")
                    .font(.system(size: 42))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size + 28, height: size + 28)
    }
}

// MARK: - Тумблеры разрешений

/// Семь разрешений ссылки. Переключение сразу сохраняется на роутере.
struct VLESSPermsList: View {
    @Binding var perms: VLESSPerms
    var busy: Bool
    var onChange: (_ key: String, _ value: Bool) -> Void

    private struct Row: Identifiable {
        let key: String
        let title: String
        let note: String
        let icon: String
        var id: String { key }
    }

    private var rows: [Row] {
        [
            Row(key: "enabled", title: "Доступ включён",
                note: "Выключить — пауза: весь трафик ссылки блокируется",
                icon: "power"),
            Row(key: "adblock", title: "Блокировка рекламы AGH",
                note: "Выключить — реклама открывается (трафик идёт через Clash)",
                icon: "shield.lefthalf.filled"),
            Row(key: "allow_lan", title: "Доступ к дому",
                note: "192.168.8.x, 10.x и 172.16.x: роутер, AdGuard, qBittorrent",
                icon: "house.fill"),
            Row(key: "allow_music", title: "Музыка (Navidrome)",
                note: "Только порт 4533 на роутере",
                icon: "music.note"),
            Row(key: "allow_video", title: "Видео (TorrServer)",
                note: "Только порт 8091 на роутере",
                icon: "play.rectangle.fill"),
            Row(key: "block_torrent", title: "Запрет BitTorrent",
                note: "P2P-протокол блокируется по сигнатуре потока",
                icon: "arrow.down.circle.fill"),
            Row(key: "web_only", title: "Только веб-порты",
                note: "Разрешены 80 и 443; музыка и видео — выше этого правила",
                icon: "globe"),
        ]
    }

    private func value(_ key: String) -> Bool {
        switch key {
        case "enabled": return perms.enabled
        case "adblock": return perms.adblock
        case "allow_lan": return perms.allow_lan
        case "allow_music": return perms.allow_music
        case "allow_video": return perms.allow_video
        case "block_torrent": return perms.block_torrent
        default: return perms.web_only
        }
    }

    private func set(_ key: String, _ on: Bool) {
        switch key {
        case "enabled": perms.enabled = on
        case "adblock": perms.adblock = on
        case "allow_lan": perms.allow_lan = on
        case "allow_music": perms.allow_music = on
        case "allow_video": perms.allow_video = on
        case "block_torrent": perms.block_torrent = on
        default: perms.web_only = on
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 {
                    Divider().opacity(0.35).padding(.leading, 30)
                }
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: row.icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(value(row.key) ? Color.accentColor : .secondary)
                        .frame(width: 20)
                        .padding(.top, 3)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.title)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(value(row.key) ? .primary : .secondary)
                        Text(row.note)
                            .font(.system(size: 9))
                            .foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    Toggle("", isOn: Binding(
                        get: { value(row.key) },
                        set: { on in
                            set(row.key, on)
                            Haptics.select()
                            onChange(row.key, on)
                        }))
                        .labelsHidden()
                        .disabled(busy)
                        .scaleEffect(0.82)
                }
                .padding(.vertical, 7)
            }
        }
    }
}

// MARK: - Создание ссылки

/// Лист «Новая ссылка»: шаблон, протокол, имя в журнале, имя ссылки и 7 тумблеров.
struct VLESSAddSheet: View {
    @EnvironmentObject var tools: ToolsClient
    @Environment(\.dismiss) private var dismiss

    @State private var template = "friend"
    @State private var transport = "xhttp"
    @State private var name = ""
    @State private var linkName = ""
    @State private var perms = VLESSPerms.friend
    @State private var touchedLinkName = false
    @State private var busy = false

    private var accent: Color { Color(red: 0.16, green: 0.60, blue: 0.96) }

    private var entries: [VLESSEntry] {
        if let list = tools.vlessGen?.entries, !list.isEmpty { return list }
        return [VLESSEntry(transport: "xhttp", host: nil, port: 443, path: nil, inbound: nil),
                VLESSEntry(transport: "ws", host: nil, port: 443, path: nil, inbound: nil)]
    }

    private var canCreate: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !busy
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    templateCard
                    transportCard
                    namesCard
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Разрешения")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(perms.enabledCount) из 7")
                                .font(.system(size: 9.5).monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                        VLESSPermsList(perms: $perms, busy: busy) { _, _ in }
                    }
                    .glassCard(corner: 18)
                    createButton
                    Text("Роутер создаст UUID, пересоберёт правила xray и перезапустит вход на пару секунд — текущие ссылки не пострадают.")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 24)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Новая ссылка")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .onChange(of: template) { _, value in
                withAnimation(.easeOut(duration: 0.15)) {
                    perms = VLESSPerms.preset(value)
                }
            }
            .onChange(of: name) { old, value in
                if !touchedLinkName || linkName.isEmpty || linkName == old {
                    linkName = value
                }
            }
            .onAppear {
                if let first = entries.first?.transport, transport.isEmpty { transport = first }
            }
        }
    }

    private var templateCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Шаблон")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                templateButton(id: "friend", title: "Для друга",
                               note: "только интернет", icon: "person.2.fill")
                templateButton(id: "self", title: "Для себя",
                               note: "полный доступ", icon: "person.fill.checkmark")
            }
        }
        .glassCard(corner: 18)
    }

    private func templateButton(id: String, title: String, note: String, icon: String) -> some View {
        let active = template == id
        return Button {
            Haptics.select()
            template = id
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                Text(note)
                    .font(.system(size: 8.5))
                    .opacity(0.8)
            }
            .foregroundStyle(active ? .white : Color.primary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(active ? AnyShapeStyle(accent.gradient)
                             : AnyShapeStyle(Color.secondary.opacity(0.10))))
        }
        .buttonStyle(.plain)
    }

    private var transportCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Протокол")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            ForEach(entries) { entry in
                Button {
                    Haptics.tap()
                    transport = entry.transport
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: transport == entry.transport
                              ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(transport == entry.transport
                                             ? accent : Color.secondary.opacity(0.4))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.title)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.primary)
                            if let host = entry.host, !host.isEmpty {
                                Text("\(host) · \(entry.port ?? 443)")
                                    .font(.system(size: 9).monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                    .padding(.vertical, 3)
                }
                .buttonStyle(.plain)
            }
        }
        .glassCard(corner: 18)
    }

    private var namesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Имя в журнале")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                TextField("Например «iPhone девушки»", text: $name)
                    .textInputAutocapitalization(.sentences)
                    .font(.system(size: 13))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Color.secondary.opacity(0.10),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Имя ссылки в клиенте")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                TextField("Как увидит друг в Shadowrocket", text: $linkName)
                    .font(.system(size: 13))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Color.secondary.opacity(0.10),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            Text("Журнал показывает имя в приложении, а имя ссылки подставляется в #… и видно тому, кому вы её отправили.")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .glassCard(corner: 18)
    }

    private var createButton: some View {
        Button {
            Haptics.tap()
            busy = true
            Task {
                let ok = await tools.addVlessDevice(name: name, linkName: linkName,
                                                    transport: transport,
                                                    preset: template, perms: perms)
                busy = false
                if ok { dismiss() }
            }
        } label: {
            HStack(spacing: 8) {
                if busy {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: "link.badge.plus")
                }
                Text(busy ? "Создаю на роутере…" : "Создать ссылку")
                    .font(.system(size: 14.5, weight: .semibold))
                Spacer()
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(LinearGradient(colors: [accent, accent.opacity(0.75)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)))
        }
        .buttonStyle(.plain)
        .opacity(canCreate ? 1 : 0.5)
        .disabled(!canCreate)
    }
}

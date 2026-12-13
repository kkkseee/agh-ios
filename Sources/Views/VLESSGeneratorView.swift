import SwiftUI
import UIKit

// MARK: - v5.2.5 (build 48): карточка ссылки VLESS и список ссылок
//
// `VLESSLinkSheet` — карточка одной ссылки: QR-код, «Скопировать», «Поделиться»
// и 7 разрешений. Каждое переключение сразу сохраняется на роутере.
// `VLESSDevicesCard` — список всех ссылок с бейджами WS/XHTTP и «Пауза»;
// он живёт на экране «Доступ с улицы» (Другое → Снаружи и ПК).

/// Карточка одной ссылки: адрес Cloudflare, QR, копирование, разрешения и удаление.
struct VLESSLinkSheet: View {
    @EnvironmentObject var tools: ToolsClient
    @Environment(\.dismiss) private var dismiss

    let device: VLESSDevice
    var initialIP: String? = nil

    @State private var picked = ""
    @State private var copied = false
    @State private var perms: VLESSPerms?
    @State private var journalName = ""
    @State private var linkName = ""
    @State private var busy = false
    @State private var showDelete = false

    private var accent: Color { Color(red: 0.16, green: 0.60, blue: 0.96) }

    /// Живая версия устройства: после сохранения приходит новый список.
    private var live: VLESSDevice {
        tools.vlessGen?.devices?.first(where: { $0.email == device.email }) ?? device
    }

    private var links: [VLESSDeviceLink] {
        live.links ?? [VLESSDeviceLink(ip: live.sni ?? "edge", primary: true, link: live.link)]
    }

    private var current: VLESSDeviceLink? {
        links.first(where: { $0.ip == picked }) ?? links.first
    }

    private var currentLink: String { current?.link ?? live.link }

    private var effectivePerms: VLESSPerms {
        perms ?? live.perms ?? VLESSPerms.preset(live.isPrimary ? "self" : "friend")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    headCard
                    qrCard
                    actionCard
                    permsCard
                    namesCard
                    if !live.isPrimary { deleteButton }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 26)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Ссылка VLESS")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .onAppear {
                if picked.isEmpty {
                    picked = initialIP ?? links.first?.ip ?? ""
                }
                if perms == nil { perms = live.perms ?? effectivePerms }
                if journalName.isEmpty { journalName = live.name }
                if linkName.isEmpty { linkName = live.linkName ?? live.name }
            }
            .confirmationDialog("Удалить ссылку?",
                                isPresented: $showDelete,
                                titleVisibility: .visible) {
                Button("Удалить «\(live.name)»", role: .destructive) {
                    busy = true
                    Task {
                        let ok = await tools.deleteVlessDevice(live)
                        busy = false
                        if ok { dismiss() }
                    }
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("UUID исчезнет из конфига xray, ссылка перестанет работать.")
            }
        }
    }

    // MARK: шапка

    private var headCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Image(systemName: live.isWS ? "antenna.radiowaves.left.and.right" : "bolt.horizontal.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(accent)
                Text(live.name)
                    .font(.system(size: 14, weight: .bold))
                    .lineLimit(1)
                VLESSBadge(text: live.transportLabel, tint: accent)
                if live.isPaused { VLESSBadge(text: "Пауза", tint: .orange, filled: true) }
                if live.isPrimary { VLESSBadge(text: "основная", tint: .green) }
                Spacer()
            }
            Text("UUID \(shortUUID) · \(live.isOnline ? "онлайн" : statusLabel)")
                .font(.system(size: 9.5).monospacedDigit())
                .foregroundStyle(.secondary)
            if let host = live.sni ?? tools.vlessGen?.sni {
                Text("SNI \(host) · порт \(tools.vlessGen?.port ?? 443) · путь \(live.path ?? tools.vlessGen?.path ?? "—")")
                    .font(.system(size: 9).monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            if let requests = live.requestsCount, requests > 0 {
                Text("\(requests) запросов · \(live.domainsCount ?? 0) доменов")
                    .font(.system(size: 9).monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(tint: accent)
    }

    private var shortUUID: String {
        let uuid = live.uuid
        guard uuid.count > 12 else { return uuid }
        return uuid.prefix(8) + "…" + uuid.suffix(4)
    }

    private var statusLabel: String {
        let seen = live.lastSeen ?? ""
        return seen.isEmpty ? "ещё не подключались" : "был(а) \(seen)"
    }

    // MARK: QR

    private var qrCard: some View {
        VStack(spacing: 10) {
            VLESSQRCodeView(text: currentLink)
            Text("Наведите камеру — ссылка откроется в Shadowrocket или v2rayNG")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .glassCard(corner: 20)
    }

    // MARK: адреса и действия

    private var actionCard: some View {
        VStack(spacing: 8) {
            if links.count > 1 { ipPicker }
            HStack(spacing: 8) {
                Button {
                    UIPasteboard.general.string = currentLink
                    Haptics.success()
                    withAnimation(.easeOut(duration: 0.2)) { copied = true }
                    Task {
                        try? await Task.sleep(nanoseconds: 1_800_000_000)
                        withAnimation(.easeOut(duration: 0.2)) { copied = false }
                    }
                } label: {
                    actionLabel(copied ? "Скопировано" : "Скопировать",
                                icon: copied ? "checkmark.circle.fill" : "doc.on.doc.fill",
                                tint: copied ? .green : accent)
                }
                .buttonStyle(.plain)

                ShareLink(item: currentLink,
                          subject: Text(live.linkName ?? live.name),
                          message: Text("Ссылка VLESS")) {
                    actionLabel("Поделиться", icon: "square.and.arrow.up", tint: accent)
                }
                .buttonStyle(.plain)
            }
            Button {
                openInShadowrocket()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.up.forward.app.fill")
                    Text("Открыть в Shadowrocket")
                        .font(.system(size: 13.5, weight: .semibold))
                    Spacer()
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(LinearGradient(colors: [accent, accent.opacity(0.75)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing)))
            }
            .buttonStyle(.plain)
        }
    }

    private var ipPicker: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Адрес Cloudflare")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(.secondary)
            ForEach(links) { link in
                Button {
                    Haptics.select()
                    withAnimation(.easeOut(duration: 0.15)) { picked = link.ip }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: picked == link.ip ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(picked == link.ip ? accent : Color.secondary.opacity(0.4))
                        Text(link.ip)
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(.primary)
                        if link.primary == true {
                            VLESSBadge(text: "быстрый", tint: .green)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func actionLabel(_ title: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
            Text(title).font(.system(size: 12.5, weight: .semibold))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous)
            .fill(tint.opacity(0.12)))
    }

    // MARK: разрешения

    private var permsCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Разрешения")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                if busy { ProgressView().scaleEffect(0.55).frame(width: 12, height: 12) }
                Spacer()
                Text("\(effectivePerms.enabledCount) из 7")
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            VLESSPermsList(perms: Binding(get: { effectivePerms },
                                          set: { perms = $0 }),
                           busy: busy) { key, value in
                savePerms(key: key, value: value)
            }
        }
        .glassCard(corner: 18)
    }

    private var namesCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Имя в журнале")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                TextField("Имя в журнале", text: $journalName)
                    .font(.system(size: 12.5))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.secondary.opacity(0.10),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("Имя ссылки в клиенте")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                TextField("Имя ссылки", text: $linkName)
                    .font(.system(size: 12.5))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.secondary.opacity(0.10),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            Button {
                Haptics.tap()
                saveNames()
            } label: {
                Text("Сохранить имена")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(accent)
            }
            .buttonStyle(.plain)
            .disabled(busy)
        }
        .glassCard(corner: 18)
    }

    private var deleteButton: some View {
        Button(role: .destructive) {
            Haptics.tap()
            showDelete = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "trash")
                Text("Удалить ссылку").font(.system(size: 12, weight: .semibold))
                Spacer()
                if busy { ProgressView().scaleEffect(0.6) }
            }
            .foregroundStyle(.red)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.red.opacity(0.10)))
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }

    // MARK: действия

    private func savePerms(key: String, value: Bool) {
        guard !busy else { return }
        var next = effectivePerms
        switch key {
        case "enabled": next.enabled = value
        case "adblock": next.adblock = value
        case "allow_lan": next.allow_lan = value
        case "allow_music": next.allow_music = value
        case "allow_video": next.allow_video = value
        case "block_torrent": next.block_torrent = value
        default: next.web_only = value
        }
        perms = next
        busy = true
        Task {
            let ok = await tools.updateVlessDevice(live, perms: next,
                                                   name: journalName.isEmpty ? nil : journalName,
                                                   linkName: linkName.isEmpty ? nil : linkName)
            busy = false
            if !ok { perms = live.perms ?? VLESSPerms.preset(live.isPrimary ? "self" : "friend") }
        }
    }

    private func saveNames() {
        guard !busy else { return }
        busy = true
        Task {
            _ = await tools.updateVlessDevice(live, perms: effectivePerms,
                                              name: journalName, linkName: linkName)
            busy = false
        }
    }

    private func openInShadowrocket() {
        UIPasteboard.general.string = currentLink
        guard let url = URL(string: currentLink) else { return }
        UIApplication.shared.open(url, options: [:]) { ok in
            if !ok {
                Task { @MainActor in tools.message = "Ссылка в буфере — вставьте в Shadowrocket" }
            }
        }
    }
}

// MARK: - Список ссылок

/// Карточка «Ссылки VLESS»: все входы с улицы, их бейджи и быстрые действия.
struct VLESSDevicesCard: View {
    @EnvironmentObject var tools: ToolsClient

    @State private var showAdd = false
    @State private var detail: VLESSDevice?

    private var accent: Color { Color(red: 0.16, green: 0.60, blue: 0.96) }

    private var devices: [VLESSDevice] { tools.vlessGen?.devices ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            header
            if devices.isEmpty {
                Text(tools.vlessGen == nil ? "Читаю ссылки с роутера…" : "Ссылок пока нет")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(devices) { device in
                    row(device)
                }
            }
            Text("Ссылка создаётся на роутере: свой UUID, своё имя в журнале и в клиенте, 7 тумблеров. Основную ссылку удалить нельзя.")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .glassCard(corner: 18, tint: accent)
        .task {
            if tools.vlessGen == nil { await tools.loadVlessDevices() }
        }
        .sheet(isPresented: $showAdd) {
            VLESSAddSheet().environmentObject(tools)
        }
        .sheet(item: $detail) { device in
            VLESSLinkSheet(device: device).environmentObject(tools)
        }
    }

    private var header: some View {
        HStack(spacing: 7) {
            Image(systemName: "link.badge.plus")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(accent)
            Text("Ссылки VLESS")
                .font(.system(size: 12, weight: .bold))
            if tools.isLoadingVless {
                ProgressView().scaleEffect(0.5).frame(width: 10, height: 10)
            }
            Spacer()
            Button {
                Haptics.tap()
                showAdd = true
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "plus").font(.system(size: 9, weight: .bold))
                    Text("Добавить").font(.system(size: 10, weight: .semibold))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .foregroundStyle(accent)
                .glassPill(tint: accent, active: false)
            }
            .buttonStyle(.plain)
            .disabled(tools.vlessWorking)
        }
    }

    private func row(_ device: VLESSDevice) -> some View {
        Button {
            Haptics.select()
            detail = device
        } label: {
            HStack(spacing: 8) {
                Image(systemName: device.isWS ? "antenna.radiowaves.left.and.right" : "bolt.horizontal.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(device.isPaused ? .orange : accent)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text(device.name)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle(device))
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                HStack(spacing: 4) {
                    VLESSBadge(text: device.transportLabel, tint: accent)
                    if device.isPaused {
                        VLESSBadge(text: "Пауза", tint: .orange, filled: true)
                    } else if device.isOnline {
                        VLESSBadge(text: "онлайн", tint: .green, filled: true)
                    }
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
            .padding(.vertical, 3)
        }
        .buttonStyle(.plain)
    }

    private func subtitle(_ device: VLESSDevice) -> String {
        var parts: [String] = []
        if let seen = device.lastSeen, !seen.isEmpty, !device.isOnline {
            parts.append("был(а) \(seen)")
        }
        if let requests = device.requestsCount, requests > 0 {
            parts.append("\(requests) запр.")
        }
        if let perms = device.perms {
            parts.append("\(perms.enabledCount)/7")
        }
        return parts.isEmpty ? (device.isPrimary ? "основная" : "новая ссылка") : parts.joined(separator: " · ")
    }
}

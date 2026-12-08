import SwiftUI
import UIKit

// MARK: - v4.2.4: генератор готовых vless://-ссылок и мульти-UUID «с улицы»

/// Лист с готовой ссылкой выбранного устройства на конкретный адрес Cloudflare.
struct VLESSLinkSheet: View {
    @EnvironmentObject var tools: ToolsClient
    @Environment(\.dismiss) private var dismiss

    let device: VLESSDevice
    var initialIP: String? = nil

    @State private var picked = ""
    @State private var copied = false

    private var accent: Color { Color(red: 0.16, green: 0.60, blue: 0.96) }

    private var links: [VLESSDeviceLink] {
        device.links ?? [VLESSDeviceLink(ip: tools.vlessGen?.host ?? "edge",
                                         primary: true, link: device.link)]
    }

    private var current: VLESSDeviceLink? {
        links.first(where: { $0.ip == picked }) ?? links.first
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    headCard
                    ipCard
                    actionCard
                    noteCard
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 24)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Готовая ссылка")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .onAppear {
                if picked.isEmpty {
                    picked = initialIP ?? device.links?.first?.ip ?? ""
                }
            }
        }
    }

    private var headCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: device.isPrimary ? "iphone.gen3" : "iphone.gen3.badge.plus")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(accent)
                Text(device.name)
                    .font(.system(size: 14, weight: .bold))
                    .lineLimit(1)
                if device.isPrimary {
                    Text("основной")
                        .font(.system(size: 8.5, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .foregroundStyle(accent)
                        .background(accent.opacity(0.14), in: Capsule())
                }
                Spacer()
            }
            Text("UUID \(shortUUID) · режим \(tools.vlessGen?.mode ?? "packet-up")")
                .font(.system(size: 9.5).monospacedDigit())
                .foregroundStyle(.secondary)
            if let host = tools.vlessGen?.host {
                Text("SNI \(host) · порт \(tools.vlessGen?.port ?? 443)")
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(tint: accent)
    }

    private var shortUUID: String {
        let uuid = device.uuid
        guard uuid.count > 12 else { return uuid }
        return uuid.prefix(8) + "…" + uuid.suffix(4)
    }

    private var ipCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Адрес Cloudflare")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            ForEach(links) { link in
                Button {
                    Haptics.select()
                    withAnimation(.easeOut(duration: 0.15)) { picked = link.ip }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: picked == link.ip ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(picked == link.ip ? accent : Color.secondary.opacity(0.4))
                        Text(link.ip)
                            .font(.system(size: 13, weight: .medium).monospacedDigit())
                            .foregroundStyle(.primary)
                        if link.primary == true {
                            Text("быстрый")
                                .font(.system(size: 8.5, weight: .bold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .foregroundStyle(.green)
                                .background(Color.green.opacity(0.14), in: Capsule())
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .glassCard(corner: 18)
    }

    private var actionCard: some View {
        VStack(spacing: 8) {
            Button {
                copy()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: copied ? "checkmark.circle.fill" : "doc.on.doc.fill")
                    Text(copied ? "Скопировано" : "Скопировать ссылку")
                        .font(.system(size: 14.5, weight: .semibold))
                    Spacer()
                    Text(current?.ip ?? "")
                        .font(.system(size: 9.5).monospacedDigit())
                        .opacity(0.7)
                }
                .foregroundStyle(copied ? .white : accent)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(copied ? AnyShapeStyle(Color.green.gradient)
                                     : AnyShapeStyle(accent.opacity(0.12)))
                )
            }
            .buttonStyle(.plain)

            Button {
                openInShadowrocket()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.up.forward.app.fill")
                    Text("Открыть в Shadowrocket")
                        .font(.system(size: 14.5, weight: .semibold))
                    Spacer()
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(LinearGradient(colors: [accent, accent.opacity(0.75)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                )
            }
            .buttonStyle(.plain)

            Button {
                UIPasteboard.general.string = current?.link ?? device.link
                Haptics.success()
                tools.message = "Ссылка в буфере — вставьте в Shadowrocket"
                dismiss()
            } label: {
                Text("Скопировать и закрыть")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
    }

    private var noteCard: some View {
        Text("Если Shadowrocket не открылся, ссылка уже в буфере: Shadowrocket → «+» → «Из буфера обмена». Путь и UUID берутся из конфига на роутере.")
            .font(.system(size: 9.5))
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func copy() {
        UIPasteboard.general.string = current?.link ?? device.link
        Haptics.success()
        withAnimation(.easeOut(duration: 0.2)) { copied = true }
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            withAnimation(.easeOut(duration: 0.2)) { copied = false }
        }
    }

    private func openInShadowrocket() {
        let text = current?.link ?? device.link
        UIPasteboard.general.string = text
        guard let url = URL(string: text) else {
            tools.message = "Ссылка в буфере"
            return
        }
        UIApplication.shared.open(url, options: [:]) { ok in
            if !ok {
                Task { @MainActor in
                    tools.message = "Shadowrocket не открылся — ссылка в буфере"
                }
            }
        }
    }
}

// MARK: - Устройства «с улицы»

/// Карточка «Устройства» для экрана Cloudflare IP: список UUID с добавлением и удалением.
struct VLESSDevicesCard: View {
    @EnvironmentObject var tools: ToolsClient
    @Environment(\.dismiss) private var dismiss

    @State private var showAdd = false
    @State private var newName = ""
    @State private var linkSheet: VLESSDevice?
    @State private var deleteTarget: VLESSDevice?

    private var accent: Color { Color(red: 0.16, green: 0.60, blue: 0.96) }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Image(systemName: "iphone.gen3.radiowaves.left.and.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent)
                Text("Устройства")
                    .font(.system(size: 12, weight: .bold))
                if tools.isLoadingVless { ProgressView().scaleEffect(0.5).frame(width: 10, height: 10) }
                Spacer()
                Button {
                    Haptics.tap()
                    newName = ""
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

            let devices = tools.vlessGen?.devices ?? []
            if devices.isEmpty {
                Text(tools.vlessGen == nil ? "Читаю устройства с роутера…" : "Список пуст")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(devices) { device in
                    Button {
                        Haptics.select()
                        linkSheet = device
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: device.isPrimary ? "iphone" : "iphone.gen3")
                                .font(.system(size: 12))
                                .foregroundStyle(device.isPrimary ? accent : .secondary)
                                .frame(width: 16)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(device.name)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(device.isPrimary ? "основной · My iPhone xhttp"
                                                      : (device.created ?? "добавлен"))
                                    .font(.system(size: 9))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Text("ссылка")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(accent)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                        .padding(.vertical, 3)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button {
                            linkSheet = device
                        } label: { Label("Готовая ссылка", systemImage: "link") }
                        if !device.isPrimary {
                            Button(role: .destructive) {
                                deleteTarget = device
                            } label: { Label("Удалить устройство", systemImage: "trash") }
                        }
                    }
                }
            }
            Text("Новый UUID — отдельное имя в «С улицы» и своём домене. Основной iPhone удалить нельзя.")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .glassCard(corner: 18, tint: accent)
        .task {
            if tools.vlessGen == nil { await tools.loadVlessDevices() }
        }
        .sheet(item: $linkSheet) { device in
            VLESSLinkSheet(device: device)
                .environmentObject(tools)
        }
        .alert("Новое устройство", isPresented: $showAdd) {
            TextField("Имя, например «iPhone девушки»", text: $newName)
            Button("Добавить") {
                let name = newName
                Task { await tools.addVlessDevice(name: name) }
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Роутер создаст новый UUID, проверит конфиг xray и перезапустит его на пару секунд.")
        }
        .confirmationDialog("Удалить устройство?",
                            isPresented: Binding(get: { deleteTarget != nil },
                                                 set: { if !$0 { deleteTarget = nil } }),
                            titleVisibility: .visible) {
            if let device = deleteTarget {
                Button("Удалить «\(device.name)»", role: .destructive) {
                    Task { await tools.deleteVlessDevice(device) }
                    deleteTarget = nil
                }
            }
            Button("Отмена", role: .cancel) { deleteTarget = nil }
        } message: {
            Text("UUID пропадёт из конфига xray, ссылка перестанет работать. Основной iPhone не пострадает.")
        }
    }
}

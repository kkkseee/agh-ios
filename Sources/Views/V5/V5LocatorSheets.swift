import MapKit
import SwiftUI
import UIKit

// MARK: - v6.3: шторки «Локатора»
//
// Экран участника (карта, история, временные ссылки, карты, Signal/SimpleX и
// QR-конфиг OwnTracks), добавление человека, добавление места и настройка
// уведомлений. Всё, что меняет данные, идёт через ToolsClient → CGI
// `/cgi-bin/locator` → сервер Локатора на Flint 4.

// MARK: - Участник

struct V5LocatorMemberSheet: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    let memberId: Int
    var onDelete: (Int) -> Void = { _ in }
    var onEdit: (Int) -> Void = { _ in }

    @State private var camera: LocatorMapCamera = .initial
    @State private var mapStyle: LocatorMapStyle = .apple
    @State private var showsTrack = true
    @State private var fullMap = false
    @State private var lastShare: LocatorShareLink?
    @State private var shareBusy = false
    @State private var copied: String?
    @State private var confirmDelete = false
    @State private var confirmRotate = false
    @State private var shareError: String?

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }
    private var member: LocatorMember? {
        tools.locatorState?.members?.first(where: { $0.id == memberId })
    }
    private var links: [LocatorShareLink] {
        (tools.locatorState?.shareLinks ?? []).filter { $0.memberId == memberId }
    }
    private var track: [CLLocationCoordinate2D] {
        let rows = tools.locatorHistory[memberId] ?? member?.history ?? []
        return rows.compactMap { $0.coordinate }
    }
    private var ownTracks: LocatorMemberCreated? {
        guard let created = tools.locatorCreated,
              created.member?.id == memberId,
              let url = created.configUrl, !url.isEmpty else { return nil }
        return created
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    if let member {
                        headerCard(member)
                        mapCard(member)
                        shareCard(member)
                        activeLinksCard
                        mapsCard(member)
                        ownTracksCard(member)
                        dangerCard
                    } else {
                        Text("Участник не найден — возможно, его удалили.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 24)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, 26)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle(member?.title ?? "Участник")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Haptics.tap()
                        onEdit(memberId)
                    } label: {
                        Label("Редактировать", systemImage: "square.and.pencil")
                    }
                    .disabled(member == nil)
                }
            }
            .fullScreenCover(isPresented: $fullMap) {
                V5LocatorFullMapSheet(pins: member.map(pins) ?? [],
                                      zones: [],
                                      tracks: showsTrack ? (member.map(tracks) ?? []) : [],
                                      title: member?.title ?? "Участник",
                                      style: $mapStyle,
                                      showsTrack: $showsTrack,
                                      camera: $camera,
                                      onSelect: { _ in })
            }
            .task {
                await tools.fetchLocatorHistory(memberId: memberId, hours: 24)
                if let coordinate = member?.coordinate {
                    camera = .focus(coordinate, meters: 1400)
                }
            }
            .alert("Перевыпустить конфиг OwnTracks?", isPresented: $confirmRotate) {
                Button("Перевыпустить", role: .destructive) {
                    Haptics.warning()
                    Task { _ = await tools.rotateLocatorToken(id: memberId) }
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Старый токен перестанет работать: телефон с прежней настройкой OwnTracks замолчит, пока в него не вставят новый QR. Новый показываю сразу после перевыпуска.")
            }
            .alert("Удалить участника?", isPresented: $confirmDelete) {
                Button("Удалить", role: .destructive) {
                    Haptics.warning()
                    dismiss()
                    onDelete(memberId)
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Пропадут координаты, история, поездки и ссылки этого человека. OwnTracks на его телефоне будет получать отказ.")
            }
        }
        .presentationDetents([.large])
    }

    // MARK: - Шапка

    private func headerCard(_ member: LocatorMember) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(LocatorFormat.color(for: member.status).opacity(0.16))
                        .frame(width: 46, height: 46)
                    Circle()
                        .strokeBorder(LocatorFormat.color(for: member.status).opacity(0.5), lineWidth: 1.6)
                        .frame(width: 46, height: 46)
                    Text(member.emoji)
                        .font(.system(size: 22))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(member.title)
                        .font(.system(size: 15, weight: .bold))
                    HStack(spacing: 4) {
                        Image(systemName: LocatorFormat.icon(for: member.status))
                            .font(.system(size: 9, weight: .bold))
                        Text(member.statusText)
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(LocatorFormat.color(for: member.status))
                    Text(member.addressLine)
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 6) {
                metricTile("Скорость", member.speedText ?? "0 км/ч", icon: "speedometer")
                metricTile("Батарея", member.batteryText ?? "—", icon: "battery.75percent")
                metricTile("Сигнал", LocatorFormat.time(member.tst), icon: "antenna.radiowaves.left.and.right")
            }

            HStack(spacing: 5) {
                Image(systemName: "clock")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
                TimelineView(.periodic(from: .now, by: 15)) { context in
                    Text("последняя точка \(member.liveAgeText(at: context.date)) · \(member.coordsText)")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                }
                Spacer(minLength: 0)
                if let me = tools.locatorState?.members?.first,
                   let distance = member.distanceText(to: me) {
                    Text(distance)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(accent)
                }
            }

            if let trip = member.trip {
                HStack(spacing: 5) {
                    Image(systemName: "car.fill")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.blue)
                    Text("в пути с \(LocatorFormat.time(trip.startedAt)) · \(LocatorTripText.distance(trip.distanceM)) · макс \(Int(trip.maxKmh ?? 0)) км/ч")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }

    private func metricTile(_ title: String, _ value: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 8, weight: .semibold))
                Text(title)
                    .font(.system(size: 8.5, weight: .semibold))
            }
            .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
            .fill(Color.primary.opacity(0.05)))
    }

    // MARK: - Карта с историей

    private func mapCard(_ member: LocatorMember) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 4) {
                ToolSectionHeader(title: "История за 24 часа", icon: "map", tint: accent)
                Text("\(track.count) точек")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 0)
                mapToggle(title: mapStyle.label,
                          icon: "square.stack.3d.up",
                          tint: mapStyle == .osm ? .orange : .blue,
                          active: mapStyle == .osm) {
                    mapStyle = mapStyle.toggled
                }
                Button {
                    Haptics.tap()
                    fullMap = true
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 9.5, weight: .bold))
                        .frame(width: 24, height: 24)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .buttonStyle(.plain)
            }

            LocatorMapCanvas(pins: pins(member), zones: [],
                             tracks: tracks(member), style: mapStyle, camera: camera)
                .frame(height: 190)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.25), lineWidth: 1))

            if track.count < 2 {
                Text("Трек появится, когда телефон пришлёт несколько точек подряд.")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }

    private func mapToggle(title: String, icon: String, tint: Color, active: Bool,
                           action: @escaping () -> Void) -> some View {
        Button {
            Haptics.select()
            action()
        } label: {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 8, weight: .bold))
                Text(title)
                    .font(.system(size: 9, weight: .bold))
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .glassPill(tint: active ? tint : .secondary, active: active)
            .foregroundStyle(active ? tint : Color.secondary)
        }
        .buttonStyle(.plain)
    }

    private func pins(_ member: LocatorMember) -> [LocatorMapPin] {
        guard let coordinate = member.coordinate else { return [] }
        return [LocatorMapPin(id: member.id, coordinate: coordinate, member: member, onTap: {})]
    }

    private func tracks(_ member: LocatorMember) -> [LocatorMapTrack] {
        guard track.count > 1 else { return [] }
        return [LocatorMapTrack(id: member.id, coordinates: track, tint: accent)]
    }

    // MARK: - Временная ссылка

    private func shareCard(_ member: LocatorMember) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            ToolSectionHeader(title: "Поделиться ссылкой", icon: "link", tint: accent)

            Text("Ссылка показывает только этого человека на карте — без доступа к роутеру, сети и остальным. Живёт ровно выбранное время.")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                shareChip("1 час", 3600, member)
                shareChip("24 часа", 86_400, member)
                shareChip("7 дней", 604_800, member)
            }

            if shareBusy {
                ProgressView().scaleEffect(0.7).frame(height: 14)
            }

            if let shareError {
                Text(shareError)
                    .font(.system(size: 10))
                    .foregroundStyle(.red)
            }

            if let share = lastShare, let text = shareURL(share) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(text)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        Button {
                            copy(text, key: "share")
                        } label: {
                            Label(copied == "share" ? "Скопировано" : "Скопировать",
                                  systemImage: copied == "share" ? "checkmark.circle.fill" : "doc.on.doc")
                                .font(.system(size: 11, weight: .semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .glassPill(tint: accent)
                                .foregroundStyle(accent)
                        }
                        .buttonStyle(.plain)

                        Button {
                            Haptics.tap()
                            LocatorFormat.openURL(text)
                        } label: {
                            Label("Открыть", systemImage: "safari")
                                .font(.system(size: 11, weight: .semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .glassPill(tint: .secondary)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        Spacer(minLength: 0)
                        Text(share.expiresText)
                            .font(.system(size: 9))
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(9)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.04)))
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }

    private func shareChip(_ title: String, _ seconds: Int, _ member: LocatorMember) -> some View {
        Button {
            Haptics.select()
            shareError = nil
            shareBusy = true
            Task {
                let link = await tools.createLocatorShare(memberId: member.id, ttlSeconds: seconds)
                lastShare = link
                shareBusy = false
                guard let link, let text = shareURL(link) else {
                    shareError = tools.lastError ?? "не удалось создать ссылку"
                    return
                }
                UIPasteboard.general.string = text
                Haptics.success()
                copied = "share"
            }
        } label: {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .glassPill(tint: accent)
                .foregroundStyle(accent)
        }
        .buttonStyle(.plain)
        .disabled(shareBusy || tools.locatorWorking)
    }

    private func shareURL(_ link: LocatorShareLink) -> String? {
        tools.locatorShareURL(link)
    }

    private var activeLinksCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            ToolSectionHeader(title: "Активные ссылки", icon: "person.badge.clock", tint: accent)

            if links.isEmpty {
                Text("Сейчас никому не открыт доступ по ссылке.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(links) { link in
                    HStack(spacing: 7) {
                        Image(systemName: link.expired == true ? "link.badge.plus" : "link")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(link.expired == true ? Color.secondary : accent)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("…\(String(link.token.suffix(8)))")
                                .font(.system(size: 10.5, design: .monospaced))
                                .lineLimit(1)
                            Text("\(link.expiresText) · создана \(LocatorFormat.time(link.createdAt))")
                                .font(.system(size: 8.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        if let text = shareURL(link) {
                            Button {
                                copy(text, key: link.token)
                            } label: {
                                Image(systemName: copied == link.token ? "checkmark.circle.fill" : "doc.on.doc")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(copied == link.token ? Color.green : Color.secondary)
                                    .frame(width: 24, height: 24)
                            }
                            .buttonStyle(.plain)
                        } else {
                            Text("ссылка появится после первой отправки")
                                .font(.system(size: 8))
                                .foregroundStyle(.tertiary)
                        }
                        Button {
                            Haptics.warning()
                            Task { _ = await tools.revokeLocatorShare(id: link.token) }
                        } label: {
                            Image(systemName: "xmark.circle")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.red.opacity(0.9))
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 3)
                }
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }

    // MARK: - Внешние приложения

    private func mapsCard(_ member: LocatorMember) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "Открыть вне локатора", icon: "arrow.up.right.square", tint: accent)

            HStack(spacing: 6) {
                wideButton("Яндекс.Карты", icon: "map.fill", tint: .orange) {
                    guard let coordinate = member.coordinate else { return }
                    LocatorFormat.openURL(LocatorFormat.yandexLink(coordinate),
                                          fallback: LocatorFormat.yandexWebLink(coordinate))
                }
                wideButton("Apple Карты", icon: "map", tint: .blue) {
                    guard let coordinate = member.coordinate else { return }
                    LocatorFormat.openURL(LocatorFormat.appleLink(coordinate, name: member.title))
                }
            }

            HStack(spacing: 6) {
                wideButton("Signal", icon: "phone.fill", tint: .green) {
                    LocatorFormat.openURL("sgnl://")
                }
                wideButton("SimpleX", icon: "lock.shield.fill", tint: .indigo) {
                    LocatorFormat.openURL("simplex://")
                }
            }

            Text("Кнопки открывают приложение на телефоне: письмо и звонок идут не через локатор, а по вашему обычному защищённому каналу.")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }

    private func wideButton(_ title: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity)
            .glassPill(tint: tint)
            .foregroundStyle(tint)
        }
        .buttonStyle(.plain)
    }

    // MARK: - QR-конфиг OwnTracks

    private func ownTracksCard(_ member: LocatorMember) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "OwnTracks на телефоне", icon: "qrcode", tint: accent)

            Text("Другу нужен бесплатный OwnTracks из App Store. Настройки не набираются руками: он сканирует этот QR — и телефон сам начинает слать точки на роутер.")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)

            if let created = ownTracks, let url = created.configUrl {
                QRCard(payload: url, tint: accent)
                if created.token != nil {
                    Text("токен перевыпущен — старая настройка на телефоне больше не работает")
                        .font(.system(size: 9))
                        .foregroundStyle(.orange)
                }
                Button {
                    copy(url, key: "otrc")
                } label: {
                    Label(copied == "otrc" ? "Ссылка скопирована" : "Скопировать ссылку owntracks:///config",
                          systemImage: copied == "otrc" ? "checkmark.circle.fill" : "doc.on.doc")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity)
                        .glassPill(tint: accent)
                        .foregroundStyle(accent)
                }
                .buttonStyle(.plain)

                Button {
                    Haptics.tap()
                    LocatorFormat.openURL(url)
                } label: {
                    Label("Открыть на этом iPhone", systemImage: "iphone")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity)
                        .glassPill(tint: .secondary)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    confirmRotate = true
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "qrcode")
                            .font(.system(size: 13, weight: .semibold))
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Показать QR-код настройки")
                                .font(.system(size: 12, weight: .semibold))
                            Text("перевыпустит токен участника")
                                .font(.system(size: 9))
                                .opacity(0.8)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity)
                    .glassPill(tint: accent)
                    .foregroundStyle(accent)
                }
                .buttonStyle(.plain)
                .disabled(tools.locatorWorking)
            }

            Text("QR содержит пароль участника — не публикуй скриншот. Если ссылка утекла, перевыпусти токен: старая настройка умрёт.")
                .font(.system(size: 8.5))
                .foregroundStyle(.tertiary)
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }

    // MARK: - Удаление

    private var dangerCard: some View {
        Button {
            Haptics.warning()
            confirmDelete = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "person.crop.circle.badge.minus")
                    .font(.system(size: 12, weight: .semibold))
                Text("Удалить участника")
                    .font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 0)
            }
            .padding(.vertical, 9)
            .padding(.horizontal, 11)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.red.opacity(0.10)))
            .foregroundStyle(.red)
        }
        .buttonStyle(.plain)
    }

    private func copy(_ text: String, key: String) {
        UIPasteboard.general.string = text
        Haptics.success()
        copied = key
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            if copied == key { copied = nil }
        }
    }
}

// MARK: - QR-код

/// QR-код строки (конфиг OwnTracks). Рисуется на месте, без сети.
struct QRCard: View {
    let payload: String
    var tint: Color = .accentColor

    var body: some View {
        VStack(spacing: 6) {
            if let image = QRCode.image(for: payload) {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 168, height: 168)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.white))
            } else {
                Text("Не удалось нарисовать QR — скопируй ссылку ниже.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
            }
            Text("OwnTracks → «Сканировать настройку»")
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Добавить участника

struct V5LocatorAddMemberSheet: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var emoji = "🦊"
    @State private var tid = ""
    @State private var barkKey = ""
    @State private var copied = false

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }
    private let emojiChoices = ["🦊", "🐱", "🐻", "🐼", "🚗", "🌸", "⚡️", "🎧"]

    private var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var created: LocatorMemberCreated? { tools.locatorCreated }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    if let created, let url = created.configUrl, !url.isEmpty {
                        resultCard(created, url: url)
                    } else {
                        formCard
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, 26)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Новый участник")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .onAppear { tools.locatorCreated = nil }
        }
        .presentationDetents([.large])
    }

    private var formCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            ToolSectionHeader(title: "Кто это", icon: "person.badge.plus", tint: accent)

            TextField("Имя", text: $name)
                .font(.system(size: 13))
                .padding(.vertical, 8)
                .padding(.horizontal, 10)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.primary.opacity(0.05)))

            HStack(spacing: 5) {
                ForEach(emojiChoices, id: \.self) { choice in
                    Button {
                        Haptics.tap()
                        emoji = choice
                    } label: {
                        Text(choice)
                            .font(.system(size: 17))
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(emoji == choice ? accent.opacity(0.22) : Color.primary.opacity(0.05)))
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("TID")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                    TextField("FI", text: $tid)
                        .font(.system(size: 12, design: .monospaced))
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .padding(.vertical, 6)
                        .padding(.horizontal, 9)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(0.05)))
                }
                .frame(width: 76)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Bark-ключ (необязательно)")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                    TextField("ключ пушей", text: $barkKey)
                        .font(.system(size: 11, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 9)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(0.05)))
                }
            }

            Text("TID — две буквы для телефона в OwnTracks (у Fibeo «FI»). Bark-ключ нужен, чтобы человек получал пуши о геозонах, сообщениях и SOS.")
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)

            Button {
                Haptics.tap()
                Task {
                    _ = await tools.createLocatorMember(name: cleanName, emoji: emoji,
                                                        tid: tid, barkKey: barkKey)
                }
            } label: {
                HStack(spacing: 7) {
                    if tools.locatorWorking {
                        ProgressView().scaleEffect(0.7).tint(.white)
                    } else {
                        Image(systemName: "person.crop.circle.badge.checkmark")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    Text("Создать и получить QR")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(cleanName.isEmpty ? Color.primary.opacity(0.08) : accent))
                .foregroundStyle(cleanName.isEmpty ? Color.secondary : Color.white)
            }
            .buttonStyle(.plain)
            .disabled(cleanName.isEmpty || tools.locatorWorking)

            if let error = tools.lastError, tools.locatorCreated == nil {
                Text(error)
                    .font(.system(size: 10))
                    .foregroundStyle(.red)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }

    private func resultCard(_ created: LocatorMemberCreated, url: String) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.green)
                Text("\(created.member?.emoji ?? emoji) \(created.member?.title ?? cleanName) добавлен")
                    .font(.system(size: 13, weight: .bold))
                Spacer(minLength: 0)
            }

            QRCard(payload: url, tint: accent)

            Text("Отправь другу QR: OwnTracks → «Настройки» → «Разрешить конфигурацию по URI/файлу» → отсканировать. Пароль участника внутри QR — не публикуй скриншот.")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)

            Button {
                UIPasteboard.general.string = url
                Haptics.success()
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { copied = false }
            } label: {
                Label(copied ? "Ссылка скопирована" : "Скопировать owntracks:///config",
                      systemImage: copied ? "checkmark.circle.fill" : "doc.on.doc")
                    .font(.system(size: 11.5, weight: .semibold))
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                    .glassPill(tint: accent)
                    .foregroundStyle(accent)
            }
            .buttonStyle(.plain)

            if let warning = created.warning, !warning.isEmpty {
                Text(warning)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.orange)
            }

            Button {
                dismiss()
            } label: {
                Text("Готово")
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(accent.opacity(0.16)))
                    .foregroundStyle(accent)
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }
}

// MARK: - Добавить место

struct V5LocatorAddPlaceSheet: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    let members: [LocatorMember]
    var selectedMemberID: Int?

    @State private var name = ""
    @State private var icon = "🏠"
    @State private var radius: Double = 150
    @State private var lat = ""
    @State private var lon = ""
    @State private var privacy = false
    // v6.4: выбор места точкой на карте — двигаешь карту, координаты подхватываются
    @State private var camera: LocatorMapCamera = .initial
    @State private var mapStyle: LocatorMapStyle = .apple
    @State private var center: CLLocationCoordinate2D?
    @State private var metersPerPoint: Double = 1

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }
    private let icons = ["🏠", "💼", "🏫", "🏋️", "🛒", "🏥", "🌳", "📍"]

    private var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var latitude: Double? { Double(lat.replacingOccurrences(of: ",", with: ".")) }
    private var longitude: Double? { Double(lon.replacingOccurrences(of: ",", with: ".")) }
    private var canSave: Bool {
        guard !cleanName.isEmpty, let latitude, let longitude else { return false }
        return (-90...90).contains(latitude) && (-180...180).contains(longitude)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    pickerCard
                    formCard
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, 26)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Новое место")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .onAppear {
                if center == nil,
                   let member = members.first(where: { $0.id == selectedMemberID }) ?? members.first,
                   let coordinate = member.coordinate {
                    center = coordinate
                    camera = .focus(coordinate, meters: 700)
                    lat = String(format: "%.6f", coordinate.latitude)
                    lon = String(format: "%.6f", coordinate.longitude)
                }
            }
        }
        .presentationDetents([.large])
    }

    // MARK: - Карта-прицел

    private var pickerCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 4) {
                ToolSectionHeader(title: "Точка на карте", icon: "scope", tint: accent)
                Spacer(minLength: 0)
                Text(center.map { String(format: "%.5f, %.5f", $0.latitude, $0.longitude) }
                     ?? "двигай карту")
                    .font(.system(size: 8.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                Button {
                    Haptics.select()
                    mapStyle = mapStyle.toggled
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "square.stack.3d.up")
                            .font(.system(size: 8, weight: .bold))
                        Text(mapStyle.label)
                            .font(.system(size: 9, weight: .bold))
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .glassPill(tint: mapStyle == .osm ? .orange : .blue)
                    .foregroundStyle(mapStyle == .osm ? Color.orange : Color.blue)
                }
                .buttonStyle(.plain)
            }

            ZStack {
                LocatorMapCanvas(pins: memberPins, zones: [], tracks: [],
                                 style: mapStyle, camera: camera,
                                 onRegionChange: { coordinate, scale in
                                     center = coordinate
                                     metersPerPoint = scale
                                     let latitude = String(format: "%.6f", coordinate.latitude)
                                     let longitude = String(format: "%.6f", coordinate.longitude)
                                     if lat != latitude { lat = latitude }
                                     if lon != longitude { lon = longitude }
                                 })
                    .frame(height: 210)

                LocatorPickerOverlay(radiusMeters: radius,
                                     metersPerPoint: metersPerPoint,
                                     tint: accent)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.25), lineWidth: 1))

            Text("Двигай карту — координаты под прицелом подхватываются сами. Круг — это радиус геозоны \(Int(radius)) м; выход за него плюс 30 м сервер считает «вышел».")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }

    private var memberPins: [LocatorMapPin] {
        members.compactMap { member -> LocatorMapPin? in
            guard let coordinate = member.coordinate else { return nil }
            return LocatorMapPin(id: member.id, coordinate: coordinate, member: member, onTap: {})
        }
    }

    private var formCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            ToolSectionHeader(title: "Место", icon: "mappin.and.ellipse", tint: accent)

            TextField("Название — Дом, Работа, Школа", text: $name)
                .font(.system(size: 13))
                .padding(.vertical, 8)
                .padding(.horizontal, 10)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.primary.opacity(0.05)))

            HStack(spacing: 5) {
                ForEach(icons, id: \.self) { choice in
                    Button {
                        Haptics.tap()
                        icon = choice
                    } label: {
                        Text(choice)
                            .font(.system(size: 17))
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(icon == choice ? accent.opacity(0.22) : Color.primary.opacity(0.05)))
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("Радиус")
                        .font(.system(size: 10.5, weight: .semibold))
                    Spacer(minLength: 0)
                    Text("\(Int(radius)) м")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(accent)
                }
                Slider(value: $radius, in: 50...1000, step: 25)
                    .tint(accent)
                Text("Внутри этого круга сервер считает человека «на месте»; выход за него плюс 30 м — уже «вышел».")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
            }

            ToolSectionHeader(title: "Координаты", icon: "location", tint: accent)

            HStack(spacing: 6) {
                TextField("широта", text: $lat)
                    .font(.system(size: 12, design: .monospaced))
                    .keyboardType(.numbersAndPunctuation)
                    .padding(.vertical, 7)
                    .padding(.horizontal, 9)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.05)))
                    .onSubmit { focusEnteredCoordinate() }
                TextField("долгота", text: $lon)
                    .font(.system(size: 12, design: .monospaced))
                    .keyboardType(.numbersAndPunctuation)
                    .padding(.vertical, 7)
                    .padding(.horizontal, 9)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.05)))
                    .onSubmit { focusEnteredCoordinate() }
            }

            Menu {
                ForEach(members) { member in
                    Button {
                        Haptics.select()
                        guard let coordinate = member.coordinate else { return }
                        lat = String(format: "%.6f", coordinate.latitude)
                        lon = String(format: "%.6f", coordinate.longitude)
                        center = coordinate
                        camera = .focus(coordinate, meters: 700)
                    } label: {
                        Label("\(member.emoji) \(member.title) · \(member.coordsText)",
                              systemImage: member.id == selectedMemberID ? "location.fill" : "location")
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "location.fill")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Взять текущие координаты участника")
                        .font(.system(size: 11, weight: .semibold))
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 8, weight: .bold))
                }
                .padding(.vertical, 7)
                .padding(.horizontal, 10)
                .glassPill(tint: accent)
                .foregroundStyle(accent)
            }
            .disabled(members.isEmpty)

            Toggle(isOn: $privacy) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Зона приватности")
                        .font(.system(size: 12, weight: .semibold))
                    Text("друзьям и по временным ссылкам показывается только примерный круг, без точного адреса")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
            }
            .tint(accent)

            Button {
                Haptics.tap()
                guard let latitude, let longitude else { return }
                Task {
                    let ok = await tools.createLocatorPlace(name: cleanName, lat: latitude, lon: longitude,
                                                            radiusM: Int(radius), icon: icon,
                                                            isPrivacyZone: privacy)
                    if ok { dismiss() }
                }
            } label: {
                HStack(spacing: 7) {
                    if tools.locatorWorking {
                        ProgressView().scaleEffect(0.7).tint(.white)
                    } else {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    Text("Добавить место")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(canSave ? accent : Color.primary.opacity(0.08)))
                .foregroundStyle(canSave ? Color.white : Color.secondary)
            }
            .buttonStyle(.plain)
            .disabled(!canSave || tools.locatorWorking)
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }

    /// Ввёл координаты руками и нажал Return — карта летит туда.
    private func focusEnteredCoordinate() {
        guard let latitude, let longitude else { return }
        let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        center = coordinate
        camera = .focus(coordinate, meters: 700)
        Haptics.select()
    }
}

// MARK: - Уведомление о месте

struct V5LocatorSubscriptionSheet: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    let subscriptionID: Int?
    let members: [LocatorMember]
    let places: [LocatorPlace]

    @State private var memberID = 0
    @State private var placeID = 0
    @State private var onEnter = true
    @State private var onExit = true
    @State private var quiet = true
    @State private var quietStart = 22
    @State private var quietEnd = 7
    // v6.4: триггеры помимо геозон и быстрое создание места с карты
    @State private var onMoveStart = false
    @State private var onStop = false
    @State private var onSpeedOver = false
    @State private var speedLimit = 90
    @State private var onNewPlace = false
    @State private var onLowBatteryAway = false
    @State private var addPlace = false

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }

    /// Свежий список мест: своё только что созданное место уже здесь,
    /// даже если экран получил старую копию.
    private var allPlaces: [LocatorPlace] {
        let live = tools.locatorState?.places ?? []
        return live.isEmpty ? places : live
    }

    private var canSave: Bool { memberID != 0 }

    private func hhmm(_ hour: Int) -> String { String(format: "%02d:00", hour) }

    private let speedChoices = [70, 90, 110, 130]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    formCard
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, 26)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Уведомление")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .onAppear {
                if memberID == 0 { memberID = members.first?.id ?? 0 }
                if let id = subscriptionID,
                   let sub = tools.locatorState?.subscriptions?.first(where: { $0.id == id }) {
                    memberID = sub.targetMemberId ?? memberID
                    placeID = sub.placeId ?? 0
                    onEnter = sub.onEnter ?? true
                    onExit = sub.onExit ?? true
                    onMoveStart = sub.onMoveStart ?? false
                    onStop = sub.onStop ?? false
                    onSpeedOver = sub.onSpeedOver ?? false
                    speedLimit = sub.speedLimitKmh ?? 90
                    onNewPlace = sub.onNewPlace ?? false
                    onLowBatteryAway = sub.onLowBatteryAway ?? false
                    if let start = sub.quietStartMin { quietStart = start / 60 }
                    if let end = sub.quietEndMin { quietEnd = end / 60 }
                    quiet = sub.quietStartMin != nil && sub.quietEndMin != nil
                }
            }
            .sheet(isPresented: $addPlace) {
                V5LocatorAddPlaceSheet(members: members, selectedMemberID: memberID)
                    .environmentObject(tools)
                    .environmentObject(theme)
            }
        }
        .presentationDetents([.large])
    }

    private var formCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            ToolSectionHeader(title: "О ком и где", icon: "bell.badge", tint: accent)

            Menu {
                ForEach(members) { member in
                    Button {
                        Haptics.select()
                        memberID = member.id
                    } label: {
                        Label("\(member.emoji) \(member.title)",
                              systemImage: memberID == member.id ? "checkmark.circle.fill" : "circle")
                    }
                }
            } label: {
                pickerRow(title: "Кто", value: members.first(where: { $0.id == memberID }).map { "\($0.emoji) \($0.title)" } ?? "выбрать")
            }
            .disabled(members.isEmpty)

            Menu {
                Button {
                    Haptics.select()
                    placeID = 0
                } label: {
                    Label("Любое место", systemImage: placeID == 0 ? "checkmark.circle.fill" : "circle")
                }
                ForEach(allPlaces) { place in
                    Button {
                        Haptics.select()
                        placeID = place.id
                    } label: {
                        Label("\(place.emoji) \(place.title)",
                              systemImage: placeID == place.id ? "checkmark.circle.fill" : "circle")
                    }
                }
            } label: {
                pickerRow(title: "Где", value: allPlaces.first(where: { $0.id == placeID }).map { "\($0.emoji) \($0.title)" } ?? "любое место")
            }

            // v6.4: место можно создать прямо отсюда, с картой-прицелом —
            // не надо уходить на вкладку «Геозоны» и искать, где это делается.
            Button {
                Haptics.tap()
                addPlace = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Новое место на карте")
                        .font(.system(size: 11.5, weight: .semibold))
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 7)
                .padding(.horizontal, 10)
                .glassPill(tint: accent)
                .foregroundStyle(accent)
            }
            .buttonStyle(.plain)

            Toggle(isOn: $onEnter) {
                Text("Пришёл")
                    .font(.system(size: 12, weight: .semibold))
            }
            .tint(accent)

            Toggle(isOn: $onExit) {
                Text("Ушёл")
                    .font(.system(size: 12, weight: .semibold))
            }
            .tint(accent)

            Divider().opacity(0.3)

            // v6.4: события помимо геозон — работают по человеку, а не по месту.
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 4) {
                    Image(systemName: "bolt.badge.clock")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(accent)
                    Text("Ещё события")
                        .font(.system(size: 11.5, weight: .bold))
                    Spacer(minLength: 0)
                }

                Toggle(isOn: $onMoveStart) {
                    triggerLabel("Начал движение", "ушёл из зоны или тронулся с места")
                }
                .tint(accent)

                Toggle(isOn: $onStop) {
                    triggerLabel("Остановился", "встал после движения — удобно встречать")
                }
                .tint(accent)

                Toggle(isOn: $onSpeedOver) {
                    triggerLabel("Превышение скорости", "порог \(speedLimit) км/ч")
                }
                .tint(accent)

                if onSpeedOver {
                    HStack(spacing: 6) {
                        ForEach(speedChoices, id: \.self) { limit in
                            V5Chip(title: "\(limit)",
                                   icon: "speedometer",
                                   tint: accent,
                                   active: speedLimit == limit) {
                                speedLimit = limit
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }

                Toggle(isOn: $onNewPlace) {
                    triggerLabel("Новое место", "стоит дольше 15 мин вне всех зон")
                }
                .tint(accent)

                Toggle(isOn: $onLowBatteryAway) {
                    triggerLabel("Заряд < 20% вне дома", "телефон садится, а он не дома")
                }
                .tint(accent)
            }

            Divider().opacity(0.3)

            Toggle(isOn: $quiet) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Тихие часы")
                        .font(.system(size: 12, weight: .semibold))
                    Text("ночью пуш не придёт — событие запишется в журнал и догонит утром")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
            }
            .tint(accent)

            if quiet {
                HStack(spacing: 6) {
                    hourMenu(title: "с", value: $quietStart)
                    hourMenu(title: "до", value: $quietEnd)
                    Spacer(minLength: 0)
                }
            }

            Button {
                Haptics.tap()
                let start = quiet ? quietStart * 60 : nil
                let end = quiet ? quietEnd * 60 : nil
                Task {
                    let ok = await tools.setLocatorSubscription(
                        id: subscriptionID,
                        targetMemberId: memberID,
                        placeId: placeID == 0 ? nil : placeID,
                        onEnter: onEnter,
                        onExit: onExit,
                        quietStartMin: start,
                        quietEndMin: end,
                        enabled: true,
                        onMoveStart: onMoveStart,
                        onStop: onStop,
                        onSpeedOver: onSpeedOver,
                        speedLimitKmh: speedLimit,
                        onNewPlace: onNewPlace,
                        onLowBatteryAway: onLowBatteryAway)
                    if ok { dismiss() }
                }
            } label: {
                HStack(spacing: 7) {
                    if tools.locatorWorking {
                        ProgressView().scaleEffect(0.7).tint(.white)
                    } else {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    Text(subscriptionID == nil ? "Включить уведомление" : "Сохранить")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(canSave ? accent : Color.primary.opacity(0.08)))
                .foregroundStyle(canSave ? Color.white : Color.secondary)
            }
            .buttonStyle(.plain)
            .disabled(!canSave || tools.locatorWorking)
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }

    private func triggerLabel(_ title: String, _ hint: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
            Text(hint)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
        }
    }

    private func pickerRow(title: String, value: String) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
            Spacer(minLength: 0)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 10)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
            .fill(Color.primary.opacity(0.05)))
    }

    private func hourMenu(title: String, value: Binding<Int>) -> some View {
        Menu {
            ForEach(0..<24, id: \.self) { hour in
                Button(hhmm(hour)) {
                    Haptics.select()
                    value.wrappedValue = hour
                }
            }
        } label: {
            HStack(spacing: 3) {
                Text("\(title) \(hhmm(value.wrappedValue))")
                    .font(.system(size: 10.5, weight: .semibold))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 7, weight: .bold))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .glassPill(tint: accent)
            .foregroundStyle(accent)
        }
    }
}

// MARK: - Конфиг OwnTracks (отдельная шторка)

struct V5LocatorOwnTracksSheet: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    let memberId: Int
    @State private var copied = false

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }
    private var member: LocatorMember? {
        tools.locatorState?.members?.first(where: { $0.id == memberId })
    }
    private var url: String? {
        guard let created = tools.locatorCreated, created.member?.id == memberId else { return nil }
        return created.configUrl
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 9) {
                        ToolSectionHeader(title: "Настройка телефона", icon: "qrcode", tint: accent)
                        if let url {
                            QRCard(payload: url, tint: accent)
                            Button {
                                UIPasteboard.general.string = url
                                Haptics.success()
                                copied = true
                            } label: {
                                Label(copied ? "Скопировано" : "Скопировать ссылку",
                                      systemImage: copied ? "checkmark.circle.fill" : "doc.on.doc")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .padding(.vertical, 8)
                                    .frame(maxWidth: .infinity)
                                    .glassPill(tint: accent)
                                    .foregroundStyle(accent)
                            }
                            .buttonStyle(.plain)
                        } else {
                            Text("Конфиг ещё не создан — открой участника и нажми «Показать QR-код настройки».")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                        Text("Порядок на телефоне: OwnTracks → Настройки → «Разрешить конфигурацию по URI/файлу», затем сканировать QR. В приложении появятся режим HTTP, адрес `/ingest`, логин `locator-\(memberId)` и места из базы.")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                    }
                    .padding(12)
                    .glassCard(corner: 18, tint: nil, padding: 0)
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, 26)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle(member?.title ?? "OwnTracks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
    }
}

// MARK: - Редактирование участника (v6.4)

/// Правка профиля: имя, эмодзи, цвет, TID и личный Bark-ключ.
/// Всё уходит одним `POST /api/members/<id>` — сервер обновляет только
/// переданные поля, поэтому пустой Bark-ключ не стирает старый, пока его
/// не трогали.
struct V5LocatorEditMemberSheet: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss

    let memberId: Int

    @State private var name = ""
    @State private var emoji = "🙂"
    @State private var color = "#0A84FF"
    @State private var tid = ""
    @State private var barkKey = ""
    @State private var barkTouched = false
    @State private var clearBark = false
    @State private var loaded = false

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }
    private var member: LocatorMember? {
        tools.locatorState?.members?.first(where: { $0.id == memberId })
    }
    private let emojiChoices = ["🩷", "🦊", "🐱", "🐻", "🐼", "🚗", "🌸", "⚡️", "🎧", "🐶"]
    private let colorChoices = ["#0A84FF", "#FF9F0A", "#30D158", "#FF375F",
                                "#BF5AF2", "#FFD60A", "#64D2FF", "#8E8E93"]

    private var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool { !cleanName.isEmpty && !tools.locatorWorking }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    formCard
                    hintCard
                }
                .padding(.horizontal, 14)
                .padding(.top, 4)
                .padding(.bottom, 26)
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Редактировать")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") { save() }
                        .font(.system(size: 13, weight: .semibold))
                        .disabled(!canSave)
                }
            }
            .onAppear(perform: load)
        }
        .presentationDetents([.large])
    }

    private func load() {
        guard !loaded, let member else { return }
        loaded = true
        name = member.title
        emoji = member.emoji
        color = member.color ?? "#0A84FF"
        tid = ""
    }

    private var formCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                ZStack {
                    Circle()
                        .fill((Color(hexString: color) ?? .blue).opacity(0.18))
                        .frame(width: 44, height: 44)
                    Circle()
                        .strokeBorder(Color(hexString: color) ?? .blue, lineWidth: 2)
                        .frame(width: 44, height: 44)
                    Text(emoji)
                        .font(.system(size: 20))
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(cleanName.isEmpty ? "Участник" : cleanName)
                        .font(.system(size: 14, weight: .bold))
                    Text(member?.compactLine ?? "—")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }

            ToolSectionHeader(title: "Имя", icon: "person.text.rectangle", tint: accent)
            TextField("Имя", text: $name)
                .font(.system(size: 13))
                .padding(.vertical, 8)
                .padding(.horizontal, 10)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.primary.opacity(0.05)))

            ToolSectionHeader(title: "Эмодзи", icon: "face.smiling", tint: accent)
            HStack(spacing: 5) {
                ForEach(emojiChoices, id: \.self) { choice in
                    Button {
                        Haptics.tap()
                        emoji = choice
                    } label: {
                        Text(choice)
                            .font(.system(size: 16))
                            .frame(width: 31, height: 31)
                            .background(Circle().fill(emoji == choice ? accent.opacity(0.22)
                                                                      : Color.primary.opacity(0.05)))
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }

            ToolSectionHeader(title: "Цвет", icon: "paintpalette", tint: accent)
            HStack(spacing: 6) {
                ForEach(colorChoices, id: \.self) { hex in
                    Button {
                        Haptics.tap()
                        color = hex
                    } label: {
                        Circle()
                            .fill(Color(hexString: hex) ?? .blue)
                            .frame(width: 26, height: 26)
                            .overlay(
                                Circle().strokeBorder(Color.primary.opacity(color == hex ? 0.75 : 0.08),
                                                      lineWidth: color == hex ? 2 : 1)
                            )
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }

            ToolSectionHeader(title: "TID и ключ пушей", icon: "key", tint: accent)
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("TID")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                    TextField(member?.tid ?? "FI", text: $tid)
                        .font(.system(size: 12, design: .monospaced))
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .padding(.vertical, 6)
                        .padding(.horizontal, 9)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(0.05)))
                }
                .frame(width: 76)

                VStack(alignment: .leading, spacing: 2) {
                    Text(member?.hasBarkKey == true && !clearBark
                         ? "Bark-ключ задан · новый заменит"
                         : "Bark-ключ")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                    TextField("ключ пушей", text: $barkKey)
                        .font(.system(size: 11, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onChange(of: barkKey) { _, _ in barkTouched = true }
                        .padding(.vertical, 6)
                        .padding(.horizontal, 9)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(0.05)))
                }
            }

            if member?.hasBarkKey == true {
                Button {
                    Haptics.warning()
                    clearBark = true
                    barkKey = ""
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: clearBark ? "checkmark.circle.fill" : "trash")
                            .font(.system(size: 10, weight: .semibold))
                        Text(clearBark ? "Ключ будет очищен при сохранении"
                                       : "Очистить Bark-ключ")
                            .font(.system(size: 10.5, weight: .semibold))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(clearBark ? Color.red : Color.secondary)
                }
                .buttonStyle(.plain)
            }

            Button(action: save) {
                HStack(spacing: 7) {
                    if tools.locatorWorking {
                        ProgressView().scaleEffect(0.7).tint(.white)
                    } else {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    Text("Сохранить профиль")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(canSave ? accent : Color.primary.opacity(0.08)))
                .foregroundStyle(canSave ? Color.white : Color.secondary)
            }
            .buttonStyle(.plain)
            .disabled(!canSave)

            if let error = tools.lastError {
                Text(error)
                    .font(.system(size: 10))
                    .foregroundStyle(.red)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }

    private var hintCard: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: "info.circle")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(accent)
                Text("Что важно знать")
                    .font(.system(size: 11.5, weight: .bold))
                Spacer(minLength: 0)
            }
            Text("TID — те же две буквы, что в OwnTracks на телефоне этого человека: по ним сервер понимает переходы геозон. Если поменять его здесь, на телефоне настройку надо обновить (QR в шторке участника).")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
            Text("Bark-ключ — личный ключ пушей. Без него человек не получит пуши о геозонах, сообщениях и SOS. Пустое поле ключ не стирает: для очистки есть отдельная кнопка.")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }

    private func save() {
        guard canSave else { return }
        let keyToSend: String? = clearBark ? "" : (barkTouched ? barkKey : nil)
        Task {
            let ok = await tools.updateLocatorMember(id: memberId,
                                                     name: cleanName,
                                                     emoji: emoji,
                                                     color: color,
                                                     tid: tid.isEmpty ? (member?.tid ?? "") : tid,
                                                     barkKey: keyToSend)
            if ok { dismiss() }
        }
    }
}

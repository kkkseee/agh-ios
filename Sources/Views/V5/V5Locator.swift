import MapKit
import SwiftUI
import UIKit

// MARK: - v6.3: «Локатор» — круг семьи на карте
//
// На телефонах в фоне работает OwnTracks (App Store), он шлёт точки на сервер
// Локатора на Flint 4 (адрес сервера приходит из его же ответов, в коде его нет).
// Сервер сам понимает «на месте / едет / идёт / нет связи / телефон сел», держит
// геозоны, собирает поездки и шлёт пуши в Bark. Этот экран — лицевая часть:
// живая карта круга, карточки людей, геозоны с уведомлениями, чат и SOS.
//
// Данные и действия идут через CGI `/cgi-bin/locator` (см. ToolsClient):
// состояние — `GET /api/state`, история — `/api/members/<id>/history`,
// остальное — `POST` с тем же форматом, что у сервера.

// MARK: - Точки для карты

/// Участник с координатами — маркер на карте.
struct LocatorMapPin: Identifiable {
    let id: Int
    let coordinate: CLLocationCoordinate2D
    let member: LocatorMember
    let onTap: () -> Void
}

/// Круг геозоны (или зоны приватности) на карте.
struct LocatorMapZone: Identifiable {
    let id: Int
    let center: CLLocationCoordinate2D
    let radius: CLLocationDistance
    let tint: Color
}

/// Трек участника: одна ломаная (отдельный тип, чтобы внутри `Map` не было
/// условий — только `ForEach` по готовым элементам).
struct LocatorMapTrack: Identifiable {
    let id: Int
    let coordinates: [CLLocationCoordinate2D]
    let tint: Color
}

// MARK: - Координаты и подписи

extension LocatorMember {
    var coordinate: CLLocationCoordinate2D? {
        guard let lat, let lon else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }
}

extension LocatorPlace {
    var coordinate: CLLocationCoordinate2D? {
        guard let lat, let lon else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }
}

extension LocatorPoint {
    var coordinate: CLLocationCoordinate2D? {
        guard let lat, let lon else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }
}

/// Общие мелочи экрана: цвета статусов, время, ссылки на карты.
enum LocatorFormat {
    static let hm: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "HH:mm"
        return f
    }()

    static let hmDay: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "d MMM, HH:mm"
        return f
    }()

    static func color(for status: String?) -> Color {
        switch status ?? "unknown" {
        case "at_place": return .green
        case "driving": return .blue
        case "walking": return .teal
        case "stationary": return .orange
        case "offline": return .gray
        case "battery_dead": return .red
        default: return .secondary
        }
    }

    static func icon(for status: String?) -> String {
        switch status ?? "unknown" {
        case "at_place": return "house.fill"
        case "driving": return "car.fill"
        case "walking": return "figure.walk"
        case "stationary": return "pause.circle.fill"
        case "offline": return "wifi.slash"
        case "battery_dead": return "battery.0percent"
        default: return "questionmark.circle"
        }
    }

    /// Время точки «14:32» или «16 дек, 14:32», если это не сегодня.
    static func time(_ ts: Double?) -> String {
        guard let ts else { return "—" }
        let date = Date(timeIntervalSince1970: ts)
        if Calendar.current.isDateInToday(date) { return hm.string(from: date) }
        return hmDay.string(from: date)
    }

    /// Область карты, в которую влезают все точки, с запасом по краям.
    static func region(for points: [CLLocationCoordinate2D]) -> MKCoordinateRegion? {
        guard let first = points.first else { return nil }
        var minLat = first.latitude
        var maxLat = first.latitude
        var minLon = first.longitude
        var maxLon = first.longitude
        for point in points {
            minLat = min(minLat, point.latitude)
            maxLat = max(maxLat, point.latitude)
            minLon = min(minLon, point.longitude)
            maxLon = max(maxLon, point.longitude)
        }
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2,
                                            longitude: (minLon + maxLon) / 2)
        // Минимум 0.012° (~1.3 км) — иначе одинокая точка уходит в максимальный зум.
        let latSpan = max((maxLat - minLat) * 1.7, 0.012)
        let lonSpan = max((maxLon - minLon) * 1.7, 0.012)
        return MKCoordinateRegion(center: center,
                                  span: MKCoordinateSpan(latitudeDelta: latSpan,
                                                         longitudeDelta: lonSpan))
    }

    static func region(around coordinate: CLLocationCoordinate2D, meters: Double = 900) -> MKCoordinateRegion {
        let degrees = max(meters, 200) / 111_000
        return MKCoordinateRegion(center: coordinate,
                                  span: MKCoordinateSpan(latitudeDelta: degrees,
                                                         longitudeDelta: degrees))
    }

    /// `yandexmaps://maps.yandex.ru/?pt=lon,lat&z=16&l=map` — приложение,
    /// а если его нет, экран сам откроет веб-ссылку (см. `openMaps`).
    static func yandexLink(_ coordinate: CLLocationCoordinate2D) -> String {
        String(format: "yandexmaps://maps.yandex.ru/?pt=%.6f,%.6f&z=17&l=map",
               coordinate.longitude, coordinate.latitude)
    }

    static func yandexWebLink(_ coordinate: CLLocationCoordinate2D) -> String {
        String(format: "https://yandex.ru/maps/?pt=%.6f,%.6f&z=17&l=map",
               coordinate.longitude, coordinate.latitude)
    }

    static func appleLink(_ coordinate: CLLocationCoordinate2D, name: String) -> String {
        String(format: "http://maps.apple.com/?ll=%.6f,%.6f&q=%@&z=16",
               coordinate.latitude, coordinate.longitude,
               name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")
    }

    /// Открыть ссылку; если приложения со такой схемой на телефоне нет,
    /// открывается веб-вариант из `fallback`.
    static func openURL(_ link: String, fallback: String? = nil) {
        guard let url = URL(string: link) else { return }
        UIApplication.shared.open(url, options: [:]) { opened in
            guard !opened, let fallback, let web = URL(string: fallback) else { return }
            UIApplication.shared.open(web)
        }
    }
}

// MARK: - Маркер участника

struct LocatorMapMarker: View {
    let member: LocatorMember
    var onTap: (() -> Void)? = nil

    private var tint: Color { LocatorFormat.color(for: member.status) }

    var body: some View {
        VStack(spacing: 2) {
            ZStack {
                Circle()
                    .fill(Color(uiColor: .systemBackground))
                    .frame(width: 32, height: 32)
                    .shadow(color: Color.black.opacity(0.28), radius: 3, y: 1)
                Circle()
                    .strokeBorder(tint, lineWidth: 3)
                    .frame(width: 32, height: 32)
                Text(member.emoji)
                    .font(.system(size: 16))
            }
            HStack(spacing: 3) {
                Text(member.title)
                    .font(.system(size: 8.5, weight: .bold))
                    .lineLimit(1)
                if let heading = member.heading, !heading.isEmpty {
                    Text(heading)
                        .font(.system(size: 7.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(Color(uiColor: .systemBackground).opacity(0.82)))
            .foregroundStyle(.primary)
        }
        .contentShape(Rectangle())
        .onTapGesture { onTap?() }
    }
}

// MARK: - Карта

// v6.4: сама карта живёт в `V5LocatorMap.swift` (MKMapView + слой OSM +
// переключатель трека + полноэкранный режим). Здесь — только сборка данных
// для неё: маркеры, круги геозон и ломаная выбранного человека.

// MARK: - Экран «Локатор»

enum LocatorTab: String, CaseIterable, Identifiable {
    case people = "Люди"
    case zones = "Геозоны"
    case chat = "Чат и SOS"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .people: return "person.2.fill"
        case .zones: return "mappin.and.ellipse"
        case .chat: return "bubble.left.and.exclamationmark.bubble.right"
        }
    }
}

/// Что открывается шторкой поверх экрана.
enum LocatorSheet: Identifiable {
    case member(Int)
    case editMember(Int)
    case addMember
    case addPlace
    case subscription(Int?)
    case ownTracks(Int)

    var id: String {
        switch self {
        case .member(let value): return "member-\(value)"
        case .editMember(let value): return "edit-\(value)"
        case .addMember: return "add-member"
        case .addPlace: return "add-place"
        case .subscription(let value): return "sub-\(value ?? 0)"
        case .ownTracks(let value): return "otr-\(value)"
        }
    }
}

struct V5LocatorView: View {
    @EnvironmentObject var tools: ToolsClient
    @EnvironmentObject var theme: ThemeSettings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    @State private var tab: LocatorTab = .people
    /// v6.5: служба Локатора на роутере включена?
    @State private var serviceOn = true
    @State private var serviceLoaded = false
    @State private var camera: LocatorMapCamera = .initial
    @State private var mapStyle: LocatorMapStyle = .apple
    @State private var showsTrack = true
    @State private var fullMap = false
    @State private var selectedMemberID: Int?
    @State private var sheet: LocatorSheet?
    @State private var confirmSOS = false
    @State private var sosNote = ""
    @State private var chatText = ""
    @State private var chatRecipient: Int?
    @State private var confirmDeleteMember: Int?
    @State private var confirmDeletePlace: Int?
    @State private var didFocus = false
    @AppStorage("v63_locator_sender") private var senderID = 0
    @AppStorage("v63_locator_low_battery") private var lowBatteryOn = true
    @AppStorage("v63_locator_offline_repeat") private var offlineRepeatOn = true
    @State private var gpsFilterOn = true

    private var accent: Color { theme.accent ?? Color(red: 0.41, green: 0.76, blue: 0.49) }
    private var state: LocatorState? { tools.locatorState }
    private var members: [LocatorMember] { state?.members ?? [] }
    private var places: [LocatorPlace] { state?.places ?? [] }
    private var subscriptions: [LocatorSubscription] { state?.subscriptions ?? [] }
    private var shareLinks: [LocatorShareLink] { state?.shareLinks ?? [] }
    private var messages: [LocatorMessage] { tools.locatorMessages }

    /// Выбранный человек: им подсвечивается трек на карте и адресат SOS.
    private var selectedMember: LocatorMember? {
        if let selectedMemberID, let found = members.first(where: { $0.id == selectedMemberID }) {
            return found
        }
        return members.first
    }

    /// От чьего имени пишем и шлём check-in / SOS.
    private var sender: LocatorMember? {
        if senderID != 0, let found = members.first(where: { $0.id == senderID }) { return found }
        return members.first
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 6) {
                serviceCard
                if serviceOn {
                    mapBoard
                    tabBar
                    contentScroll
                } else {
                    offCard
                }
            }
            .background(AuroraBackground(accent: accent).opacity(0.9))
            .navigationTitle("Локатор")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Haptics.tap()
                        Task { await refreshAll() }
                    } label: {
                        if tools.isLoadingLocator {
                            ProgressView().scaleEffect(0.75)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(tools.isLoadingLocator)
                    .accessibilityLabel("Обновить")
                }
            }
            .task(id: serviceOn) {
                if !serviceLoaded {
                    await tools.loadLocatorService()
                    serviceLoaded = true
                    let running = tools.locatorService?.running ?? true
                    if running != serviceOn {
                        serviceOn = running
                        return          // задача перезапустится с новым id
                    }
                }
                guard serviceOn else { return }
                await refreshAll()
                // v6.5: нагрев iPhone. Раньше состояние опрашивалось каждые 20 с,
                // а возраст «8 мин назад» тикал каждые 15 с — карта и список
                // перерисовывались без остановки. Теперь раз в минуту, только
                // пока экран активен и Локатор включён; каждые 5 минут — переписка
                // и трек.
                var tick = 0
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 60 * 1_000_000_000)
                    if Task.isCancelled { break }
                    guard scenePhase == .active else { continue }
                    tick += 1
                    if tools.locatorWorking { continue }
                    await tools.fetchLocatorState(historyHours: 0)
                    if tick % 5 == 0 {
                        await tools.fetchLocatorMessages()
                        if let id = selectedMember?.id {
                            _ = await tools.fetchLocatorHistory(memberId: id, hours: 24)
                        }
                    }
                }
            }
            .sheet(item: $sheet) { item in sheetView(item) }
            .fullScreenCover(isPresented: $fullMap) {
                V5LocatorFullMapSheet(pins: pins,
                                      zones: zones,
                                      tracks: tracks,
                                      title: selectedMember.map { "\($0.emoji) \($0.title)" } ?? "Карта круга",
                                      style: $mapStyle,
                                      showsTrack: $showsTrack,
                                      camera: $camera,
                                      onSelect: { id in selectedMemberID = id },
                                      onOpenMember: { id in
                                          selectedMemberID = id
                                          fullMap = false
                                          DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                                              sheet = .member(id)
                                          }
                                      })
                    .environmentObject(theme)
            }
            .alert("Отправить SOS?", isPresented: $confirmSOS) {
                Button("Отправить SOS", role: .destructive) {
                    Haptics.warning()
                    Task { await sendSignal(sos: true) }
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Тревога уйдёт всем в круге критическим пушем в Bark — он пробивает «Не беспокоить» и звучит даже в тихом режиме. Координаты подставятся сами.")
            }
            .alert("Удалить участника?", isPresented: Binding(
                get: { confirmDeleteMember != nil },
                set: { if !$0 { confirmDeleteMember = nil } }
            )) {
                Button("Удалить", role: .destructive) {
                    if let id = confirmDeleteMember {
                        Haptics.warning()
                        Task { await tools.deleteLocatorMember(id: id) }
                    }
                    confirmDeleteMember = nil
                }
                Button("Отмена", role: .cancel) { confirmDeleteMember = nil }
            } message: {
                Text("Вместе с участником удалятся его точки, история и ссылки. Телефон с OwnTracks перестанет отправлять координаты.")
            }
            .alert("Удалить место?", isPresented: Binding(
                get: { confirmDeletePlace != nil },
                set: { if !$0 { confirmDeletePlace = nil } }
            )) {
                Button("Удалить", role: .destructive) {
                    if let id = confirmDeletePlace {
                        Haptics.warning()
                        Task { await tools.deleteLocatorPlace(id: id) }
                    }
                    confirmDeletePlace = nil
                }
                Button("Отмена", role: .cancel) { confirmDeletePlace = nil }
            } message: {
                Text("Подписки на это место тоже исчезнут, уведомления о входе и выходе приходить перестанут.")
            }
        }
        .presentationDetents([.large])
    }

    // MARK: - v6.5: включить / выключить сам Локатор

    /// Строка-тумблер: полное отключение службы `locator` на Flint 4.
    private var serviceCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill((serviceOn ? Color.green : Color.orange).opacity(0.14))
                        .frame(width: 30, height: 30)
                    Image(systemName: serviceOn ? "location.circle.fill" : "location.slash")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(serviceOn ? .green : .orange)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("Локатор")
                        .font(.system(size: 13, weight: .bold))
                    Text(serviceOn
                         ? "работает: точки, геозоны и уведомления"
                         : "выключен: не держит память и не шлёт уведомлений")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
                if tools.locatorServiceWorking {
                    ProgressView().scaleEffect(0.7).frame(width: 18, height: 18)
                } else {
                    Toggle("", isOn: Binding(
                        get: { serviceOn },
                        set: { want in
                            guard serviceLoaded else { return }
                            serviceOn = want
                            Task {
                                let ok = await tools.setLocatorService(on: want)
                                serviceOn = ok ? want : (tools.locatorService?.running ?? !want)
                                if ok && want { await refreshAll() }
                            }
                        }
                    ))
                    .labelsHidden()
                    .tint(accent)
                }
            }
        }
        .padding(11)
        .glassCard(corner: 16, tint: serviceOn ? nil : .orange, padding: 0)
        .padding(.horizontal, 14)
        .padding(.top, 4)
    }

    /// Аккуратная карточка вместо пустых экранов, когда Локатор выключен.
    private var offCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "location.slash.fill")
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(.orange)
            Text("Локатор выключен")
                .font(.system(size: 15, weight: .bold))
            Text("Служба на Flint 4 остановлена: координаты не принимаются, геозоны и уведомления не работают, а роутер не тратит на неё память. Включи — и круг снова появится на карте.")
                .font(.system(size: 10.5))
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Haptics.tap()
                serviceOn = true
                Task {
                    let ok = await tools.setLocatorService(on: true)
                    serviceOn = ok
                    if ok { await refreshAll() }
                }
            } label: {
                HStack(spacing: 6) {
                    if tools.locatorServiceWorking {
                        ProgressView().scaleEffect(0.7).frame(width: 14, height: 14)
                    } else {
                        Image(systemName: "power")
                            .font(.system(size: 11, weight: .bold))
                    }
                    Text("Включить Локатор")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(accent.opacity(0.15), in: Capsule())
                .foregroundStyle(accent)
            }
            .buttonStyle(.plain)
            .disabled(tools.locatorServiceWorking)
            if let error = tools.lastError {
                Text(error)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.orange)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(18)
        .glassCard(corner: 18, tint: nil, padding: 0)
        .padding(.horizontal, 14)
    }

    // MARK: - Карта сверху

    private var pins: [LocatorMapPin] {
        members.compactMap { member -> LocatorMapPin? in
            guard let coordinate = member.coordinate else { return nil }
            return LocatorMapPin(id: member.id, coordinate: coordinate, member: member,
                                 onTap: {
                                     Haptics.tap()
                                     selectedMemberID = member.id
                                 })
        }
    }

    private var zones: [LocatorMapZone] {
        places.compactMap { place -> LocatorMapZone? in
            guard let coordinate = place.coordinate else { return nil }
            return LocatorMapZone(id: place.id, center: coordinate,
                                  radius: max(place.radiusM ?? 150, 40),
                                  tint: place.isPrivate ? .purple : .teal)
        }
    }

    private var tracks: [LocatorMapTrack] {
        guard let member = selectedMember else { return [] }
        let points = trackPoints(for: member)
        guard points.count > 1 else { return [] }
        return [LocatorMapTrack(id: member.id, coordinates: points, tint: accent)]
    }

    /// Трек для карты: история из `/api/state?history=1`, иначе отдельный запрос.
    private func trackPoints(for member: LocatorMember) -> [CLLocationCoordinate2D] {
        let rows = tools.locatorHistory[member.id] ?? member.history ?? []
        let points = rows.compactMap { $0.coordinate }
        if points.count > 1 { return points }
        if let own = member.coordinate { return [own] }
        return []
    }

    private var mapBoard: some View {
        ZStack {
            LocatorMapCanvas(pins: pins,
                             zones: zones,
                             tracks: showsTrack ? tracks : [],
                             style: mapStyle,
                             camera: camera,
                             onSelect: { id in
                                 Haptics.tap()
                                 selectedMemberID = id
                             },
                             onMapTap: {
                                 Haptics.tap()
                                 fullMap = true
                             })
                .frame(height: 236)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.12), radius: 12, y: 5)

            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 5) {
                    Spacer(minLength: 0)
                    mapIconButton(icon: "arrow.up.left.and.arrow.down.right") { fullMap = true }
                    mapButton(icon: "scope", title: "Все") { focusAll() }
                    mapButton(icon: "location.fill", title: "Этот") { focusSelected() }
                }

                Spacer(minLength: 0)

                HStack(spacing: 5) {
                    mapToggle(title: mapStyle.label,
                              icon: "square.stack.3d.up",
                              tint: mapStyle == .osm ? .orange : .blue,
                              active: mapStyle == .osm) {
                        mapStyle = mapStyle.toggled
                    }
                    mapToggle(title: "Трек",
                              icon: "point.topleft.down.to.point.bottomright.curvepath.fill",
                              tint: .green,
                              active: showsTrack) {
                        showsTrack.toggle()
                    }
                    Spacer(minLength: 0)
                    if let distance = selectedMember?.distanceText(to: sender) {
                        Text(distance)
                            .font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(.ultraThinMaterial, in: Capsule())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(8)

            if members.isEmpty {
                Text("Точек пока нет — как только телефон пришлёт первую, здесь появится карта круга.")
                    .font(.system(size: 10))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .padding(10)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(24)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 4)
    }

    private func mapIconButton(icon: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .bold))
                .frame(width: 30, height: 30)
                .background(.ultraThinMaterial, in: Circle())
                .foregroundStyle(.primary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("На весь экран")
    }

    private func mapToggle(title: String, icon: String, tint: Color, active: Bool,
                           action: @escaping () -> Void) -> some View {
        Button {
            Haptics.select()
            action()
        } label: {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 8.5, weight: .bold))
                Text(title)
                    .font(.system(size: 9, weight: .bold))
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .background(.ultraThinMaterial, in: Capsule())
            .foregroundStyle(active ? tint : Color.secondary)
        }
        .buttonStyle(.plain)
    }

    private func mapButton(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            VStack(spacing: 1) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 8, weight: .semibold))
            }
            .frame(width: 40, height: 30)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .foregroundStyle(accent)
        }
        .buttonStyle(.plain)
    }

    private func focusAll() {
        var points = members.compactMap { $0.coordinate }
        points.append(contentsOf: places.compactMap { $0.coordinate })
        camera = .fit(points)
    }

    private func focusSelected() {
        guard let coordinate = selectedMember?.coordinate else {
            tools.locatorInfo = "У выбранного участника ещё нет координат"
            return
        }
        camera = .focus(coordinate, meters: 1200)
    }

    // MARK: - Вкладки

    private var tabBar: some View {
        HStack(spacing: 6) {
            ForEach(LocatorTab.allCases) { item in
                V5Chip(title: item.rawValue,
                       icon: item.icon,
                       tint: accent,
                       active: tab == item) {
                    tab = item
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 2)
    }

    private var contentScroll: some View {
        ScrollView {
            VStack(spacing: 10) {
                switch tab {
                case .people: peopleTab
                case .zones: zonesTab
                case .chat: chatTab
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 2)
            .padding(.bottom, 26)
        }
        .refreshable { await refreshAll() }
    }

    // MARK: - Вкладка «Люди»

    @ViewBuilder
    private var peopleTab: some View {
        if let error = tools.locatorError {
            noticeCard(text: error, icon: "exclamationmark.triangle.fill", tint: .orange)
        }

        if members.isEmpty {
            VStack(spacing: 7) {
                Image(systemName: "person.2.badge.plus")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(accent)
                Text("Круг пока пуст")
                    .font(.system(size: 13, weight: .semibold))
                Text("Добавь первого участника: приложение выдаст QR-код для OwnTracks — другу достаточно поставить его из App Store и отсканировать настройку.")
                    .font(.system(size: 10))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
        } else {
            ForEach(members) { member in
                memberCard(member)
            }
        }

        Button {
            Haptics.tap()
            sheet = .addMember
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 15, weight: .semibold))
                Text("Добавить участника")
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 0)
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(accent.opacity(0.14)))
            .foregroundStyle(accent)
        }
        .buttonStyle(.plain)

        Text("Полный экран и чат — в этом приложении. Друзьям без AGH хватает OwnTracks и временной ссылки: открой участника и нажми «Поделиться ссылкой».")
            .font(.system(size: 9.5))
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }

    private func memberCard(_ member: LocatorMember) -> some View {
        let links = shareLinks.filter { $0.memberId == member.id && $0.expired != true }
        return Button {
            Haptics.tap()
            selectedMemberID = member.id
            sheet = .member(member.id)
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 9) {
                    ZStack {
                        Circle()
                            .fill(LocatorFormat.color(for: member.status).opacity(0.15))
                            .frame(width: 36, height: 36)
                        Circle()
                            .strokeBorder(LocatorFormat.color(for: member.status).opacity(0.55), lineWidth: 1.5)
                            .frame(width: 36, height: 36)
                        Text(member.emoji)
                            .font(.system(size: 17))
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(member.title)
                                .font(.system(size: 13.5, weight: .bold))
                                .foregroundStyle(.primary)
                            statusTag(member)
                        }
                        Text(member.compactLine)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }

                HStack(spacing: 5) {
                    Image(systemName: "mappin.and.ellipse")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(accent)
                    Text(member.addressLine)
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let distance = member.distanceText(to: sender) {
                        Text(distance)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(accent.opacity(0.85))
                            .lineLimit(1)
                        Text("·")
                            .font(.system(size: 9))
                            .foregroundStyle(.tertiary)
                    }
                    // v6.4: живой возраст — минуты тикают сами, раз в 15 с.
                    TimelineView(.periodic(from: .now, by: 60)) { context in
                        Text(member.liveAgeText(at: context.date))
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                            .monospacedDigit()
                    }
                }

                if let trip = member.trip {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.triangle.swap")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.blue)
                        Text("в пути · \(LocatorTripText.distance(trip.distanceM)) · макс \(Int(trip.maxKmh ?? 0)) км/ч")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                }

                if !links.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "link")
                            .font(.system(size: 9, weight: .semibold))
                        Text(links.count == 1
                             ? "временная ссылка · \(links[0].expiresText)"
                             : "\(links.count) ссылки · до \(links[0].expiresText)")
                            .font(.system(size: 9))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(.green)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(corner: 18, tint: nil, padding: 0)
        }
        .buttonStyle(.plain)
    }

    private func statusTag(_ member: LocatorMember) -> some View {
        let tint = LocatorFormat.color(for: member.status)
        return HStack(spacing: 3) {
            Image(systemName: LocatorFormat.icon(for: member.status))
                .font(.system(size: 8, weight: .bold))
            Text(member.statusText)
                .font(.system(size: 8.5, weight: .bold))
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 1.5)
        .background(Capsule().fill(tint.opacity(0.16)))
        .foregroundStyle(tint)
    }

    // MARK: - Вкладка «Геозоны»

    @ViewBuilder
    private var zonesTab: some View {
        placesCard
        addPlaceButton
        subscriptionsCard
        alertsCard
    }

    private var placesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "Места", icon: "mappin.circle", tint: accent)
            if places.isEmpty {
                Text("Пока нет ни одного места. Добавь «Дом» и «Работу» — сервер сам заметит вход и выход и пришлёт пуш.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(places) { place in
                    HStack(spacing: 8) {
                        Text(place.emoji)
                            .font(.system(size: 16))
                            .frame(width: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 4) {
                                Text(place.title)
                                    .font(.system(size: 12, weight: .semibold))
                                    .lineLimit(1)
                                if place.isPrivate {
                                    privacyBadge
                                }
                            }
                            Text(place.insideText.map { "сейчас: \($0)" } ?? "никого внутри · радиус \(place.radiusText)")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Button {
                            Haptics.tap()
                            if let coordinate = place.coordinate {
                                tab = .people
                                camera = .focus(coordinate,
                                                meters: max(place.radiusM ?? 150, 250) * 4)
                            }
                        } label: {
                            Image(systemName: "map")
                                .font(.system(size: 11, weight: .semibold))
                                .frame(width: 26, height: 26)
                                .background(Circle().fill(accent.opacity(0.13)))
                                .foregroundStyle(accent)
                        }
                        .buttonStyle(.plain)
                        Button {
                            Haptics.warning()
                            confirmDeletePlace = place.id
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 11, weight: .semibold))
                                .frame(width: 26, height: 26)
                                .background(Circle().fill(Color.red.opacity(0.12)))
                                .foregroundStyle(.red)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }

    private var privacyBadge: some View {
        Text("приватно")
            .font(.system(size: 8, weight: .bold))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(Color.purple.opacity(0.16)))
            .foregroundStyle(.purple)
    }

    private var addPlaceButton: some View {
        Button {
            Haptics.tap()
            sheet = .addPlace
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 15, weight: .semibold))
                Text("Новое место")
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 0)
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(accent.opacity(0.14)))
            .foregroundStyle(accent)
        }
        .buttonStyle(.plain)
    }

    private var subscriptionsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ToolSectionHeader(title: "Уведомления о местах", icon: "bell.badge", tint: accent)

            if subscriptions.isEmpty {
                Text("Уведомлений нет: выбери человека и место — сервер пришлёт пуш, когда он войдёт или выйдет.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(subscriptions) { sub in
                    subscriptionRow(sub)
                }
            }

            Button {
                Haptics.tap()
                sheet = .subscription(nil)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .bold))
                    Text("Добавить уведомление")
                        .font(.system(size: 11.5, weight: .semibold))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(accent)
                .padding(.vertical, 6)
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }

    private func subscriptionRow(_ sub: LocatorSubscription) -> some View {
        let enabled = sub.enabled ?? true
        return HStack(spacing: 8) {
            Image(systemName: enabled ? "bell.fill" : "bell.slash")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(enabled ? accent : Color.secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(sub.member ?? "участник") · \(sub.place ?? "любое место")")
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                Text(sub.detailText)
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                Haptics.warning()
                Task { await tools.deleteLocatorSubscription(id: sub.id) }
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 24, height: 24)
                    .foregroundStyle(.red.opacity(0.9))
            }
            .buttonStyle(.plain)
            Toggle("", isOn: Binding(
                get: { enabled },
                set: { want in
                    Haptics.select()
                    Task {
                        await tools.setLocatorSubscription(
                            id: sub.id,
                            targetMemberId: sub.targetMemberId ?? 0,
                            placeId: sub.placeId,
                            onEnter: sub.onEnter ?? true,
                            onExit: sub.onExit ?? true,
                            quietStartMin: sub.quietStartMin,
                            quietEndMin: sub.quietEndMin,
                            enabled: want)
                    }
                }
            ))
            .labelsHidden()
            .tint(accent)
            .controlSize(.mini)
        }
        .padding(.vertical, 3)
    }

    private var alertsCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            ToolSectionHeader(title: "Что ещё присылает пуш", icon: "bolt.badge.clock", tint: accent)

            Toggle(isOn: Binding(
                get: { lowBatteryOn },
                set: { want in
                    lowBatteryOn = want
                    Haptics.select()
                    Task { _ = await tools.setLocatorSettings(["low_battery_pct": want ? 15 : 0]) }
                }
            )) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Низкий заряд")
                        .font(.system(size: 12, weight: .semibold))
                    Text(lowBatteryOn ? "пуш, когда осталось 15% и меньше" : "выключено: о заряде не пишем")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
            }
            .tint(accent)

            Toggle(isOn: Binding(
                get: { offlineRepeatOn },
                set: { want in
                    offlineRepeatOn = want
                    Haptics.select()
                    Task { _ = await tools.setLocatorSettings(["offline_repeat_hours": want ? 6 : 8760]) }
                }
            )) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Пропала связь")
                        .font(.system(size: 12, weight: .semibold))
                    Text(offlineRepeatOn ? "первый пуш сразу, дальше раз в 6 часов" : "первый пуш сразу, повторов нет")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
            }
            .tint(accent)

            // v6.4: защита от глушилок и спуфинга GPS — серверная настройка,
            // состояние читается из `settings` ответа `/api/state`.
            Toggle(isOn: Binding(
                get: { gpsFilterOn },
                set: { want in
                    gpsFilterOn = want
                    Haptics.select()
                    Task { _ = await tools.setLocatorGpsFilter(want) }
                }
            )) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Защита от глушилок GPS")
                        .font(.system(size: 12, weight: .semibold))
                    Text(gpsFilterOn
                         ? "точки с точностью хуже \(state?.settings?.gpsFilterAccuracy ?? 250) м и скачки быстрее 400 км/ч не двигают человека по карте"
                         : "выключено: верим любой точке от телефона")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
            }
            .tint(accent)

            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.octagon.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.red)
                Text("SOS всегда критический: пробивает «Не беспокоить» и звучит. Его нельзя выключить — в этом смысл.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }

    // MARK: - Вкладка «Чат и SOS»

    @ViewBuilder
    private var chatTab: some View {
        signalCard
        composerCard
        messagesCard
    }

    private var signalCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 4) {
                ToolSectionHeader(title: "Сигнал в круг", icon: "dot.radiowaves.left.and.right", tint: accent)
                senderMenu
            }

            HStack(spacing: 8) {
                Button {
                    Haptics.success()
                    Task { await sendSignal(sos: false) }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 15, weight: .semibold))
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Я в порядке")
                                .font(.system(size: 12.5, weight: .bold))
                            Text("check-in без тревоги")
                                .font(.system(size: 8.5))
                                .opacity(0.8)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 9)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.green.opacity(0.16)))
                    .foregroundStyle(.green)
                }
                .buttonStyle(.plain)

                Button {
                    Haptics.warning()
                    confirmSOS = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 15, weight: .semibold))
                        VStack(alignment: .leading, spacing: 0) {
                            Text("SOS")
                                .font(.system(size: 12.5, weight: .bold))
                            Text("критический пуш")
                                .font(.system(size: 8.5))
                                .opacity(0.85)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 9)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.red.opacity(0.18)))
                    .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
            }
            .disabled(tools.locatorWorking || sender == nil)

            TextField("Короткая записка к сигналу (необязательно)", text: $sosNote)
                .font(.system(size: 11.5))
                .padding(.vertical, 7)
                .padding(.horizontal, 10)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.primary.opacity(0.05)))

            if let push = tools.locatorLastPush {
                Text(push.summary)
                    .font(.system(size: 9.5))
                    .foregroundStyle((push.delivered ?? 0) > 0 ? Color.green : Color.secondary)
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }

    private var senderMenu: some View {
        Menu {
            ForEach(members) { member in
                Button {
                    Haptics.select()
                    senderID = member.id
                } label: {
                    Label("\(member.emoji) \(member.title)",
                          systemImage: sender?.id == member.id ? "checkmark.circle.fill" : "circle")
                }
            }
        } label: {
            HStack(spacing: 3) {
                Text(sender.map { "от \($0.emoji) \($0.title)" } ?? "от кого")
                    .font(.system(size: 9.5, weight: .semibold))
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 7, weight: .bold))
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .foregroundStyle(accent)
            .glassPill(tint: accent)
        }
        .disabled(members.isEmpty)
    }

    private var composerCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            ToolSectionHeader(title: "Сообщение", icon: "bubble.left", tint: accent)

            Menu {
                Button {
                    Haptics.select()
                    chatRecipient = nil
                } label: {
                    Label("Всем в круге", systemImage: chatRecipient == nil ? "checkmark.circle.fill" : "circle")
                }
                ForEach(members.filter { $0.id != sender?.id }) { member in
                    Button {
                        Haptics.select()
                        chatRecipient = member.id
                    } label: {
                        Label("\(member.emoji) \(member.title)",
                              systemImage: chatRecipient == member.id ? "checkmark.circle.fill" : "circle")
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: chatRecipient == nil ? "person.3.fill" : "person.fill")
                        .font(.system(size: 9, weight: .semibold))
                    Text(chatRecipient == nil
                         ? "Всем в круге"
                         : (members.first(where: { $0.id == chatRecipient })?.title ?? "одному"))
                        .font(.system(size: 10, weight: .semibold))
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 7, weight: .bold))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .foregroundStyle(accent)
                .glassPill(tint: accent)
            }

            HStack(spacing: 6) {
                TextField("Например: буду к 20:00", text: $chatText)
                    .font(.system(size: 12))
                    .padding(.vertical, 8)
                    .padding(.horizontal, 10)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.primary.opacity(0.05)))
                    .submitLabel(.send)
                    .onSubmit { sendChat() }
                Button {
                    sendChat()
                } label: {
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(accent.opacity(canSendChat ? 0.9 : 0.2)))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .disabled(!canSendChat)
            }

            Text("Сообщение ложится в базу на SSD и сразу уходит пушем в Bark тем, у кого в профиле есть ключ. История хранится 180 дней.")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }

    private var canSendChat: Bool {
        sender != nil && !chatText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var messagesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                ToolSectionHeader(title: "Лента круга", icon: "text.bubble", tint: accent)
                Button {
                    Haptics.tap()
                    Task { await tools.fetchLocatorMessages() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(accent)
                }
                .buttonStyle(.plain)
            }

            if messages.isEmpty {
                Text("Пока тихо. Напиши первым — сообщение придёт пушем на телефон, даже если приложение закрыто.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(messages) { message in
                    messageRow(message)
                    if message.id != messages.last?.id {
                        Divider().opacity(0.25)
                    }
                }
            }
        }
        .padding(12)
        .glassCard(corner: 18, tint: nil, padding: 0)
    }

    private func messageRow(_ message: LocatorMessage) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(message.emoji)
                    .font(.system(size: 11))
                Text(message.senderName)
                    .font(.system(size: 11, weight: .semibold))
                if message.isCheckin {
                    Text("check-in")
                        .font(.system(size: 8, weight: .bold))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 0.5)
                        .background(Capsule().fill(Color.green.opacity(0.16)))
                        .foregroundStyle(.green)
                }
                Text(message.audience)
                    .font(.system(size: 8.5))
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 4)
                Text(LocatorFormat.time(message.createdAt))
                    .font(.system(size: 8.5))
                    .foregroundStyle(.tertiary)
            }
            Text(message.body)
                .font(.system(size: 11.5))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 3)
    }

    // MARK: - Действия

    private func refreshAll() async {
        await tools.fetchLocatorState()
        await tools.fetchLocatorMessages()
        gpsFilterOn = state?.settings?.gpsFilterOn ?? gpsFilterOn
        if selectedMemberID == nil { selectedMemberID = members.first?.id }
        if senderID == 0 { senderID = members.first?.id ?? 0 }
        if let id = selectedMember?.id {
            _ = await tools.fetchLocatorHistory(memberId: id, hours: 24)
        }
        if !didFocus, !members.isEmpty {
            didFocus = true
            focusAll()
        }
    }

    private func sendChat() {
        guard let sender, canSendChat else { return }
        let text = chatText
        chatText = ""
        Task {
            _ = await tools.sendLocatorMessage(memberId: sender.id, text: text,
                                               recipientId: chatRecipient)
        }
    }

    private func sendSignal(sos: Bool) async {
        guard let sender else { return }
        let note = sosNote.trimmingCharacters(in: .whitespacesAndNewlines)
        let result = sos
            ? await tools.sendLocatorSOS(memberId: sender.id, note: note.isEmpty ? nil : note)
            : await tools.sendLocatorCheckin(memberId: sender.id, note: note.isEmpty ? nil : note)
        if result != nil { sosNote = "" }
    }

    // MARK: - Общие карточки

    private func noticeCard(text: String, icon: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(10)
        .glassCard(corner: 14, tint: tint, padding: 0)
    }

    // MARK: - Шторки

    @ViewBuilder
    private func sheetView(_ item: LocatorSheet) -> some View {
        switch item {
        case .member(let id):
            V5LocatorMemberSheet(memberId: id, onDelete: { memberID in
                sheet = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    confirmDeleteMember = memberID
                }
            }, onEdit: { memberID in
                sheet = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                    sheet = .editMember(memberID)
                }
            })
            .environmentObject(tools)
            .environmentObject(theme)
        case .editMember(let id):
            V5LocatorEditMemberSheet(memberId: id)
                .environmentObject(tools)
                .environmentObject(theme)
        case .addMember:
            V5LocatorAddMemberSheet()
                .environmentObject(tools)
                .environmentObject(theme)
        case .addPlace:
            V5LocatorAddPlaceSheet(members: members, selectedMemberID: selectedMember?.id)
                .environmentObject(tools)
                .environmentObject(theme)
        case .subscription(let id):
            V5LocatorSubscriptionSheet(subscriptionID: id, members: members, places: places)
                .environmentObject(tools)
                .environmentObject(theme)
        case .ownTracks(let id):
            V5LocatorOwnTracksSheet(memberId: id)
                .environmentObject(tools)
                .environmentObject(theme)
        }
    }
}

/// Километры для поездки: «820 м» / «4.2 км».
enum LocatorTripText {
    static func distance(_ meters: Double?) -> String {
        let value = meters ?? 0
        if value < 1000 { return "\(Int(value)) м" }
        return String(format: "%.1f км", value / 1000)
    }
}

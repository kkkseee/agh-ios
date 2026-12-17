import MapKit
import SwiftUI
import UIKit

// MARK: - v6.4: карта «Локатора» на MKMapView
//
// Своя карта вместо SwiftUI `Map`, потому что нужны:
//   * слой **OpenStreetMap** (`MKTileOverlay` + кэш и честный User-Agent),
//     на котором видны свежие дома и дороги, которых ещё нет в Apple Картах;
//   * переключатель **«Трек»** — зелёная линия маршрута включается и выключается;
//   * полноэкранный режим;
//   * выбор места прицелом в центре экрана: тянем карту — координаты
//     подхватываются сами (круг радиуса рисуется в SwiftUI по масштабу карты).
//
// Всё остальное (маркеры с эмодзи, круги геозон, ломаная трека) живёт здесь же,
// поэтому экран и шторки используют один и тот же вид canvas.

// MARK: - Слой карты

enum LocatorMapStyle: String, CaseIterable, Identifiable {
    case apple = "Apple"
    case osm = "OSM"

    var id: String { rawValue }

    /// Что показать на кнопке-переключателе (текущий слой).
    var label: String { self == .apple ? "Apple" : "OSM" }

    var hint: String {
        self == .apple ? "Apple Карты" : "OpenStreetMap · дома и дороги OSM"
    }

    var toggled: LocatorMapStyle { self == .apple ? .osm : .apple }
}

// MARK: - Камера

/// Куда лететь карте. Меняется `token` — карта послушно переезжает один раз.
struct LocatorMapCamera: Equatable {
    var token = UUID()
    var center: CLLocationCoordinate2D?
    var meters: Double = 1500
    var fitPoints: [CLLocationCoordinate2D] = []

    static let initial = LocatorMapCamera()

    static func focus(_ coordinate: CLLocationCoordinate2D,
                      meters: Double = 1500) -> LocatorMapCamera {
        LocatorMapCamera(center: coordinate, meters: meters)
    }

    static func fit(_ points: [CLLocationCoordinate2D]) -> LocatorMapCamera {
        LocatorMapCamera(fitPoints: points)
    }

    static func == (lhs: LocatorMapCamera, rhs: LocatorMapCamera) -> Bool {
        lhs.token == rhs.token
    }
}

// MARK: - Плитки OpenStreetMap

/// Плитки OSM с памятью-кэшем и своим User-Agent: так требует политика
/// OpenStreetMap (анонимные клиенты банят) и так карта не мигает при
/// каждом перетаскивании — уже скачанные квадраты берутся из памяти.
final class LocatorOSMTileOverlay: MKTileOverlay {
    private static let cache = NSCache<NSURL, NSData>()

    override func loadTile(at path: MKTileOverlayPath,
                           result: @escaping (Data?, Error?) -> Void) {
        let url = self.url(forTilePath: path)
        if let cached = LocatorOSMTileOverlay.cache.object(forKey: url as NSURL) {
            result(cached as Data, nil)
            return
        }
        var request = URLRequest(url: url)
        request.setValue("AdGuardHomeManager/6.4 (iOS; Locator map)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15
        URLSession.shared.dataTask(with: request) { data, _, error in
            if let data, !data.isEmpty {
                LocatorOSMTileOverlay.cache.setObject(data as NSData, forKey: url as NSURL)
            }
            result(data, error)
        }.resume()
    }
}

// MARK: - Маркер участника

final class LocatorAnnotation: NSObject, MKAnnotation {
    let memberId: Int
    let emoji: String
    let tint: UIColor
    let personName: String
    let coordinate: CLLocationCoordinate2D

    var title: String? { personName }

    init(pin: LocatorMapPin) {
        memberId = pin.id
        emoji = pin.member.emoji
        tint = UIColor(LocatorFormat.color(for: pin.member.status))
        personName = pin.member.title
        coordinate = pin.coordinate
    }

    /// v6.5: картинка маркера рисуется один раз на (эмодзи, цвет) и лежит в кэше.
    /// Раньше `UIGraphicsImageRenderer` перерисовывал её при каждой перезагрузке
    /// аннотаций — на карте с несколькими людьми это заметный нагрев.
    private static var imageCache: [String: UIImage] = [:]

    /// Кружок с эмодзи и цветным ободком статуса — как маркер в SwiftUI-версии.
    func markerImage() -> UIImage {
        let key = emoji + "|" + String(describing: tint)
        if let cached = LocatorAnnotation.imageCache[key] { return cached }
        let image = renderMarker()
        LocatorAnnotation.imageCache[key] = image
        return image
    }

    private func renderMarker() -> UIImage {
        let size = CGSize(width: 36, height: 36)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let rect = CGRect(origin: .zero, size: size).insetBy(dx: 2.5, dy: 2.5)
            UIColor.systemBackground.setFill()
            ctx.cgContext.fillEllipse(in: rect)
            tint.setStroke()
            ctx.cgContext.setLineWidth(3)
            ctx.cgContext.strokeEllipse(in: rect)
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 17)]
            let text = emoji as NSString
            let textSize = text.size(withAttributes: attributes)
            text.draw(at: CGPoint(x: (size.width - textSize.width) / 2,
                                  y: (size.height - textSize.height) / 2),
                      withAttributes: attributes)
        }
    }
}

final class LocatorAnnotationView: MKAnnotationView {
    static let reuseIdentifier = "locator-marker"
}

// MARK: - Карта

struct LocatorMapCanvas: UIViewRepresentable, Equatable {
    var pins: [LocatorMapPin] = []
    var zones: [LocatorMapZone] = []
    var tracks: [LocatorMapTrack] = []
    var style: LocatorMapStyle = .apple
    var camera: LocatorMapCamera = .initial
    /// Тап по маркеру: `memberId`.
    var onSelect: ((Int) -> Void)? = nil
    /// Тап по пустому месту карты (на пример, чтобы открыть полный экран).
    var onMapTap: (() -> Void)? = nil
    /// Центр карты и масштаб (сколько метров в одном пикселе) — для прицела
    /// и круга радиуса в выборе места.
    var onRegionChange: ((CLLocationCoordinate2D, Double) -> Void)? = nil

    /// v6.5: нагрев iPhone. Пока подписи не менялись, SwiftUI не пересобирает
    /// представление: карта не перекладывает оверлеи и не дёргает тайлы OSM на
    /// каждом обновлении состояния (раз в минуту), а только когда пришла новая
    /// точка, зона, трек или другой слой.
    static func == (lhs: LocatorMapCanvas, rhs: LocatorMapCanvas) -> Bool {
        guard lhs.style == rhs.style,
              lhs.camera.token == rhs.camera.token,
              lhs.pins.count == rhs.pins.count,
              lhs.zones.count == rhs.zones.count,
              lhs.tracks.count == rhs.tracks.count else { return false }
        for (a, b) in zip(lhs.pins, rhs.pins) {
            if a.id != b.id { return false }
            if abs(a.coordinate.latitude - b.coordinate.latitude) > 1e-6 { return false }
            if abs(a.coordinate.longitude - b.coordinate.longitude) > 1e-6 { return false }
            if a.member.status != b.member.status { return false }
        }
        for (a, b) in zip(lhs.zones, rhs.zones) {
            if a.id != b.id || abs(a.radius - b.radius) > 0.5 { return false }
        }
        for (a, b) in zip(lhs.tracks, rhs.tracks) {
            if a.id != b.id || a.coordinates.count != b.coordinates.count { return false }
        }
        return true
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.isPitchEnabled = false
        map.isRotateEnabled = false
        map.showsCompass = false
        map.showsScale = false
        map.showsUserLocation = false
        map.mapType = .standard
        map.register(LocatorAnnotationView.self,
                     forAnnotationViewWithReuseIdentifier: LocatorAnnotationView.reuseIdentifier)
        let tap = UITapGestureRecognizer(target: context.coordinator,
                                        action: #selector(Coordinator.handleTap(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        map.addGestureRecognizer(tap)
        context.coordinator.apply(map, force: true)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.apply(map)
    }

    // MARK: - Координатор

    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        var parent: LocatorMapCanvas
        private var contentSignature = ""
        private var appliedCamera: UUID?
        private var tileOverlay: LocatorOSMTileOverlay?
        private var overlayTints: [ObjectIdentifier: UIColor] = [:]
        private var lastRegionReport: TimeInterval = 0

        init(_ parent: LocatorMapCanvas) {
            self.parent = parent
        }

        // MARK: Слой и содержимое

        func apply(_ map: MKMapView, force: Bool = false) {
            let wantsOSM = parent.style == .osm
            if wantsOSM, tileOverlay == nil {
                let overlay = LocatorOSMTileOverlay(
                    urlTemplate: "https://tile.openstreetmap.org/{z}/{x}/{y}.png")
                overlay.canReplaceMapContent = true
                overlay.minimumZ = 2
                overlay.maximumZ = 19
                overlay.tileSize = CGSize(width: 256, height: 256)
                map.addOverlay(overlay, level: .aboveLabels)
                tileOverlay = overlay
            } else if !wantsOSM, let existing = tileOverlay {
                map.removeOverlay(existing)
                tileOverlay = nil
            }

            let signature = makeSignature()
            if force || signature != contentSignature {
                contentSignature = signature
                rebuildContent(map)
            }

            if force || appliedCamera != parent.camera.token {
                appliedCamera = parent.camera.token
                applyCamera(map)
            }
        }

        private func makeSignature() -> String {
            var parts: [String] = [parent.style.rawValue]
            for pin in parent.pins {
                parts.append("p\(pin.id):\(round(pin.coordinate.latitude * 100_000)):"
                             + "\(round(pin.coordinate.longitude * 100_000)):"
                             + String(describing: LocatorFormat.color(for: pin.member.status)))
            }
            for zone in parent.zones {
                parts.append("z\(zone.id):\(Int(zone.radius)):"
                             + String(describing: zone.tint))
            }
            for track in parent.tracks {
                parts.append("t\(track.id):\(track.coordinates.count)")
            }
            return parts.joined(separator: "|")
        }

        private func rebuildContent(_ map: MKMapView) {
            overlayTints.removeAll()
            for overlay in map.overlays where !(overlay is MKTileOverlay) {
                map.removeOverlay(overlay)
            }
            map.removeAnnotations(map.annotations)

            if !parent.zones.isEmpty {
                var circles: [MKCircle] = []
                for zone in parent.zones {
                    let circle = MKCircle(center: zone.center,
                                         radius: max(zone.radius, 10))
                    overlayTints[ObjectIdentifier(circle)] = UIColor(zone.tint)
                    circles.append(circle)
                }
                map.addOverlays(circles, level: .aboveRoads)
            }

            if !parent.tracks.isEmpty {
                var lines: [MKPolyline] = []
                for track in parent.tracks where track.coordinates.count > 1 {
                    var coordinates = track.coordinates
                    let line = MKPolyline(coordinates: &coordinates,
                                          count: coordinates.count)
                    overlayTints[ObjectIdentifier(line)] = UIColor(track.tint)
                    lines.append(line)
                }
                if !lines.isEmpty { map.addOverlays(lines, level: .aboveRoads) }
            }

            if !parent.pins.isEmpty {
                map.addAnnotations(parent.pins.map { LocatorAnnotation(pin: $0) })
            }
        }

        private func applyCamera(_ map: MKMapView) {
            let camera = parent.camera
            if !camera.fitPoints.isEmpty {
                fit(map, points: camera.fitPoints)
                return
            }
            guard let center = camera.center else { return }
            let meters = max(camera.meters, 180)
            let region = MKCoordinateRegion(center: center,
                                            latitudinalMeters: meters * 1.6,
                                            longitudinalMeters: meters * 1.6)
            map.setRegion(region, animated: true)
        }

        private func fit(_ map: MKMapView, points: [CLLocationCoordinate2D]) {
            guard let first = points.first else { return }
            if points.count == 1 {
                map.setRegion(MKCoordinateRegion(center: first,
                                                 latitudinalMeters: 1800,
                                                 longitudinalMeters: 1800),
                              animated: true)
                return
            }
            var rect = MKMapRect(origin: MKMapPoint(first),
                                 size: MKMapSize(width: 0, height: 0))
            for point in points.dropFirst() {
                let projected = MKMapPoint(point)
                rect = rect.union(MKMapRect(origin: projected,
                                            size: MKMapSize(width: 0, height: 0)))
            }
            map.setVisibleMapRect(rect,
                                  edgePadding: UIEdgeInsets(top: 44, left: 44,
                                                            bottom: 44, right: 44),
                                  animated: true)
        }

        // MARK: Делегаты

        func mapView(_ mapView: MKMapView,
                     rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let tiles = overlay as? MKTileOverlay {
                let renderer = MKTileOverlayRenderer(tileOverlay: tiles)
                return renderer
            }
            let tint = overlayTints[ObjectIdentifier(overlay)] ?? UIColor.systemTeal
            if let circle = overlay as? MKCircle {
                let renderer = MKCircleRenderer(circle: circle)
                renderer.fillColor = tint.withAlphaComponent(0.13)
                renderer.strokeColor = tint.withAlphaComponent(0.5)
                renderer.lineWidth = 1.2
                return renderer
            }
            if let line = overlay as? MKPolyline {
                let renderer = MKPolylineRenderer(polyline: line)
                renderer.strokeColor = tint.withAlphaComponent(0.92)
                renderer.lineWidth = 3
                renderer.lineCap = .round
                renderer.lineJoin = .round
                return renderer
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let person = annotation as? LocatorAnnotation else { return nil }
            let view = mapView.dequeueReusableAnnotationView(
                withIdentifier: LocatorAnnotationView.reuseIdentifier, for: person)
                as? LocatorAnnotationView
                ?? LocatorAnnotationView(annotation: person,
                                         reuseIdentifier: LocatorAnnotationView.reuseIdentifier)
            view.annotation = person
            view.image = person.markerImage()
            view.canShowCallout = false
            view.centerOffset = CGPoint(x: 0, y: -6)
            return view
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            guard let person = view.annotation as? LocatorAnnotation else { return }
            mapView.deselectAnnotation(view.annotation, animated: false)
            parent.onSelect?(person.memberId)
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            reportRegion(mapView, force: true)
        }

        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
            reportRegion(mapView, force: false)
        }

        private func reportRegion(_ mapView: MKMapView, force: Bool) {
            guard let callback = parent.onRegionChange else { return }
            let now = Date().timeIntervalSince1970
            if !force, now - lastRegionReport < 0.12 { return }
            lastRegionReport = now
            let height = max(mapView.bounds.height, 1)
            let meters = mapView.region.span.latitudeDelta * 111_000
            callback(mapView.centerCoordinate, meters / Double(height))
        }

        // MARK: Тап по карте

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let map = gesture.view as? MKMapView else { return }
            let point = gesture.location(in: map)
            // Тап по маркеру — это выбор человека, а не «открыть полный экран».
            for annotation in map.annotations {
                if let view = map.view(for: annotation), view.frame.contains(point) {
                    return
                }
            }
            parent.onMapTap?()
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }
    }
}

// MARK: - Прицел выбора места
/// Прицел в центре карты и круг радиуса: круг считается по масштабу карты,
/// поэтому он всегда совпадает с настоящим радиусом геозоны.
struct LocatorPickerOverlay: View {
    var radiusMeters: Double
    var metersPerPoint: Double
    var tint: Color

    var body: some View {
        let radius = CGFloat(max(6, radiusMeters / max(metersPerPoint, 0.0001)))
        ZStack {
            Circle()
                .fill(tint.opacity(0.14))
            Circle()
                .strokeBorder(tint.opacity(0.75), lineWidth: 1.5)
        }
        .frame(width: radius * 2, height: radius * 2)
        .allowsHitTesting(false)
        .overlay(
            ZStack {
                Circle()
                    .fill(Color.white)
                    .frame(width: 14, height: 14)
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                Circle()
                    .strokeBorder(tint, lineWidth: 3)
                    .frame(width: 14, height: 14)
                Rectangle()
                    .fill(tint.opacity(0.9))
                    .frame(width: 1.5, height: 28)
                Rectangle()
                    .fill(tint.opacity(0.9))
                    .frame(width: 28, height: 1.5)
            }
            .allowsHitTesting(false)
        )
    }
}

// MARK: - Полноэкранная карта

/// Карта на весь экран: слой Apple/OSM, трек, «показать всех» и выбор человека.
/// Открывается тапом по карте на главном экране или кнопкой `⤢`.
struct V5LocatorFullMapSheet: View {
    let pins: [LocatorMapPin]
    let zones: [LocatorMapZone]
    let tracks: [LocatorMapTrack]
    var title: String = "Карта круга"
    @Binding var style: LocatorMapStyle
    @Binding var showsTrack: Bool
    @Binding var camera: LocatorMapCamera
    var onSelect: (Int) -> Void
    var onOpenMember: ((Int) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .top) {
            LocatorMapCanvas(pins: pins,
                             zones: zones,
                             tracks: showsTrack ? tracks : [],
                             style: style,
                             camera: camera,
                             onSelect: { id in
                                 Haptics.tap()
                                 onSelect(id)
                             })
                .ignoresSafeArea()

            topBar
                .padding(.horizontal, 12)
                .padding(.top, 8)

            VStack {
                Spacer()
                bottomBar
                    .padding(.horizontal, 12)
                    .padding(.bottom, 14)
            }
        }
        .background(Color(uiColor: .systemBackground))
    }

    private var topBar: some View {
        HStack(spacing: 7) {
            Button {
                Haptics.tap()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .frame(width: 34, height: 34)
                    .background(.ultraThinMaterial, in: Circle())
                    .foregroundStyle(.primary)
            }
            .buttonStyle(.plain)

            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(.ultraThinMaterial, in: Capsule())

            Spacer(minLength: 0)

            Button {
                Haptics.select()
                style = style.toggled
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "square.stack.3d.up")
                        .font(.system(size: 9, weight: .bold))
                    Text(style.label)
                        .font(.system(size: 10.5, weight: .bold))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(.ultraThinMaterial, in: Capsule())
                .foregroundStyle(style == .osm ? Color.orange : Color.blue)
            }
            .buttonStyle(.plain)

            Button {
                Haptics.select()
                showsTrack.toggle()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: showsTrack ? "point.topleft.down.to.point.bottomright.curvepath.fill"
                                                 : "point.topleft.down.to.point.bottomright.curvepath")
                        .font(.system(size: 9, weight: .bold))
                    Text("Трек")
                        .font(.system(size: 10.5, weight: .bold))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(.ultraThinMaterial, in: Capsule())
                .foregroundStyle(showsTrack ? Color.green : Color.secondary)
            }
            .buttonStyle(.plain)
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(pins) { pin in
                        HStack(spacing: 0) {
                            Button {
                                Haptics.tap()
                                onSelect(pin.id)
                                camera = .focus(pin.coordinate, meters: 900)
                            } label: {
                                HStack(spacing: 4) {
                                    Text(pin.member.emoji)
                                        .font(.system(size: 12))
                                    VStack(alignment: .leading, spacing: 0) {
                                        Text(pin.member.title)
                                            .font(.system(size: 10, weight: .semibold))
                                        Text(pin.member.statusText)
                                            .font(.system(size: 8))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.leading, 9)
                                .padding(.trailing, onOpenMember == nil ? 9 : 4)
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if let open = onOpenMember {
                                Button {
                                    Haptics.tap()
                                    open(pin.id)
                                } label: {
                                    Image(systemName: "person.crop.circle")
                                        .font(.system(size: 12, weight: .semibold))
                                        .padding(.trailing, 9)
                                        .padding(.vertical, 6)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .background(.ultraThinMaterial, in: Capsule())
                    }

                    Button {
                        Haptics.select()
                        var points = pins.map(\.coordinate)
                        points.append(contentsOf: zones.map(\.center))
                        camera = .fit(points)
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 9, weight: .bold))
                            Text("Все")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 2)
            }
        }
    }
}

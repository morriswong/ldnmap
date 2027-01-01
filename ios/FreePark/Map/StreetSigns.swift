import MapKit

/// The signs on the streets: £, £0, ? or no entry, so a street's colour says what it means without a key.
enum StreetSigns {
    /// Halfway along a street's longest line, and how long that is.
    struct Spot: Equatable { let point: MKMapPoint; let length: Double
        static func == (a: Spot, b: Spot) -> Bool { a.point.x == b.point.x && a.point.y == b.point.y && a.length == b.length }
    }
    struct Candidate { let id: String; let spot: Spot; let status: ParkingStatus }

    /// Never a crowd, whatever the data.
    static let most = 140

    static func spot(on street: StreetFeature) -> Spot? {
        guard let line = street.lines.max(by: { $0.count < $1.count }), line.count > 1 else { return nil }
        let points = line.map { MKMapPoint($0) }
        let steps = zip(points, points.dropFirst()).map { MapGeometry.planarDistance($0, $1) }
        let length = steps.reduce(0, +)
        var left = length / 2
        for (i, step) in steps.enumerated() {
            if step >= left, step > 0 {
                let along = left / step, a = points[i], b = points[i + 1]
                return Spot(point: MKMapPoint(x: a.x + (b.x - a.x) * along, y: a.y + (b.y - a.y) * along), length: length)
            }
            left -= step
        }
        return Spot(point: points[0], length: length)
    }

    /// The longest streets first, and those you can park on before any you can't. `perPoint`: map points to a screen point.
    static func place(_ all: [Candidate], perPoint: Double) -> [Candidate] {
        let sorted = all.sorted { ($0.spot.length, $0.id) > ($1.spot.length, $1.id) }
        var kept: [Candidate] = []
        for can in [true, false] {
            for new in sorted where new.status.canPark == can {
                guard kept.count < most else { return kept }
                let isCrowded = kept.contains { old in
                    MapGeometry.planarDistance(old.spot.point, new.spot.point) < room(new.status.canPark, old.status.canPark) * perPoint
                }
                if !isCrowded { kept.append(new) }
            }
        }
        return kept
    }

    /// In screen points. The no entry signs are only a hint, so they keep well apart.
    private static func room(_ new: Bool, _ old: Bool) -> Double { new && old ? 58 : new || old ? 44 : 104 }
}

final class StreetSign: NSObject, MKAnnotation {
    let id: String
    let status: ParkingStatus
    let coordinate: CLLocationCoordinate2D
    init(_ c: StreetSigns.Candidate) { id = c.id; status = c.status; coordinate = c.spot.point.coordinate }
}

final class StreetSignView: MKAnnotationView {
    static let reuseID = "streetSign"
    private let face = UILabel(), bar = UIView()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        canShowCallout = false
        isEnabled = false     // a tap is for the street under it
        accessibilityElementsHidden = true     // the streets say it themselves; a hundred signs would be read out one by one
        face.isAccessibilityElement = false
        displayPriority = .required
        collisionMode = .circle
        // An edge of its own view rather than a layer's border, which wouldn't follow light and dark.
        backgroundColor = .themed(0xffffff, 0x000000)
        face.textColor = .onStatus
        face.textAlignment = .center
        face.font = .systemFont(ofSize: 14, weight: .heavy)     // like a map pin, it doesn't grow with the text size
        face.layer.masksToBounds = true
        bar.backgroundColor = .onStatus
        addSubview(face)
        face.addSubview(bar)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(with sign: StreetSign) {
        annotation = sign
        let can = sign.status.canPark, height = can ? 22.0 : 15.0, width = sign.status == .free ? 30 : height
        bounds = CGRect(x: 0, y: 0, width: width, height: height)
        layer.cornerRadius = height / 2
        face.frame = bounds.insetBy(dx: 1.5, dy: 1.5)
        face.layer.cornerRadius = face.bounds.height / 2
        face.backgroundColor = sign.status.uiColor
        face.text = switch sign.status { case .free: "£0"; case .ctrl: "£"; case .unknown: "?"; default: nil }
        bar.isHidden = can
        bar.frame = CGRect(x: face.bounds.midX - 3.75, y: face.bounds.midY - 1.25, width: 7.5, height: 2.5)
        zPriority = can ? .defaultUnselected : .min
    }
}

extension ParkingMapView.Coordinator {
    /// Whenever the map stops, and when what it shows changes. Signs that are still right stay as they are, so none blink.
    func updateSigns(_ mapView: MKMapView, statuses: [String: ParkingStatus]) {
        let streets = drawnFrom?.streets ?? [], view = mapView.visibleMapRect
        if let drawn = signsDrawnAt, MKMapRectEqualToRect(drawn, view) { return }
        signsDrawnAt = view
        var wanted: [StreetSigns.Candidate] = []
        if !streets.isEmpty, mapView.bounds.width > 0 {
            // A little past the edges, so a small drag finds them there.
            let area = view.insetBy(dx: -view.width * 0.15, dy: -view.height * 0.1), box = GeoBox(MKCoordinateRegion(area))
            var found: [StreetSigns.Candidate] = []
            for street in streets where street.noZone == nil && !street.isRedRoute && street.box.intersects(box) {
                guard let status = ParkingOverlayGrouping.status(of: street, statuses: statuses, own: model.bayStatuses(on: street)) else { continue }
                let spot = signSpots[street.id] ?? StreetSigns.spot(on: street)
                signSpots[street.id] = .some(spot)
                if let spot, area.contains(spot.point) { found.append(.init(id: street.id, spot: spot, status: status)) }
            }
            wanted = StreetSigns.place(found, perPoint: view.width / Double(mapView.bounds.width))
        }
        let old = Dictionary(signs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let now = wanted.map { new -> StreetSign in
            if let same = old[new.id], same.status == new.status { return same }
            return StreetSign(new)
        }
        let before = Set(signs.map(ObjectIdentifier.init)), after = Set(now.map(ObjectIdentifier.init))
        let stale = signs.filter { !after.contains(ObjectIdentifier($0)) }, fresh = now.filter { !before.contains(ObjectIdentifier($0)) }
        if !stale.isEmpty { mapView.removeAnnotations(stale) }
        if !fresh.isEmpty { mapView.addAnnotations(fresh) }
        signs = now
    }
}

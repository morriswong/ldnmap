import MapKit

/// One station's price tag, or (thinned out) a plain dot — never an averaged price, always a real
/// station's own. `level`/`showsTag`/`isSelected` are mutated in place by `FuelLayer` when a
/// station's situation changes but it stays on the map, so its view can be refreshed without the
/// annotation being removed and re-added (MapKit doesn't notice a plain property change on its own).
final class FuelAnnotation: NSObject, MKAnnotation {
    var station: FuelStation
    var level: FuelLevel
    var showsTag: Bool
    var isSelected: Bool
    var coordinate: CLLocationCoordinate2D { station.coordinate }

    init(station: FuelStation, level: FuelLevel, showsTag: Bool, isSelected: Bool) {
        self.station = station
        self.level = level
        self.showsTag = showsTag
        self.isSelected = isSelected
    }
}

/// A price tag ("142.9") filled by `FuelLevel`'s colour, or a plain dot — like
/// `ZoneLabelAnnotationView`, a coloured shape with no pin and no callout; MapKit's own annotation
/// selection is disabled (`isEnabled = false`) because `ParkingMapView.tapped` owns picking a
/// station, not MapKit. VoiceOver still reaches it through the accessibility element below.
final class FuelAnnotationView: MKAnnotationView {
    static let reuseID = "fuelTag"

    /// Runs when VoiceOver activates this element — wired up fresh in `viewFor annotation:` each
    /// time, since a reused view's annotation (and so the station it should select) changes.
    var onActivate: (() -> Void)?

    private let halo = UIView()     // the selection ring: a plain background, like the rest of the
                                     // app's dynamic colours, so it tracks the map's own light/dark
                                     // setting without resolving a CALayer colour by hand.
    private let shape = UIView()
    private let label = UILabel()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        canShowCallout = false
        isEnabled = false
        backgroundColor = .clear
        halo.backgroundColor = .label     // stands out on the map; onStatus would vanish into it
        shape.layer.masksToBounds = true
        label.font = .systemFont(ofSize: 11, weight: .bold)
        label.textAlignment = .center
        label.textColor = .onStatus
        addSubview(halo)
        addSubview(shape)
        shape.addSubview(label)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        onActivate = nil
    }

    func configure(with a: FuelAnnotation) {
        self.annotation = a
        shape.backgroundColor = a.level.uiColor
        if a.showsTag {
            label.isHidden = false
            label.text = FuelText.pence(a.station.pence)
            let fit = label.sizeThatFits(CGSize(width: 160, height: 24))
            let size = CGSize(width: ceil(fit.width) + 12, height: ceil(fit.height) + 4)
            shape.layer.cornerRadius = size.height / 2.4
            shape.bounds = CGRect(origin: .zero, size: size)
            label.frame = shape.bounds
        } else {
            label.isHidden = true
            let d: CGFloat = a.isSelected ? 11 : 6
            shape.layer.cornerRadius = d / 2
            shape.bounds = CGRect(x: 0, y: 0, width: d, height: d)
        }
        let pad: CGFloat = 2.5
        halo.isHidden = !a.isSelected
        halo.layer.cornerRadius = shape.layer.cornerRadius + pad
        halo.bounds = shape.bounds.insetBy(dx: -pad, dy: -pad)
        let outer = a.isSelected ? halo.bounds : shape.bounds
        bounds = outer
        shape.center = CGPoint(x: outer.width / 2, y: outer.height / 2)
        halo.center = shape.center
        // Anchored above the point, like a pin, so the tag doesn't sit on top of the spot it marks.
        centerOffset = CGPoint(x: 0, y: -outer.height / 2)
        zPriority = a.isSelected ? .max : (a.showsTag ? .defaultSelected : .defaultUnselected)

        isAccessibilityElement = true
        accessibilityTraits = .button
        let price = String(format: "%.1f pence", a.station.pence)
        let comparison = a.level == .typical ? "" : ", \(a.level.name.lowercased()) than typical"
        accessibilityLabel = "\(a.station.name), \(price)\(comparison)"
    }

    override func accessibilityActivate() -> Bool {
        guard let onActivate else { return false }
        onActivate()
        return true
    }
}

/// The stations on the map: a price tag per station where there's room, thinned to a plain dot
/// (never an average, never invented) where two would collide, always favouring the cheapest — the
/// same screen-spacing approach `ParkingMapView.updateLabels` uses for zone letters. The selected
/// station is exempt from thinning and always shows as a tag, on top. Diffs by station id (adds the
/// new, removes the gone, refreshes what's left in place) and skips the whole pass when nothing
/// about the input or the viewport actually changed, so panning ~700 stations stays smooth.
@MainActor final class FuelLayer {
    /// Station id -> the annotation currently on the map for it.
    private var shown: [String: FuelAnnotation] = [:]
    private var lastSignature: Int?
    private var lastSelectedID: String?

    /// How close two tags' screen positions can be before the dearer one becomes a dot.
    private static let tagSpacingPoints = 46.0
    /// Dots thin at a tighter spacing of their own, so even a packed cluster stays legible rather
    /// than solid, instead of showing every last one.
    private static let dotSpacingPoints = 14.0
    /// Hard caps, in case the data ever holds far more than ~700 stations in view at once.
    private static let maxTags = 120
    private static let maxShown = 400

    func apply(stations: [FuelStation], typical: Double?, selectedID: String?, to mapView: MKMapView) {
        guard mapView.bounds.width > 0 else { return }

        guard !stations.isEmpty else {
            if !shown.isEmpty { mapView.removeAnnotations(Array(shown.values)); shown = [:] }
            lastSignature = nil; lastSelectedID = selectedID
            return
        }

        let box = GeoBox(mapView.region)
        let mapPointsPerScreenPoint = mapView.visibleMapRect.size.width / Double(mapView.bounds.width)

        var hasher = Hasher()
        for s in stations { hasher.combine(s.id); hasher.combine(s.pence) }
        hasher.combine(box); hasher.combine(mapPointsPerScreenPoint); hasher.combine(selectedID)
        let signature = hasher.finalize()
        guard signature != lastSignature else { return }   // same stations, same viewport: nothing to redo
        let selectionChanged = selectedID != lastSelectedID
        lastSignature = signature
        lastSelectedID = selectedID

        let selected = selectedID.flatMap { id in stations.first { $0.id == id } }
        // Cheapest first, like FuelModel.inView, so thinning below always keeps the cheapest tag.
        let visible = stations.filter { box.contains($0.coordinate) }.sorted { ($0.pence, $0.id) < ($1.pence, $1.id) }

        var kept: [String: FuelAnnotation] = [:]
        var tagPoints: [MKMapPoint] = []
        var dotPoints: [MKMapPoint] = []
        var tagCount = 0

        func place(_ station: FuelStation, forceTag: Bool) {
            let mp = MKMapPoint(station.coordinate)
            let level = FuelLevel(station.pence, typical: typical)
            let isSelected = station.id == selectedID
            let fitsAsTag = tagCount < Self.maxTags
                && !tagPoints.contains { MapGeometry.planarDistance($0, mp) < Self.tagSpacingPoints * mapPointsPerScreenPoint }
            if forceTag || fitsAsTag {
                tagPoints.append(mp); tagCount += 1
                kept[station.id] = reuse(station, level: level, showsTag: true, isSelected: isSelected)
            } else if !dotPoints.contains(where: { MapGeometry.planarDistance($0, mp) < Self.dotSpacingPoints * mapPointsPerScreenPoint }) {
                dotPoints.append(mp)
                kept[station.id] = reuse(station, level: level, showsTag: false, isSelected: isSelected)
            }
            // else thinned out entirely: too close to an already-placed dot too.
        }

        // Placed first, and never filtered by the visible box, so it's "always shown" even while
        // the map is still easing towards it (see centreIfNeeded below).
        if let selected { place(selected, forceTag: true) }
        for station in visible where station.id != selectedID {
            guard kept.count < Self.maxShown else { break }
            place(station, forceTag: false)
        }

        applyDiff(kept, to: mapView)
        if selectionChanged { centreIfNeeded(selected, in: mapView) }
    }

    /// The shown tag or dot nearest `target` within `toleranceMapPoints` — a tag wins over a closer
    /// dot, the way a bigger target should. What `ParkingMapView.tapped` selects on a tap.
    func nearestStation(to target: CLLocationCoordinate2D, toleranceMapPoints: Double) -> String? {
        let p = MKMapPoint(target)
        func nearest(_ pool: [FuelAnnotation], within reach: Double) -> String? {
            pool.map { ($0.station.id, MapGeometry.planarDistance(MKMapPoint($0.coordinate), p)) }
                .filter { $0.1 <= reach }
                .min { $0.1 < $1.1 }?.0
        }
        let all = Array(shown.values)
        // A tag is wider than the usual reach: its ends count too.
        return nearest(all.filter(\.showsTag), within: toleranceMapPoints * 1.4) ?? nearest(all.filter { !$0.showsTag }, within: toleranceMapPoints)
    }

    private func reuse(_ station: FuelStation, level: FuelLevel, showsTag: Bool, isSelected: Bool) -> FuelAnnotation {
        if let existing = shown[station.id] {
            existing.station = station      // its price may have changed
            existing.level = level; existing.showsTag = showsTag; existing.isSelected = isSelected
            return existing
        }
        return FuelAnnotation(station: station, level: level, showsTag: showsTag, isSelected: isSelected)
    }

    private func applyDiff(_ kept: [String: FuelAnnotation], to mapView: MKMapView) {
        let staleIDs = Set(shown.keys).subtracting(kept.keys)
        let freshIDs = Set(kept.keys).subtracting(shown.keys)
        if !staleIDs.isEmpty { mapView.removeAnnotations(staleIDs.compactMap { shown[$0] }) }
        if !freshIDs.isEmpty { mapView.addAnnotations(freshIDs.compactMap { kept[$0] }) }
        // Kept annotations were mutated in place by `reuse`; push the change into their live view.
        for id in Set(kept.keys).intersection(shown.keys) {
            guard let annotation = kept[id], let view = mapView.view(for: annotation) as? FuelAnnotationView else { continue }
            view.configure(with: annotation)
        }
        shown = kept
    }

    /// The sheet covers the lower half of the screen: ease the selected station up into view, the
    /// way `ParkingMapView.Coordinator.applyPin` brings a picked place up for the same reason.
    private func centreIfNeeded(_ station: FuelStation?, in mapView: MKMapView) {
        guard let station else { return }
        let size = mapView.bounds.size
        guard size.height > 0 else { return }
        let at = mapView.convert(station.coordinate, toPointTo: mapView)
        let isLow = at.y > size.height * (0.95 - SheetHeight.halfFraction), isHigh = at.y < 90, isAside = at.x < 50 || at.x > size.width - 50
        guard isLow || isHigh || isAside else { return }
        let centre = CGPoint(x: isAside ? at.x : size.width / 2,
                             y: isLow || isHigh ? size.height / 2 + at.y - size.height * 0.6 * (1 - SheetHeight.halfFraction) : size.height / 2)
        mapView.setCenter(mapView.convert(centre, toCoordinateFrom: mapView), animated: mapView.window != nil)
    }
}

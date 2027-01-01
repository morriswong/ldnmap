import MapKit

/// Zones, streets, bays, the Congestion Charge and ULEZ outlines and the current selection: turning the
/// model's features into grouped overlays (see ParkingOverlays.swift for the grouping itself),
/// keeping their draw order and line widths right as the zoom changes, the zone letters at middle
/// zooms, and how all of it is coloured.
extension ParkingMapView.Coordinator {

    // MARK: Applying model state to the map

    func apply(zones: [ZoneFeature], streets: [StreetFeature], bays: [BayFeature] = [], statuses: [String: ParkingStatus],
               congestionZone: [[[CLLocationCoordinate2D]]], ulez: [[[CLLocationCoordinate2D]]] = [], showsParking: Bool, showsCongestion: Bool,
               selection: MapSelection?, to mapView: MKMapView) {
        let from = DrawnFrom(zones: showsParking ? zones : [], streets: showsParking ? streets : [], bays: showsParking ? bays : [],
                             statuses: statuses, streetsVersion: model.streetsVersion)
        let isNew = drawnFrom?.isSame(as: from) != true
        // Close in, the bays show instead of the streets they're on.
        func isColoured(_ street: StreetFeature) -> Bool { showsParking && (from.bays.isEmpty || !BayStore.hidesZoneColour(street)) }
        if isNew {
            applyZones(from.zones, statuses: statuses)
            applyStreets(from.bays.isEmpty ? from.streets : from.streets.filter(isColoured), statuses: statuses)
            applyBays(from.bays, statuses: statuses)
            drawnFrom = from
            signSpots = [:]; signsDrawnAt = nil
        }
        applyEdges()
        applyCCZ(congestionZone, show: showsCongestion)
        applyULEZ(ulez)
        applySelection(selection, streets: model.streets.isEmpty ? streets : model.streets, statuses: statuses, isNew: isNew, isColoured: isColoured)
        showOverlays(on: mapView)
        updateLineWidths(mapView)
        // Fuel mode or Map options' parking toggle hides the colours; the letters follow.
        updateLabels(mapView, zones: showsParking ? zones : [], statuses: statuses)
    }

    // Each of these only works out what should be drawn, and builds what's new. `showOverlays` puts it on the map.

    private func applyZones(_ zones: [ZoneFeature], statuses: [String: ParkingStatus]) {
        /// The zones are the same all along; only which status they're in changes.
        func shapes(_ zones: [ZoneFeature]) -> [MKPolygon] {
            zones.flatMap { zone -> [MKPolygon] in
                if let built = zoneShapes[zone.id] { return built }
                let new = zone.polygons.map(ParkingOverlayGrouping.makePolygon)
                zoneShapes[zone.id] = new
                return new
            }
        }
        let g = ParkingOverlayGrouping.groupZones(zones, statuses: statuses)
        for status in ParkingStatus.allCases where status != .tfl {
            let group = g.byStatus[status] ?? [], sig = ParkingOverlayGrouping.signature(group.lazy.map(\.id))
            guard sig != zoneSignatures[status] else { continue }
            zoneSignatures[status] = sig
            zoneOverlays[status] = group.isEmpty ? nil : ZoneStatusOverlay(status: status, polygons: shapes(group))
        }
        let outlineSig = ParkingOverlayGrouping.signature(g.outlines.lazy.map(\.id))
        guard outlineSig != outlineSignature else { return }
        outlineSignature = outlineSig
        outlineOverlay = g.outlines.isEmpty ? nil : BoroughOutlineOverlay(shapes(g.outlines))
    }

    /// In drawing order: the streets a driver could use go over the ones they can't.
    private static let streetOrder: [ParkingStatus] = [.tfl, .reserved, .permit, .unknown, .ctrl, .free]

    private func applyStreets(_ streets: [StreetFeature], statuses: [String: ParkingStatus]) {
        func shapes(_ streets: [StreetFeature]) -> [MKPolyline] { streets.flatMap { $0.lines.map(ParkingOverlayGrouping.makePolyline) } }
        let g = ParkingOverlayGrouping.groupStreets(streets, statuses: statuses, bayStatuses: { model.bayStatuses(on: $0) })
        for status in Self.streetOrder {
            let own = g.byStatus[status] ?? [], sig = ParkingOverlayGrouping.signature(of: own)
            guard sig != streetSignatures[status] else { continue }
            streetSignatures[status] = sig
            streetOverlays[status] = own.isEmpty ? nil : StreetStatusOverlay(status: status, isRedRoute: false, polylines: shapes(own))
        }
        let outsideSig = ParkingOverlayGrouping.signature(of: g.outside)
        if outsideSig != outsideSignature {
            outsideSignature = outsideSig
            outsideOverlay = g.outside.isEmpty ? nil : OutsideStreetsOverlay(shapes(g.outside))
        }
        let redSig = ParkingOverlayGrouping.signature(of: g.red)
        guard redSig != redRouteSignature else { return }
        redRouteSignature = redSig
        redRouteOverlay = g.red.isEmpty ? nil : StreetStatusOverlay(status: .tfl, isRedRoute: true, polylines: shapes(g.red))
    }

    private func applyBays(_ bays: [BayFeature], statuses: [String: ParkingStatus]) {
        let groups = Dictionary(grouping: bays) { $0.status(statuses) }
        for status in ParkingStatus.allCases {
            let group = groups[status] ?? [], sig = ParkingOverlayGrouping.signature(group.lazy.map(\.id))
            guard sig != baySignatures[status] else { continue }
            baySignatures[status] = sig
            bayOverlays[status] = group.isEmpty ? nil
                : BayStatusOverlay(status: status, polylines: group.flatMap(\.lines).map(ParkingOverlayGrouping.makePolyline))
        }
    }

    /// Dark edges for satellite photos, rebuilt only when the lines on top of them were. The thin red lines you can't park
    /// on go without: there are thousands, and they're meant to sit back.
    private func applyEdges() {
        let isOn = isSatellite == true
        var streetHash = Hasher(), bayHash = Hasher()
        streetHash.combine(streetSignatures); streetHash.combine(redRouteSignature)
        bayHash.combine(baySignatures)
        let streetSig = isOn ? streetHash.finalize() : nil, baySig = isOn ? bayHash.finalize() : nil
        if streetSig != streetEdgeSignature {
            streetEdgeSignature = streetSig
            let lines = isOn ? streetOverlays.values.filter(\.status.canPark).flatMap(\.polylines) : []
            streetEdge = lines.isEmpty ? nil : EdgeOverlay(lines)
        }
        if baySig != bayEdgeSignature {
            bayEdgeSignature = baySig
            let lines = isOn ? bayOverlays.values.filter { $0.status != .tfl }.flatMap(\.polylines) : []
            bayEdge = lines.isEmpty ? nil : EdgeOverlay(lines)
        }
    }

    private func applyCCZ(_ polygons: [[[CLLocationCoordinate2D]]], show: Bool) {
        let sig = show ? polygons.count : 0
        guard sig != cczSignature else { return }
        cczSignature = sig
        cczOverlay = sig == 0 ? nil : CongestionZoneOverlay(polygons.map(ParkingOverlayGrouping.makePolygon))
    }

    /// The zone never changes, so it's built once and kept while it's switched off. Empty: not loaded yet, or off.
    private func applyULEZ(_ polygons: [[[CLLocationCoordinate2D]]]) {
        showsULEZ = !polygons.isEmpty
        if showsULEZ, ulezOverlay == nil { ulezOverlay = ULEZOverlay(polygons.map(ParkingOverlayGrouping.makePolygon)) }
    }

    private func applySelection(_ selection: MapSelection?, streets: [StreetFeature], statuses: [String: ParkingStatus], isNew: Bool,
                                isColoured: (StreetFeature) -> Bool) {
        guard isNew || selection != drawnSelection else { return }
        // The whole street, like the site's parking-streets-sel: every piece sharing this name in this zone, not just the
        // segment under the finger. Each in its own colour, as one end can be free while the other isn't.
        var pieces: [StreetFeature] = [], id: Int?, status: ParkingStatus?, colours = StreetGrouping()
        switch selection {
        case let .bay(bay)?: status = bay.status(statuses); id = bay.id
        case let .zone(zone)?: id = zone.id
        case let .street(street, _)?:
            pieces = streets.filter { $0.name != nil && $0.name == street.name && $0.zone == street.zone && $0.borough == street.borough }
            if pieces.isEmpty { pieces = [street] }
            colours = ParkingOverlayGrouping.groupStreets(pieces.filter(isColoured), statuses: statuses, bayStatuses: { model.bayStatuses(on: $0) })
            if !colours.red.isEmpty { colours.byStatus[.tfl, default: []] += colours.red }
            // Left off the map until it's picked, and then it has to say why.
            let banned = pieces.filter { $0.noZone == .noParking && !$0.isRedRoute && isColoured($0) }
            if !banned.isEmpty { colours.byStatus[.tfl, default: []] += banned }
            if !colours.outside.isEmpty { colours.byStatus[.unknown, default: []] += colours.outside }
        case nil: break
        }
        var hasher = Hasher()
        hasher.combine(id); hasher.combine(status); hasher.combine(ParkingOverlayGrouping.signature(of: pieces))
        hasher.combine(colours.byStatus.mapValues { ParkingOverlayGrouping.signature(of: $0) })
        let signature = hasher.finalize()
        drawnSelection = selection
        // The same street picked somewhere else along it looks the same.
        guard signature != drawnSelectionSignature else { return }
        drawnSelectionSignature = signature
        switch selection {
        case nil:
            selectionOverlays = []
        case .zone(let zone)?:
            let polys = zone.polygons.map(ParkingOverlayGrouping.makePolygon)
            selectionOverlays = [SelectionOverlay(.zone(MKMultiPolygon(polys)))]
        case .bay(let bay)?:
            let shape = SelectionOverlay.Shape.bay(MKMultiPolyline(bay.lines.map(ParkingOverlayGrouping.makePolyline)), status ?? .unknown)
            selectionOverlays = [SelectionOverlay(shape, .ring), SelectionOverlay(shape, .gap), SelectionOverlay(shape, .colour)]
        case .street?:
            func shape(_ pieces: [StreetFeature], _ status: ParkingStatus) -> SelectionOverlay.Shape {
                .street(MKMultiPolyline(pieces.flatMap(\.lines).map(ParkingOverlayGrouping.makePolyline)), status)
            }
            // As wide as its widest colour.
            let whole = shape(pieces, colours.byStatus.keys.first(where: \.canPark) ?? .tfl)
            selectionOverlays = [SelectionOverlay(whole, .ring), SelectionOverlay(whole, .gap)]
                + Self.streetOrder.compactMap { status in colours.byStatus[status].map { SelectionOverlay(shape($0, status), .colour) } }
        }
    }

    /// The streets say it all once they're drawn. Zones are for further out, and for while the streets are on their way.
    var showsZones: Bool { drawnFrom?.streets.isEmpty ?? true }

    /// Everything to draw, from the bottom up: zones, streets, a selected street, bays, the ULEZ and Congestion
    /// Charge outlines, a selected bay or zone, then the route — all under Apple's own labels, since everything is `.aboveRoads`.
    private var overlaysInOrder: [MKOverlay] {
        var order: [MKOverlay] = []
        if showsZones {
            if let o = outlineOverlay { order.append(o) }
            for status in ParkingStatus.allCases where status != .tfl {
                if let o = zoneOverlays[status] { order.append(o) }
            }
        }
        if let o = streetEdge { order.append(o) }
        if let o = outsideOverlay { order.append(o) }
        if let o = redRouteOverlay { order.append(o) }
        for status in Self.streetOrder { if let o = streetOverlays[status] { order.append(o) } }
        order += selectionOverlays.filter(\.isStreet) as [MKOverlay]
        if let o = bayEdge { order.append(o) }
        for status in [.tfl, .reserved, .unknown, .permit, .ctrl, .free] as [ParkingStatus] { if let o = bayOverlays[status] { order.append(o) } }
        if showsULEZ, let o = ulezOverlay { order.append(o) }
        if let o = cczOverlay { order.append(o) }
        order += selectionOverlays.filter { !$0.isStreet } as [MKOverlay]
        order += routeLines as [MKOverlay]
        return order
    }

    /// Puts each new overlay straight into its place, then takes away what it replaced: in that order, so nothing blinks.
    /// One that's on the map already is never touched, because MapKit draws an overlay again from nothing when it's put
    /// back in, even at the same place. They never need to move: two overlays always go in the same order.
    func showOverlays(on mapView: MKMapView) {
        let wanted = overlaysInOrder, shown = mapView.overlays(in: .aboveRoads)
        let before = Set(shown.map { ObjectIdentifier($0) }), after = Set(wanted.map { ObjectIdentifier($0) })
        var below: MKOverlay?
        for overlay in wanted {
            if !before.contains(ObjectIdentifier(overlay)) {
                if let below { mapView.insertOverlay(overlay, above: below) } else { mapView.insertOverlay(overlay, at: 0, level: .aboveRoads) }
            }
            below = overlay
        }
        let old = shown.filter { !after.contains(ObjectIdentifier($0)) }
        if !old.isEmpty { mapView.removeOverlays(old) }
    }

    // MARK: Zoom-dependent widths, updated in place (never rebuilding the overlay)

    func updateLineWidths(_ mapView: MKMapView) {
        for overlay in overlaysInOrder {
            let renderer = mapView.renderer(for: overlay)
            if let zones = renderer as? ZoneRenderer { paint(zones, for: overlay, in: mapView) }     // fainter once bays show
            guard let r = renderer as? MKOverlayPathRenderer else { continue }
            if let width = lineWidth(of: overlay), r.lineWidth != width { r.lineWidth = width }
        }
    }

    /// nil for the ones that don't change with the zoom, and for zones (`ZoneRenderer` works its own out).
    private func lineWidth(of overlay: MKOverlay) -> CGFloat? {
        let zoom = currentZoom
        switch overlay {
        case let o as StreetStatusOverlay: return ParkingMapView.Style.streetLineWidth(atZoom: zoom, o.status, isRedRoute: o.isRedRoute)
        case is OutsideStreetsOverlay: return ParkingMapView.Style.streetLineWidth(atZoom: zoom) * 0.6
        case let o as BayStatusOverlay: return ParkingMapView.Style.bayLineWidth(atZoom: zoom, o.status)
        case is CongestionZoneOverlay, is ULEZOverlay: return ParkingMapView.Style.cczLineWidth(atZoom: zoom)
        case let o as EdgeOverlay:
            return (o === bayEdge ? ParkingMapView.Style.bayLineWidth(atZoom: zoom, .ctrl) : ParkingMapView.Style.streetLineWidth(atZoom: zoom, .ctrl))
                + ParkingMapView.Style.edge
        case let o as SelectionOverlay: return ParkingMapView.Style.selectionLineWidth(atZoom: zoom, o)
        default: return nil
        }
    }

    // MARK: Zone letters, at middle zooms only, thinned so they don't crowd

    func updateLabels(_ mapView: MKMapView, zones: [ZoneFeature], statuses: [String: ParkingStatus]) {
        updateSigns(mapView, statuses: statuses)
        let zoom = currentZoom
        guard showsZones, zoom >= 11, zoom <= 16.5, mapView.bounds.width > 0 else {
            if !labelAnnotations.isEmpty { mapView.removeAnnotations(labelAnnotations); labelAnnotations = [] }
            return
        }
        let box = GeoBox(mapView.region)
        let mapPointsPerScreenPoint = mapView.visibleMapRect.size.width / Double(mapView.bounds.width)
        let minSpacing = 36 * mapPointsPerScreenPoint
        let shown = Dictionary(labelAnnotations.map { ($0.zoneID, $0) }, uniquingKeysWith: { a, _ in a })
        var kept: [ZoneLabelAnnotation] = []
        var keptPoints: [MKMapPoint] = []
        for zone in zones {
            guard !zone.isOutline, let label = zone.label, box.contains(label) else { continue }
            let mp = MKMapPoint(label)
            if keptPoints.contains(where: { MapGeometry.planarDistance($0, mp) < minSpacing }) { continue }
            let status = zone.ruleKey.flatMap { statuses[$0] } ?? .unknown
            // Keep the annotation already on the map, unless its colour is out of date.
            if let old = shown[zone.id], old.status == status { kept.append(old) }
            else { kept.append(ZoneLabelAnnotation(zone: zone, status: status)) }
            keptPoints.append(mp)
            if kept.count >= 60 { break }   // a hard cap: never a crowd, whatever the data
        }
        let before = Set(labelAnnotations.map(ObjectIdentifier.init)), after = Set(kept.map(ObjectIdentifier.init))
        let stale = labelAnnotations.filter { !after.contains(ObjectIdentifier($0)) }
        let fresh = kept.filter { !before.contains(ObjectIdentifier($0)) }
        if !stale.isEmpty { mapView.removeAnnotations(stale) }
        if !fresh.isEmpty { mapView.addAnnotations(fresh) }
        labelAnnotations = kept
    }

    // MARK: MKMapViewDelegate — rendering and colour

    func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
        let r = makeRenderer(for: overlay)
        if let width = lineWidth(of: overlay) { (r as? MKOverlayPathRenderer)?.lineWidth = width }
        paint(r, for: overlay, in: mapView)
        return r
    }

    private func makeRenderer(for overlay: MKOverlay) -> MKOverlayRenderer {
        switch overlay {
        case let o as RouteLine: return o.renderer()
        case let o as ZoneStatusOverlay:
            return ZoneRenderer(o)
        case let o as BoroughOutlineOverlay:
            let r = MKMultiPolygonRenderer(multiPolygon: o)
            r.lineWidth = 1.5
            r.lineDashPattern = [3, 2]
            return r
        case let o as CongestionZoneOverlay:
            let r = MKMultiPolygonRenderer(multiPolygon: o)
            r.lineDashPattern = [8, 5]
            r.lineCap = .butt   // round ends would fill the gaps
            r.lineJoin = .round
            return r
        case let o as ULEZOverlay:
            let r = MKMultiPolygonRenderer(multiPolygon: o)
            r.lineJoin = .round
            return r
        case let o as BayStatusOverlay:
            let r = MKMultiPolylineRenderer(multiPolyline: o)
            r.lineCap = .butt   // round ends would join neighbouring bays
            r.lineJoin = .round
            return r
        case let o as StreetStatusOverlay:
            let r = MKMultiPolylineRenderer(multiPolyline: o)
            r.lineCap = .round
            r.lineJoin = .round
            return r
        case is EdgeOverlay, is OutsideStreetsOverlay:
            let r = MKMultiPolylineRenderer(multiPolyline: overlay as! MKMultiPolyline)
            r.lineCap = .round
            r.lineJoin = .round
            return r
        case let o as SelectionOverlay:
            switch o.shape {
            case .zone(let p):
                return MKMultiPolygonRenderer(multiPolygon: p)
            case .street(let p, _), .bay(let p, _):
                let r = MKMultiPolylineRenderer(multiPolyline: p)
                r.lineCap = o.part == .colour && !o.isStreet ? .butt : .round   // the colour ends where the bay does
                r.lineJoin = .round
                return r
            }
        default:
            return MKOverlayRenderer(overlay: overlay)
        }
    }

    /// Colours are worked out from the map's own light or dark setting. Left dynamic, MapKit draws
    /// them with the iPhone's setting, which is wrong when the app is set to the other one.
    private func paint(_ renderer: MKOverlayRenderer, for overlay: MKOverlay, in mapView: MKMapView) {
        if let zones = renderer as? ZoneRenderer, let o = overlay as? ZoneStatusOverlay {
            zones.look = .init(color: o.status.uiColor.resolvedColor(with: mapView.traitCollection), isAmongBays: !bayOverlays.isEmpty)
        }
        guard let r = renderer as? MKOverlayPathRenderer else { return }
        func set(fill: UIColor? = nil, _ fillAlpha: CGFloat = 1, stroke: UIColor, _ strokeAlpha: CGFloat = 1) {
            let fill = fill?.resolvedColor(with: mapView.traitCollection).withAlphaComponent(fillAlpha)
            let stroke = stroke.resolvedColor(with: mapView.traitCollection).withAlphaComponent(strokeAlpha)
            if r.fillColor != fill { r.fillColor = fill }
            if r.strokeColor != stroke { r.strokeColor = stroke }
        }
        switch overlay {
        case is BoroughOutlineOverlay: set(fill: ParkingStatus.unknown.uiColor, 0.06, stroke: ParkingStatus.unknown.uiColor, 0.9)
        case is CongestionZoneOverlay: set(stroke: .congestion, 0.9)
        case is ULEZOverlay: set(stroke: .ulez, 0.9)
        case let o as BayStatusOverlay: set(stroke: o.status.uiColor, o.status == .tfl ? 0.7 : 1)
        case let o as StreetStatusOverlay: set(stroke: o.status.uiColor, o.status.canPark ? 1 : 0.6)
        case is EdgeOverlay: set(stroke: .black, 0.6)
        case is OutsideStreetsOverlay: set(stroke: ParkingStatus.unknown.uiColor, 0.5)
        case let o as SelectionOverlay:
            switch (o.part, o.shape) {
            case (.ring, _): set(stroke: .label)
            case (.gap, _): set(stroke: .systemBackground)
            case (.colour, .bay(_, let status)): set(stroke: status.uiColor)
            // Solid: the gap is right under it.
            case (.colour, .street(_, let status)): set(stroke: status.uiColor)
            case (.colour, .zone): break   // the zone draws its own
            }
        default: break   // the route is the same yellow in both
        }
    }

    /// Stations, parks and the like, to know where you are by. Shops and cafes would only hide the streets.
    private static let landmarks: MKPointOfInterestFilter = {
        var kinds: [MKPointOfInterestCategory] = [.publicTransport, .park, .hospital, .museum, .theater, .stadium, .university]
        if #available(iOS 18, *) { kinds += [.nationalMonument, .castle] }
        return MKPointOfInterestFilter(including: kinds)
    }()

    /// The plain map is muted, or satellite photos with street names, with only landmarks on both so the parking colours
    /// stand out. Photos are busy and mostly dark, so they always get the brighter dark-mode colours.
    func applyStyle(isSatellite: Bool, to mapView: MKMapView) {
        guard isSatellite != self.isSatellite else { return }
        self.isSatellite = isSatellite
        if isSatellite {
            let photos = MKHybridMapConfiguration(elevationStyle: .flat)
            photos.pointOfInterestFilter = Self.landmarks
            mapView.preferredConfiguration = photos
        } else {
            let plain = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
            plain.pointOfInterestFilter = Self.landmarks
            mapView.preferredConfiguration = plain
        }
        mapView.overrideUserInterfaceStyle = isSatellite ? .dark : .unspecified
    }

    func repaint(_ mapView: MKMapView) {
        for overlay in mapView.overlays {
            guard let r = mapView.renderer(for: overlay) else { continue }
            paint(r, for: overlay, in: mapView)
            r.setNeedsDisplay()
        }
    }
}

private extension UIColor {
    /// The ULEZ outline. TfL's signs are green, but green on this map means free: this is the furthest from every parking
    /// colour and the Congestion Charge's orange, on the light map, the dark one and photos.
    static let ulez = UIColor.themed(0x0891b2, 0x22d3ee)
}

// MARK: - Zoom-dependent styling (mirrors app.js's Mapbox GL `interpolate` stops)

extension ParkingMapView {
    enum Style {
        static func zoneFillAlpha(atZoom zoom: Double) -> CGFloat {
            CGFloat(MapGeometry.interpolate(zoom, [(9, 0.24), (12, 0.16), (15, 0.09), (17, 0.05)]))
        }
        static func zoneLineWidth(atZoom zoom: Double) -> CGFloat {
            CGFloat(MapGeometry.interpolate(zoom, [(9, 0.5), (12, 1), (16, 2.5)]))
        }
        static func streetLineWidth(atZoom zoom: Double) -> CGFloat {
            CGFloat(MapGeometry.interpolate(zoom, [(15, 3), (18, 9)]))
        }
        /// Streets you can park on are thick and the rest thin, so it never rests on colour alone.
        static func streetLineWidth(atZoom zoom: Double, _ status: ParkingStatus, isRedRoute: Bool = false) -> CGFloat {
            streetLineWidth(atZoom: zoom) * (isRedRoute ? 1.1 : status.canPark ? 1.7 : 0.6)
        }
        /// The bays you might use stand out; lines you can't park on sit back.
        static func bayLineWidth(atZoom zoom: Double, _ status: ParkingStatus) -> CGFloat {
            CGFloat(MapGeometry.interpolate(zoom, [(15, 3.5), (17, 6), (19, 8)])) * (status == .tfl ? 0.4 : status == .reserved ? 0.7 : 1)
        }
        static func cczLineWidth(atZoom zoom: Double) -> CGFloat {
            CGFloat(MapGeometry.interpolate(zoom, [(10, 1.5), (14, 2.5), (17, 4)]))
        }
        /// How much wider the dark edge on satellite photos is than the line on it: about a point each side.
        static let edge: CGFloat = 2.2
        static func selectionLineWidth(atZoom zoom: Double, _ overlay: SelectionOverlay) -> CGFloat {
            let line: CGFloat
            switch overlay.shape {
            case .zone: return streetLineWidth(atZoom: zoom) * 0.55 + 1
            case .street(_, let status): line = streetLineWidth(atZoom: zoom, status)
            case .bay(_, let status): line = bayLineWidth(atZoom: zoom, status)
            }
            switch overlay.part {
            case .ring: return line + 7
            case .gap: return line + 3
            case .colour: return line
            }
        }
    }
}

// MARK: - Zone letters

/// One zone's label ("E", "B2", …), reused like any MKAnnotation.
final class ZoneLabelAnnotation: NSObject, MKAnnotation {
    let zoneID: Int
    let text: String
    let status: ParkingStatus
    let coordinate: CLLocationCoordinate2D
    init(zone: ZoneFeature, status: ParkingStatus) {
        zoneID = zone.id
        text = zone.zone
        self.status = status
        coordinate = zone.label ?? CLLocationCoordinate2D(latitude: 0, longitude: 0)
    }
}

/// A plain coloured letter with a halo, like the site's `parking-zones-label` — no pin, no callout.
final class ZoneLabelAnnotationView: MKAnnotationView {
    static let reuseID = "zoneLabel"
    private let label = UILabel()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        canShowCallout = false
        isEnabled = false
        backgroundColor = .clear
        label.font = .systemFont(ofSize: 12, weight: .bold)
        label.textAlignment = .center
        label.textColor = .onStatus
        label.layer.cornerRadius = 5
        label.layer.masksToBounds = true
        addSubview(label)
        bounds = CGRect(x: 0, y: 0, width: 32, height: 18)
        label.frame = bounds
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(with annotation: ZoneLabelAnnotation) {
        self.annotation = annotation
        label.text = annotation.text
        // Wide enough for the whole name ("CA-F(N)"): a cut-off one could be any of several zones.
        bounds = CGRect(x: 0, y: 0, width: min(max(28, label.intrinsicContentSize.width + 10), 110), height: 18)
        label.frame = bounds
        label.backgroundColor = annotation.status.uiColor
    }
}

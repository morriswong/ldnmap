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
        if drawnFrom?.isSame(as: from) != true {
            applyZones(from.zones, statuses: statuses)
            // Close in, the bays show instead of the streets they're on.
            applyStreets(from.bays.isEmpty ? from.streets : from.streets.filter { !BayStore.hidesZoneColour($0) }, statuses: statuses)
            applyBays(from.bays, statuses: statuses)
            drawnFrom = from
        }
        applyEdges()
        applyCCZ(congestionZone, show: showsCongestion)
        applyULEZ(ulez)
        applySelection(selection, streets: model.streets.isEmpty ? streets : model.streets, statuses: statuses)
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

    /// In drawing order: the dashes go over the plain lines.
    private static let streetGroups: [StreetGroup] = [false, true].flatMap { isDashed in
        ParkingStatus.allCases.filter { $0 != .tfl }.map { StreetGroup(status: $0, isDashed: isDashed) }
    }

    private func applyStreets(_ streets: [StreetFeature], statuses: [String: ParkingStatus]) {
        func shapes(_ streets: [StreetFeature]) -> [MKPolyline] { streets.flatMap { $0.lines.map(ParkingOverlayGrouping.makePolyline) } }
        let g = ParkingOverlayGrouping.groupStreets(streets, statuses: statuses, bayStatuses: { model.bayStatuses(on: $0) })
        for group in Self.streetGroups {
            let own = (group.isDashed ? g.dashedByStatus : g.byStatus)[group.status] ?? [], sig = ParkingOverlayGrouping.signature(of: own)
            guard sig != streetSignatures[group] else { continue }
            streetSignatures[group] = sig
            streetOverlays[group] = own.isEmpty ? nil
                : StreetStatusOverlay(status: group.status, isRedRoute: false, isDashed: group.isDashed, polylines: shapes(own))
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
            let lines = isOn ? streetOverlays.values.filter { !$0.isDashed }.flatMap(\.polylines) + (redRouteOverlay?.polylines ?? []) : []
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

    private func applySelection(_ selection: MapSelection?, streets: [StreetFeature], statuses: [String: ParkingStatus]) {
        // A bay is drawn again in its own colour, which follows the time.
        var status: ParkingStatus?
        if case let .bay(bay)? = selection { status = bay.status(statuses) }
        guard selection != drawnSelection || status != drawnSelectionStatus || (selection != nil && selectionOverlays.isEmpty) else { return }
        drawnSelection = selection
        drawnSelectionStatus = status
        switch selection {
        case nil:
            selectionOverlays = []
        case .zone(let zone)?:
            let polys = zone.polygons.map(ParkingOverlayGrouping.makePolygon)
            selectionOverlays = [SelectionOverlay(.zone(MKMultiPolygon(polys)))]
        case .bay(let bay)?:
            let shape = SelectionOverlay.Shape.bay(MKMultiPolyline(bay.lines.map(ParkingOverlayGrouping.makePolyline)), status ?? .unknown)
            selectionOverlays = [SelectionOverlay(shape, .ring), SelectionOverlay(shape, .gap), SelectionOverlay(shape, .colour)]
        case .street(let street, _)?:
            // The whole street, like the site's parking-streets-sel: every piece sharing this
            // name in this zone, not just the segment under the finger.
            let matches = streets.filter {
                $0.name != nil && $0.name == street.name && $0.zone == street.zone && $0.borough == street.borough
            }
            let lines = (matches.isEmpty ? [street] : matches).flatMap { $0.lines }.map(ParkingOverlayGrouping.makePolyline)
            let shape = SelectionOverlay.Shape.street(MKMultiPolyline(lines))
            selectionOverlays = [SelectionOverlay(shape, .ring), SelectionOverlay(shape, .gap)]
        }
    }

    /// Everything to draw, from the bottom up: zones, then a selected street's outline, streets, bays, the ULEZ and Congestion
    /// Charge outlines, a selected bay or zone, then the route — all under Apple's own labels, since everything is `.aboveRoads`.
    private var overlaysInOrder: [MKOverlay] {
        var order: [MKOverlay] = []
        if let o = outlineOverlay { order.append(o) }
        for status in ParkingStatus.allCases where status != .tfl {
            if let o = zoneOverlays[status] { order.append(o) }
        }
        if let o = streetEdge { order.append(o) }
        order += selectionOverlays.filter(\.isUnderStreets) as [MKOverlay]
        if let o = outsideOverlay { order.append(o) }
        for group in Self.streetGroups { if let o = streetOverlays[group] { order.append(o) } }
        if let o = redRouteOverlay { order.append(o) }
        if let o = bayEdge { order.append(o) }
        for status in [.tfl, .reserved, .unknown, .permit, .ctrl, .free] as [ParkingStatus] { if let o = bayOverlays[status] { order.append(o) } }
        if showsULEZ, let o = ulezOverlay { order.append(o) }
        if let o = cczOverlay { order.append(o) }
        order += selectionOverlays.filter { !$0.isUnderStreets } as [MKOverlay]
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
            guard let r = mapView.renderer(for: overlay) as? MKOverlayPathRenderer else { continue }
            if overlay is ZoneStatusOverlay { paint(r, for: overlay, in: mapView) }     // its colours fade with the zoom too
            if let width = lineWidth(of: overlay), r.lineWidth != width { r.lineWidth = width }
        }
    }

    /// nil for the ones that don't change with the zoom.
    private func lineWidth(of overlay: MKOverlay) -> CGFloat? {
        let zoom = currentZoom
        switch overlay {
        case is ZoneStatusOverlay: return bayOverlays.isEmpty ? ParkingMapView.Style.zoneLineWidth(atZoom: zoom) : 1
        case is StreetStatusOverlay: return ParkingMapView.Style.streetLineWidth(atZoom: zoom)
        case is OutsideStreetsOverlay: return ParkingMapView.Style.streetLineWidth(atZoom: zoom) * 0.6
        case let o as BayStatusOverlay: return ParkingMapView.Style.bayLineWidth(atZoom: zoom, o.status)
        case is CongestionZoneOverlay, is ULEZOverlay: return ParkingMapView.Style.cczLineWidth(atZoom: zoom)
        case let o as EdgeOverlay:
            return (o === bayEdge ? ParkingMapView.Style.bayLineWidth(atZoom: zoom, .ctrl) : ParkingMapView.Style.streetLineWidth(atZoom: zoom))
                + ParkingMapView.Style.edge
        case let o as SelectionOverlay: return ParkingMapView.Style.selectionLineWidth(atZoom: zoom, o)
        default: return nil
        }
    }

    // MARK: Zone letters, at middle zooms only, thinned so they don't crowd

    func updateLabels(_ mapView: MKMapView, zones: [ZoneFeature], statuses: [String: ParkingStatus]) {
        let zoom = currentZoom
        guard zoom >= 11, zoom <= 16.5, mapView.bounds.width > 0 else {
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
            return MKMultiPolygonRenderer(multiPolygon: o)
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
            r.lineCap = o.isDashed ? .butt : .round   // round ends would fill the gaps
            r.lineJoin = .round
            if o.isDashed { r.lineDashPattern = [7, 7] }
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
            case .street(let p), .bay(let p, _):
                let r = MKMultiPolylineRenderer(multiPolyline: p)
                r.lineCap = o.part == .colour ? .butt : .round   // the colour ends where the bay does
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
        guard let r = renderer as? MKOverlayPathRenderer else { return }
        func set(fill: UIColor? = nil, _ fillAlpha: CGFloat = 1, stroke: UIColor, _ strokeAlpha: CGFloat = 1) {
            let fill = fill?.resolvedColor(with: mapView.traitCollection).withAlphaComponent(fillAlpha)
            let stroke = stroke.resolvedColor(with: mapView.traitCollection).withAlphaComponent(strokeAlpha)
            if r.fillColor != fill { r.fillColor = fill }
            if r.strokeColor != stroke { r.strokeColor = stroke }
        }
        switch overlay {
        case let o as ZoneStatusOverlay:
            // Among single bays, a bold zone edge would look like one of them.
            set(fill: o.status.uiColor, ParkingMapView.Style.zoneFillAlpha(atZoom: currentZoom),
                stroke: o.status.uiColor, bayOverlays.isEmpty ? 0.6 : 0.3)
        case is BoroughOutlineOverlay: set(fill: ParkingStatus.unknown.uiColor, 0.06, stroke: ParkingStatus.unknown.uiColor, 0.9)
        case is CongestionZoneOverlay: set(stroke: .congestion, 0.9)
        case is ULEZOverlay: set(stroke: .ulez, 0.9)
        case let o as BayStatusOverlay: set(stroke: o.status.uiColor, o.status == .tfl ? 0.7 : 1)
        case let o as StreetStatusOverlay: set(stroke: o.isRedRoute ? ParkingStatus.tfl.uiColor : o.status.uiColor, o.isDashed ? 1 : 0.85)
        case is EdgeOverlay: set(stroke: .black, 0.6)
        case is OutsideStreetsOverlay: set(stroke: ParkingStatus.unknown.uiColor, 0.5)
        case let o as SelectionOverlay:
            switch (o.part, o.shape) {
            case (.ring, _): set(stroke: .label)
            case (.gap, _): set(stroke: .systemBackground)
            case (.colour, .bay(_, let status)): set(stroke: status.uiColor)
            case (.colour, _): break   // drawn by the streets and zones themselves
            }
        default: break   // the route is the same yellow in both
        }
    }

    /// The plain map is muted, or satellite photos with street names, with places of interest off in both so the
    /// parking colours stand out. Photos are busy and mostly dark, so they always get the brighter dark-mode colours.
    func applyStyle(isSatellite: Bool, to mapView: MKMapView) {
        guard isSatellite != self.isSatellite else { return }
        self.isSatellite = isSatellite
        if isSatellite {
            let photos = MKHybridMapConfiguration(elevationStyle: .flat)
            photos.pointOfInterestFilter = .excludingAll
            mapView.preferredConfiguration = photos
        } else {
            let plain = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
            plain.pointOfInterestFilter = .excludingAll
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
            case .street: line = streetLineWidth(atZoom: zoom)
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

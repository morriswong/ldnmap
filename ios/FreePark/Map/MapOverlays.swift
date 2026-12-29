import MapKit

/// Zones, streets, bays, the Congestion Charge outline and the current selection: turning the
/// model's features into grouped overlays (see ParkingOverlays.swift for the grouping itself),
/// keeping their draw order and line widths right as the zoom changes, the zone letters at middle
/// zooms, and how all of it is coloured.
extension ParkingMapView.Coordinator {

    // MARK: Applying model state to the map

    func apply(zones: [ZoneFeature], streets: [StreetFeature], bays: [BayFeature] = [], statuses: [String: ParkingStatus],
               congestionZone: [[[CLLocationCoordinate2D]]], showsParking: Bool, showsCongestion: Bool,
               selection: MapSelection?, to mapView: MKMapView) {
        applyZones(zones, statuses: statuses, showsParking: showsParking, to: mapView)
        applyStreets(streets, statuses: statuses, showsParking: showsParking, to: mapView)
        applyBays(showsParking ? bays : [], statuses: statuses, to: mapView)
        applyCCZ(congestionZone, show: showsCongestion, to: mapView)
        applySelection(selection, streets: model.streets.isEmpty ? streets : model.streets, to: mapView)
        reorderOverlays(mapView)
        updateLineWidths(mapView)
        // Fuel mode or Map options' parking toggle hides the colours; the letters follow.
        updateLabels(mapView, zones: showsParking ? zones : [], statuses: statuses)
    }

    private func applyZones(_ zones: [ZoneFeature], statuses: [String: ParkingStatus],
                             showsParking: Bool, to mapView: MKMapView) {
        let g = showsParking ? ParkingOverlayGrouping.groupZones(zones, statuses: statuses) : ZoneGrouping()
        for status in ParkingStatus.allCases where status != .tfl {
            let ids = g.idsByStatus[status] ?? []
            let sig = ParkingOverlayGrouping.signature(ids)
            guard sig != zoneSignatures[status] else { continue }
            let old = zoneOverlays[status]
            if ids.isEmpty {
                zoneOverlays[status] = nil
                zoneSignatures[status] = nil
            } else {
                let new = ZoneStatusOverlay(status: status, polygons: g.polysByStatus[status] ?? [])
                mapView.addOverlay(new, level: .aboveRoads)
                zoneOverlays[status] = new
                zoneSignatures[status] = sig
            }
            if let old { mapView.removeOverlay(old) }   // added-before-removed above: no flicker
        }
        let outlineSig = ParkingOverlayGrouping.signature(g.outlineIds)
        guard outlineSig != outlineSignature else { return }
        let oldOutline = outlineOverlay
        if g.outlineIds.isEmpty {
            outlineOverlay = nil; outlineSignature = nil
        } else {
            let new = BoroughOutlineOverlay(g.outlinePolys)
            mapView.addOverlay(new, level: .aboveRoads)
            outlineOverlay = new; outlineSignature = outlineSig
        }
        if let oldOutline { mapView.removeOverlay(oldOutline) }
    }

    private func applyStreets(_ streets: [StreetFeature], statuses: [String: ParkingStatus],
                               showsParking: Bool, to mapView: MKMapView) {
        let g = showsParking ? ParkingOverlayGrouping.groupStreets(streets, statuses: statuses) : StreetGrouping()
        for status in ParkingStatus.allCases where status != .tfl {
            let ids = g.idsByStatus[status] ?? []
            let sig = ParkingOverlayGrouping.signature(ids)
            guard sig != streetSignatures[status] else { continue }
            let old = streetOverlays[status]
            if ids.isEmpty {
                streetOverlays[status] = nil
                streetSignatures[status] = nil
            } else {
                let new = StreetStatusOverlay(status: status, isRedRoute: false, polylines: g.polysByStatus[status] ?? [])
                mapView.addOverlay(new, level: .aboveRoads)
                streetOverlays[status] = new
                streetSignatures[status] = sig
            }
            if let old { mapView.removeOverlay(old) }
        }
        let redSig = ParkingOverlayGrouping.signature(g.redIds)
        guard redSig != redRouteSignature else { return }
        let oldRed = redRouteOverlay
        if g.redIds.isEmpty {
            redRouteOverlay = nil; redRouteSignature = nil
        } else {
            let new = StreetStatusOverlay(status: .tfl, isRedRoute: true, polylines: g.redPolys)
            mapView.addOverlay(new, level: .aboveRoads)
            redRouteOverlay = new; redRouteSignature = redSig
        }
        if let oldRed { mapView.removeOverlay(oldRed) }
    }

    private func applyBays(_ bays: [BayFeature], statuses: [String: ParkingStatus], to mapView: MKMapView) {
        let groups = Dictionary(grouping: bays) { $0.status(statuses) }
        for status in ParkingStatus.allCases {
            let group = groups[status] ?? []
            let sig = group.isEmpty ? nil : ParkingOverlayGrouping.signature(group.map(\.id))
            guard sig != baySignatures[status] else { continue }
            let old = bayOverlays[status]
            bayOverlays[status] = nil
            baySignatures[status] = sig
            if !group.isEmpty {
                let new = BayStatusOverlay(status: status, polylines: group.flatMap(\.lines).map(ParkingOverlayGrouping.makePolyline))
                mapView.addOverlay(new, level: .aboveRoads)
                bayOverlays[status] = new
            }
            if let old { mapView.removeOverlay(old) }
        }
    }

    private func applyCCZ(_ polygons: [[[CLLocationCoordinate2D]]], show: Bool, to mapView: MKMapView) {
        let sig = show ? polygons.count.hashValue : 0
        guard sig != cczSignature else { return }
        let old = cczOverlay
        if !show || polygons.isEmpty {
            cczOverlay = nil
        } else {
            let new = CongestionZoneOverlay(polygons.map(ParkingOverlayGrouping.makePolygon))
            mapView.addOverlay(new, level: .aboveRoads)
            cczOverlay = new
        }
        cczSignature = sig
        if let old { mapView.removeOverlay(old) }
    }

    private func applySelection(_ selection: MapSelection?, streets: [StreetFeature], to mapView: MKMapView) {
        guard selection != drawnSelection || (selection != nil && selectionOverlay == nil) else { return }
        drawnSelection = selection
        let old = selectionOverlay
        guard let selection else {
            selectionOverlay = nil
            if let old { mapView.removeOverlay(old) }
            return
        }
        let new: SelectionOverlay
        switch selection {
        case .zone(let zone):
            let polys = zone.polygons.map(ParkingOverlayGrouping.makePolygon)
            new = SelectionOverlay(.zone(MKMultiPolygon(polys)))
        case .bay(let bay):
            new = SelectionOverlay(.street(MKMultiPolyline(bay.lines.map(ParkingOverlayGrouping.makePolyline))))
        case .street(let street, _):
            // The whole street, like the site's parking-streets-sel: every piece sharing this
            // name in this zone, not just the segment under the finger.
            let matches = streets.filter {
                $0.name != nil && $0.name == street.name && $0.zone == street.zone && $0.borough == street.borough
            }
            let lines = (matches.isEmpty ? [street] : matches).flatMap { $0.lines }.map(ParkingOverlayGrouping.makePolyline)
            new = SelectionOverlay(.street(MKMultiPolyline(lines)))
        }
        mapView.addOverlay(new, level: .aboveRoads)
        selectionOverlay = new
        if let old { mapView.removeOverlay(old) }
    }

    /// Repositions (never removes/re-adds) every overlay into the right draw order: zone
    /// fill+outline, then streets, then the Congestion Charge outline, then the selection —
    /// all under Apple's own roads and labels, since everything here is `.aboveRoads`.
    func reorderOverlays(_ mapView: MKMapView) {
        var order: [MKOverlay] = []
        if let o = outlineOverlay { order.append(o) }
        for status in ParkingStatus.allCases where status != .tfl {
            if let o = zoneOverlays[status] { order.append(o) }
        }
        for status in ParkingStatus.allCases where status != .tfl {
            if let o = streetOverlays[status] { order.append(o) }
        }
        if let o = redRouteOverlay { order.append(o) }
        for status in [.tfl, .reserved, .unknown, .permit, .ctrl, .free] as [ParkingStatus] { if let o = bayOverlays[status] { order.append(o) } }
        if let o = cczOverlay { order.append(o) }
        if let o = selectionOverlay { order.append(o) }
        order += routeLines as [MKOverlay]
        guard !order.elementsEqual(mapView.overlays(in: .aboveRoads), by: { $0 === $1 }) else { return }
        for (i, o) in order.enumerated() { mapView.insertOverlay(o, at: i, level: .aboveRoads) }
    }

    // MARK: Zoom-dependent widths, updated in place (never rebuilding the overlay)

    func updateLineWidths(_ mapView: MKMapView) {
        let zoom = currentZoom
        for (_, overlay) in zoneOverlays {
            guard let r = mapView.renderer(for: overlay) as? MKMultiPolygonRenderer else { continue }
            paint(r, for: overlay, in: mapView)
            r.lineWidth = bayOverlays.isEmpty ? ParkingMapView.Style.zoneLineWidth(atZoom: zoom) : 1
        }
        for (_, overlay) in streetOverlays {
            guard let r = mapView.renderer(for: overlay) as? MKMultiPolylineRenderer else { continue }
            r.lineWidth = ParkingMapView.Style.streetLineWidth(atZoom: zoom)
        }
        for (status, overlay) in bayOverlays {
            (mapView.renderer(for: overlay) as? MKMultiPolylineRenderer)?.lineWidth = ParkingMapView.Style.bayLineWidth(atZoom: zoom, status)
        }
        if let overlay = redRouteOverlay, let r = mapView.renderer(for: overlay) as? MKMultiPolylineRenderer {
            r.lineWidth = ParkingMapView.Style.streetLineWidth(atZoom: zoom)
        }
        if let overlay = cczOverlay, let r = mapView.renderer(for: overlay) as? MKMultiPolygonRenderer {
            r.lineWidth = ParkingMapView.Style.cczLineWidth(atZoom: zoom)
        }
        if let overlay = selectionOverlay, let r = mapView.renderer(for: overlay) {
            let w = ParkingMapView.Style.selectionLineWidth(atZoom: zoom)
            if let r = r as? MKMultiPolygonRenderer { r.lineWidth = w }
            if let r = r as? MKMultiPolylineRenderer { r.lineWidth = w }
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
        paint(r, for: overlay, in: mapView)
        return r
    }

    private func makeRenderer(for overlay: MKOverlay) -> MKOverlayRenderer {
        switch overlay {
        case let o as RouteLine: return o.renderer()
        case let o as ZoneStatusOverlay:
            let r = MKMultiPolygonRenderer(multiPolygon: o)
            r.lineWidth = 1
            return r
        case let o as BoroughOutlineOverlay:
            let r = MKMultiPolygonRenderer(multiPolygon: o)
            r.lineWidth = 1.5
            r.lineDashPattern = [3, 2]
            return r
        case let o as CongestionZoneOverlay:
            let r = MKMultiPolygonRenderer(multiPolygon: o)
            r.lineWidth = 2
            r.lineDashPattern = [8, 5]
            r.lineCap = .butt   // round ends would fill the gaps
            r.lineJoin = .round
            return r
        case let o as BayStatusOverlay:
            let r = MKMultiPolylineRenderer(multiPolyline: o)
            r.lineWidth = ParkingMapView.Style.bayLineWidth(atZoom: currentZoom, o.status)
            r.lineCap = .butt   // round ends would join neighbouring bays
            r.lineJoin = .round
            return r
        case let o as StreetStatusOverlay:
            let r = MKMultiPolylineRenderer(multiPolyline: o)
            r.lineWidth = 3
            r.lineCap = .round
            r.lineJoin = .round
            return r
        case let o as SelectionOverlay:
            switch o.shape {
            case .zone(let p):
                let r = MKMultiPolygonRenderer(multiPolygon: p)
                r.lineWidth = 3
                return r
            case .street(let p):
                let r = MKMultiPolylineRenderer(multiPolyline: p)
                r.lineWidth = 3
                r.lineCap = .round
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
            r.fillColor = fill?.resolvedColor(with: mapView.traitCollection).withAlphaComponent(fillAlpha)
            r.strokeColor = stroke.resolvedColor(with: mapView.traitCollection).withAlphaComponent(strokeAlpha)
        }
        switch overlay {
        case let o as ZoneStatusOverlay:
            // Among single bays, a bold zone edge would look like one of them.
            set(fill: o.status.uiColor, ParkingMapView.Style.zoneFillAlpha(atZoom: currentZoom),
                stroke: o.status.uiColor, bayOverlays.isEmpty ? 0.6 : 0.3)
        case is BoroughOutlineOverlay: set(fill: ParkingStatus.unknown.uiColor, 0.06, stroke: ParkingStatus.unknown.uiColor, 0.9)
        case is CongestionZoneOverlay: set(stroke: .congestion, 0.9)
        case let o as BayStatusOverlay: set(stroke: o.status.uiColor, o.status == .tfl ? 0.7 : 1)
        case let o as StreetStatusOverlay: set(stroke: o.isRedRoute ? ParkingStatus.tfl.uiColor : o.status.uiColor, 0.85)
        case is SelectionOverlay: set(stroke: .label)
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
        static func selectionLineWidth(atZoom zoom: Double) -> CGFloat {
            streetLineWidth(atZoom: zoom) * 0.55 + 1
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

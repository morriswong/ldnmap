import CoreLocation
import MapKit
import SwiftUI

/// The parking map: zones and streets tinted by status, the Congestion Charge zone outlined, zone
/// letters at middle zooms, and taps that select a street or zone (see MapGeometry for the pure
/// hit-testing this uses). Built around MKMapView directly (not SwiftUI's Map) so a dense borough
/// can be drawn as a handful of grouped overlays instead of one per street — see ParkingOverlays.
struct ParkingMapView: UIViewRepresentable {
    let model: AppModel
    let navigator: Navigator
    let fuel: FuelModel
    let parked: ParkedModel

    /// How far a finger's tap can land from a street and still select it, in screen points.
    static let tapToleranceScreenPoints = 22.0

    func makeUIView(context: Context) -> MKMapView {
        let mapView = MKMapView()
        mapView.delegate = context.coordinator
        // A muted style with points of interest off, so the parking colours read clearly over it
        // in both light and dark, the way app.js keeps its own symbols minimal under the layer.
        mapView.preferredConfiguration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        mapView.pointOfInterestFilter = .excludingAll
        mapView.showsCompass = true
        // Keeps Apple's logo and Legal link, which must stay readable, above the dock.
        mapView.layoutMargins = UIEdgeInsets(top: 0, left: 8, bottom: 128, right: 8)
        // Never triggers the permission prompt: CLLocationManager().authorizationStatus only
        // reads the current status, and the dot only turns on when it's already granted.
        let status = CLLocationManager().authorizationStatus
        mapView.showsUserLocation = status == .authorizedWhenInUse || status == .authorizedAlways

        let region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 51.5074, longitude: -0.1278),
                                         span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05))
        mapView.setRegion(region, animated: false)
        #if DEBUG
        // QA-only: UI_PREVIEW_SPAN, in degrees, opens the map further out or in.
        if let span = ProcessInfo.processInfo.environment["UI_PREVIEW_SPAN"].flatMap(Double.init) {
            mapView.setRegion(MKCoordinateRegion(center: region.center, span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span)), animated: false)
        }
        #endif
        context.coordinator.currentZoom = MapGeometry.zoomLevel(span: region.span, viewWidthPoints: 390)

        mapView.register(ZoneLabelAnnotationView.self, forAnnotationViewWithReuseIdentifier: ZoneLabelAnnotationView.reuseID)
        mapView.register(FuelAnnotationView.self, forAnnotationViewWithReuseIdentifier: FuelAnnotationView.reuseID)

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.delegate = context.coordinator
        mapView.addGestureRecognizer(tap)
        let press = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePress(_:)))
        press.delegate = context.coordinator
        mapView.addGestureRecognizer(press)
        tap.require(toFail: press)
        // Dragging or zooming by hand lets go of the car while driving.
        for g in [UIPanGestureRecognizer(), UIPinchGestureRecognizer()] {
            g.addTarget(context.coordinator, action: #selector(Coordinator.handleDrag(_:)))
            g.delegate = context.coordinator
            mapView.addGestureRecognizer(g)
        }
        let coordinator = context.coordinator
        mapView.registerForTraitChanges([UITraitUserInterfaceStyle.self]) { [weak coordinator] (map: MKMapView, _: UITraitCollection) in
            coordinator?.repaint(map)
        }

        return mapView
    }

    func updateUIView(_ mapView: MKMapView, context: Context) {
        // Reading the model's properties here (not just inside the coordinator) is what makes
        // SwiftUI's observation call this again when any of them change.
        let zones = model.zones
        let bays = model.bays
        let streets = bays.isEmpty ? model.streets : model.streets.filter { !BayStore.hidesZoneColour($0) }
        let statuses = model.statuses
        let congestionZone = model.congestionZone
        let showsParking = model.showsParking && !fuel.isOn
        let showsCongestion = model.showsCongestion
        let selection = model.selection
        let cameraTarget = model.cameraTarget

        context.coordinator.apply(zones: zones, streets: streets, bays: bays, statuses: statuses,
                                   congestionZone: congestionZone, showsParking: showsParking,
                                   showsCongestion: showsCongestion, selection: selection, to: mapView)

        context.coordinator.fuelLayer.apply(stations: fuel.isOn && !navigator.isDriving ? fuel.stations : [], typical: fuel.prices?.typical,
                                            selectedID: fuel.selectedID, to: mapView)
        context.coordinator.syncFuelTransition(isOn: fuel.isOn, mapView: mapView)

        context.coordinator.applyNavigation(to: mapView)
        context.coordinator.applyCar(parked.coordinate, to: mapView)

        let status = CLLocationManager().authorizationStatus
        mapView.showsUserLocation = status == .authorizedWhenInUse || status == .authorizedAlways

        if let target = cameraTarget {
            // Come in to street level when further out; otherwise keep the zoom.
            if mapView.region.span.longitudeDelta >= AppModel.streetSpan {
                let span = MKCoordinateSpan(latitudeDelta: AppModel.streetSpan * 0.4, longitudeDelta: AppModel.streetSpan * 0.4)
                mapView.setRegion(MKCoordinateRegion(center: target, span: span), animated: true)
            } else {
                mapView.setCenter(target, animated: true)
            }
            // Mutating the model here, inside updateUIView, isn't allowed — defer it a tick.
            DispatchQueue.main.async { model.cameraTarget = nil }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(model: model, navigator: navigator, fuel: fuel) }

    // MARK: - Zoom-dependent styling (mirrors app.js's Mapbox GL `interpolate` stops)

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

    // MARK: - Coordinator

    @MainActor final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        let model: AppModel
        let navigator: Navigator?
        let fuel: FuelModel?
        let fuelLayer = FuelLayer()
        private var routeLines: [RouteLine] = []
        private var drawnRoutes: [UUID] = []
        private var pin: DestinationPin?
        private var cameraFix: DriveFix?
        private var wasDriving = false
        private var wasFuelOn = false
        var currentZoom: Double = 12

        private var zoneOverlays: [ParkingStatus: ZoneStatusOverlay] = [:]
        private var zoneSignatures: [ParkingStatus: Int] = [:]
        private var outlineOverlay: BoroughOutlineOverlay?
        private var outlineSignature: Int?
        private var streetOverlays: [ParkingStatus: StreetStatusOverlay] = [:]
        private var streetSignatures: [ParkingStatus: Int] = [:]
        private var bayOverlays: [ParkingStatus: BayStatusOverlay] = [:]
        private var baySignatures: [ParkingStatus: Int] = [:]
        private var redRouteOverlay: StreetStatusOverlay?
        private var redRouteSignature: Int?
        private var cczOverlay: CongestionZoneOverlay?
        private var cczSignature: Int?
        private var selectionOverlay: SelectionOverlay?
        private var drawnSelection: MapSelection?
        private var labelAnnotations: [ZoneLabelAnnotation] = []

        init(model: AppModel, navigator: Navigator? = nil, fuel: FuelModel? = nil) { self.model = model; self.navigator = navigator; self.fuel = fuel }

        // MARK: Fuel mode

        /// Streets aren't loaded while fuel mode hides them (see `mapView(_:regionDidChangeAnimated:)`
        /// below); switching back to parking needs a fresh fetch for wherever the map ended up, not
        /// `model.reloadStreets()`'s stale `lastBox` from before fuel mode started.
        func syncFuelTransition(isOn: Bool, mapView: MKMapView) {
            if wasFuelOn, !isOn {
                let box = GeoBox(mapView.region)
                Task { await model.mapMoved(to: box) }
            }
            wasFuelOn = isOn
        }

        // MARK: Directions

        func applyNavigation(to mapView: MKMapView) {
            guard let navigator else { return }
            applyPin(navigator.place?.coordinate, to: mapView)
            applyRoutes(navigator, to: mapView)
            let isDriving = navigator.isDriving
            if isDriving, navigator.isFollowing, let fix = navigator.fix, fix != cameraFix {
                cameraFix = fix
                // Look ahead of the car, so it sits below the middle of the screen.
                let ahead = fix.coordinate.moved(120, towards: navigator.bearing)
                mapView.setCamera(MKMapCamera(lookingAtCenter: ahead, fromDistance: 700, pitch: 45, heading: navigator.bearing),
                                  animated: mapView.window != nil)
            }
            if !navigator.isFollowing { cameraFix = nil }     // so Re-centre moves straight away
            if wasDriving, !isDriving {
                cameraFix = nil
                mapView.setCamera(MKMapCamera(lookingAtCenter: mapView.centerCoordinate, fromDistance: 1500, pitch: 0, heading: 0),
                                  animated: mapView.window != nil)
            }
            wasDriving = isDriving
        }

        private var carPin: ParkedCarPin?
        func applyCar(_ c: CLLocationCoordinate2D?, to mapView: MKMapView) {
            if carPin?.coordinate.latitude == c?.latitude, carPin?.coordinate.longitude == c?.longitude { return }
            if let carPin { mapView.removeAnnotation(carPin) }
            carPin = c.map { let pin = ParkedCarPin(); pin.coordinate = $0; pin.title = "My car"; return pin }
            if let carPin { mapView.addAnnotation(carPin) }
        }

        private func applyPin(_ c: CLLocationCoordinate2D?, to mapView: MKMapView) {
            if let pin, let c, pin.coordinate.latitude == c.latitude, pin.coordinate.longitude == c.longitude { return }
            if let pin { mapView.removeAnnotation(pin) }
            pin = nil
            guard let c else { return }
            let new = DestinationPin()
            new.coordinate = c
            mapView.addAnnotation(new)
            pin = new
            // The sheet covers the lower half: bring a pin from there up into view.
            let at = mapView.convert(c, toPointTo: mapView), size = mapView.bounds.size
            if at.y > size.height * 0.45 {
                let centre = CGPoint(x: size.width / 2, y: size.height / 2 + at.y - size.height * 0.3)
                mapView.setCenter(mapView.convert(centre, toCoordinateFrom: mapView), animated: mapView.window != nil)
            }
        }

        private func applyRoutes(_ navigator: Navigator, to mapView: MKMapView) {
            let shown = navigator.routes.map(\.id) + [navigator.selectedID].compactMap { $0 }
            guard shown != drawnRoutes else { return }
            let isNew = Set(shown) != Set(drawnRoutes)
            drawnRoutes = shown
            let old = routeLines
            routeLines = navigator.routes.filter { $0.id != navigator.selectedID }.map { .make($0.coordinates, .alternate) }
            if let on = navigator.selected { routeLines += [.make(on.coordinates, .casing), .make(on.coordinates, .line)] }
            mapView.addOverlays(routeLines, level: .aboveRoads)
            mapView.removeOverlays(old)
            reorderOverlays(mapView)
            if isNew, navigator.phase == .routes, let first = routeLines.first {
                let all = routeLines.dropFirst().reduce(first.boundingMapRect) { $0.union($1.boundingMapRect) }
                mapView.setVisibleMapRect(all, edgePadding: UIEdgeInsets(top: 90, left: 40, bottom: mapView.bounds.height * 0.48, right: 40),
                                          animated: mapView.window != nil)
            }
        }

        @objc func handlePress(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began, let mapView = gesture.view as? MKMapView, navigator?.isDriving == false else { return }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            pressed(at: mapView.convert(gesture.location(in: mapView), toCoordinateFrom: mapView))
        }

        func pressed(at c: CLLocationCoordinate2D) {
            guard let navigator, !navigator.isDriving else { return }
            Task { await navigator.pick(c) }
            model.selection = nil
            fuel?.selectedID = nil
        }

        @objc func handleDrag(_ gesture: UIGestureRecognizer) {
            if gesture.state == .began, navigator?.phase == .driving { navigator?.isFollowing = false }
        }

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
        private func reorderOverlays(_ mapView: MKMapView) {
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

        private func updateLineWidths(_ mapView: MKMapView) {
            let zoom = currentZoom
            for (_, overlay) in zoneOverlays {
                guard let r = mapView.renderer(for: overlay) as? MKMultiPolygonRenderer else { continue }
                paint(r, for: overlay, in: mapView)
                r.lineWidth = bayOverlays.isEmpty ? Style.zoneLineWidth(atZoom: zoom) : 1
            }
            for (_, overlay) in streetOverlays {
                guard let r = mapView.renderer(for: overlay) as? MKMultiPolylineRenderer else { continue }
                r.lineWidth = Style.streetLineWidth(atZoom: zoom)
            }
            for (status, overlay) in bayOverlays {
                (mapView.renderer(for: overlay) as? MKMultiPolylineRenderer)?.lineWidth = Style.bayLineWidth(atZoom: zoom, status)
            }
            if let overlay = redRouteOverlay, let r = mapView.renderer(for: overlay) as? MKMultiPolylineRenderer {
                r.lineWidth = Style.streetLineWidth(atZoom: zoom)
            }
            if let overlay = cczOverlay, let r = mapView.renderer(for: overlay) as? MKMultiPolygonRenderer {
                r.lineWidth = Style.cczLineWidth(atZoom: zoom)
            }
            if let overlay = selectionOverlay, let r = mapView.renderer(for: overlay) {
                let w = Style.selectionLineWidth(atZoom: zoom)
                if let r = r as? MKMultiPolygonRenderer { r.lineWidth = w }
                if let r = r as? MKMultiPolylineRenderer { r.lineWidth = w }
            }
        }

        // MARK: Zone letters, at middle zooms only, thinned so they don't crowd

        private func updateLabels(_ mapView: MKMapView, zones: [ZoneFeature], statuses: [String: ParkingStatus]) {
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

        // MARK: Taps

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, let mapView = gesture.view as? MKMapView else { return }
            tapped(at: mapView.convert(gesture.location(in: mapView), toCoordinateFrom: mapView), in: mapView)
        }

        func tapped(at coordinate: CLLocationCoordinate2D, in mapView: MKMapView) {
            // With routes up or a drive on, a stray tap mustn't throw them away.
            if let navigator, navigator.isDriving || navigator.phase == .routes { return }
            navigator?.closePlace()

            if fuel?.isOn == true {
                // Fuel mode has its own tap target (a tag or dot): never a parking street/zone/bay,
                // never a zoom-into-zone. A tap that lands on nothing clears the selection.
                let mapPointsPerScreenPoint = mapView.visibleMapRect.size.width / Double(mapView.bounds.width)
                let tolerance = ParkingMapView.tapToleranceScreenPoints * mapPointsPerScreenPoint
                fuel?.selectedID = fuelLayer.nearestStation(to: coordinate, toleranceMapPoints: tolerance)
                return
            }

            let zone = MapGeometry.zone(containing: coordinate, in: model.zones)

            // The same test the model uses to load streets, so whatever shows streets can be tapped.
            if mapView.region.span.longitudeDelta >= AppModel.streetSpan {
                // Below street level the site only zooms in on a zone, never selects it.
                if zone != nil {
                    let span = MKCoordinateSpan(latitudeDelta: AppModel.streetSpan * 0.6, longitudeDelta: AppModel.streetSpan * 0.6)
                    mapView.setRegion(MKCoordinateRegion(center: coordinate, span: span), animated: mapView.window != nil)
                }
                return
            }

            let mapPointsPerScreenPoint = mapView.visibleMapRect.size.width / Double(mapView.bounds.width)
            let tolerance = ParkingMapView.tapToleranceScreenPoints * mapPointsPerScreenPoint
            if let bay = MapGeometry.nearestBay(in: model.bays, near: coordinate, toleranceMapPoints: tolerance) {
                model.selection = .bay(bay)
            } else if let (street, at) = MapGeometry.nearestStreet(in: model.streets, near: coordinate, toleranceMapPoints: tolerance) {
                model.selection = .street(street, at: at)
            } else if let zone {
                model.selection = .zone(zone)
            } else {
                model.selection = nil
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                                shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        // MARK: MKMapViewDelegate

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            currentZoom = MapGeometry.zoomLevel(span: mapView.region.span, viewWidthPoints: Double(mapView.bounds.width))
            let fuelOn = fuel?.isOn == true
            let showsParking = model.showsParking && !fuelOn
            updateLineWidths(mapView)
            updateLabels(mapView, zones: showsParking ? model.zones : [], statuses: model.statuses)
            if fuelOn, let fuel {
                // Re-thin for the new zoom/pan live, the way updateLabels re-thins zone letters —
                // updateUIView only runs on a SwiftUI-observed change, not on every pan tick.
                fuelLayer.apply(stations: navigator?.isDriving == true ? [] : fuel.stations,
                                 typical: fuel.prices?.typical, selectedID: fuel.selectedID, to: mapView)
            }
            let box = GeoBox(mapView.region)
            Task {
                fuel?.mapMoved(to: box)
                // Never load street tiles while fuel mode hides them; syncFuelTransition catches up
                // on the live box once parking comes back.
                if !fuelOn { await model.mapMoved(to: box) }
            }
        }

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
                r.lineWidth = Style.bayLineWidth(atZoom: currentZoom, o.status)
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
                set(fill: o.status.uiColor, Style.zoneFillAlpha(atZoom: currentZoom),
                    stroke: o.status.uiColor, bayOverlays.isEmpty ? 0.6 : 0.3)
            case is BoroughOutlineOverlay: set(fill: ParkingStatus.unknown.uiColor, 0.06, stroke: ParkingStatus.unknown.uiColor, 0.9)
            case is CongestionZoneOverlay: set(stroke: .congestion, 0.9)
            case let o as BayStatusOverlay: set(stroke: o.status.uiColor, o.status == .tfl ? 0.7 : 1)
            case let o as StreetStatusOverlay: set(stroke: o.isRedRoute ? ParkingStatus.tfl.uiColor : o.status.uiColor, 0.85)
            case is SelectionOverlay: set(stroke: .label)
            default: break   // the route is the same yellow in both
            }
        }

        func repaint(_ mapView: MKMapView) {
            for overlay in mapView.overlays {
                guard let r = mapView.renderer(for: overlay) else { continue }
                paint(r, for: overlay, in: mapView)
                r.setNeedsDisplay()
            }
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if annotation is ParkedCarPin {
                let view = MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: nil)
                view.markerTintColor = .brandYellow
                view.glyphTintColor = .black
                view.glyphImage = UIImage(systemName: "car.fill")
                view.displayPriority = .required
                view.isEnabled = false
                return view
            }
            if annotation is DestinationPin {
                let view = MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: nil)
                view.markerTintColor = .black
                view.glyphTintColor = .brandYellow
                view.displayPriority = .required
                view.isEnabled = false
                return view
            }
            if let label = annotation as? ZoneLabelAnnotation {
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: ZoneLabelAnnotationView.reuseID, for: label)
                (view as? ZoneLabelAnnotationView)?.configure(with: label)
                return view
            }
            guard let fuelAnnotation = annotation as? FuelAnnotation else { return nil }
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: FuelAnnotationView.reuseID, for: fuelAnnotation)
            if let view = view as? FuelAnnotationView {
                view.configure(with: fuelAnnotation)
                view.onActivate = { [weak fuel] in fuel?.selectedID = fuelAnnotation.station.id }
            }
            return view
        }
    }
}

// MARK: - The parked car

final class ParkedCarPin: MKPointAnnotation {}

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

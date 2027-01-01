import CoreLocation
import MapKit
import SwiftUI

/// The parking map: streets coloured by status with signs on them, or zones and their letters from further out, the
/// Congestion Charge zone outlined, and taps that select a street or zone (see MapGeometry for the pure
/// hit-testing this uses). Built around MKMapView directly (not SwiftUI's Map) so a dense borough
/// can be drawn as a handful of grouped overlays instead of one per street.
///
/// The Coordinator's work is split across files by job: MapOverlays (zones/streets/bays/CCZ/zone
/// letters and how they're drawn), MapPins (the car and the picked place), MapTaps (picking
/// something by touch), MapDriving (following a route) and MapCamera (moving the camera to keep
/// what matters clear of the sheet). This file is just the setup and the two points everything
/// else hangs off: `updateUIView`, called on every SwiftUI-observed change, and
/// `regionDidChangeAnimated`, called on every pan or zoom.
struct ParkingMapView: UIViewRepresentable {
    let model: AppModel
    let navigator: Navigator
    let fuel: FuelModel
    let parked: ParkedModel
    let look: StreetLook
    let isSatellite: Bool

    /// How far a finger's tap can land from a street and still select it, in screen points.
    static let tapToleranceScreenPoints = 22.0

    /// Roughly how much a turn banner covers at the top while driving (`TurnBanner`), so the
    /// compass — which only shows once the map's turned away from north — has room below it.
    static let turnBannerHeight: CGFloat = 120
    /// Room for the map buttons (top right, hidden while driving; see MapControls), so the
    /// compass never lands under them.
    static let mapButtonsClearance: CGFloat = 160

    func makeUIView(context: Context) -> MKMapView {
        // The size it's about to be given, so it can open in the right place rather than move there.
        let screen = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.screen.bounds
        let mapView = MKMapView(frame: screen ?? CGRect(x: 0, y: 0, width: 393, height: 852))
        mapView.delegate = context.coordinator
        mapView.showsCompass = true
        // We work the margins out ourselves (see `layoutMargins(isDriving:safeArea:)`), in
        // absolute screen terms, rather than let UIKit fold the safe area in on top of them.
        mapView.insetsLayoutMarginsFromSafeArea = false
        mapView.layoutMargins = Self.layoutMargins(isDriving: false, safeArea: mapView.safeAreaInsets)
        // Never triggers the permission prompt: CLLocationManager().authorizationStatus only
        // reads the current status, and the dot only turns on when it's already granted.
        let status = CLLocationManager().authorizationStatus
        mapView.showsUserLocation = status == .authorizedWhenInUse || status == .authorizedAlways

        let region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 51.5074, longitude: -0.1278),
                                         span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05))
        mapView.setRegion(region, animated: false)
        // Where you were a moment ago is nearly always where you are: open there, not in the middle of London.
        if let here = LocationPermission.lastKnown(to: CLLocationManager()) { context.coordinator.moveCamera(to: here, mapView: mapView) }
        context.coordinator.currentZoom = MapGeometry.zoomLevel(span: mapView.region.span, viewWidthPoints: Double(mapView.bounds.width))

        mapView.register(ZoneLabelAnnotationView.self, forAnnotationViewWithReuseIdentifier: ZoneLabelAnnotationView.reuseID)
        mapView.register(StreetSignView.self, forAnnotationViewWithReuseIdentifier: StreetSignView.reuseID)
        mapView.register(FuelAnnotationView.self, forAnnotationViewWithReuseIdentifier: FuelAnnotationView.reuseID)

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.delegate = context.coordinator
        mapView.addGestureRecognizer(tap)
        let press = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePress(_:)))
        press.delegate = context.coordinator
        mapView.addGestureRecognizer(press)
        tap.require(toFail: press)
        // Dragging, zooming or turning the map by hand lets go of the car while driving.
        for g in [UIPanGestureRecognizer(), UIPinchGestureRecognizer(), UIRotationGestureRecognizer()] as [UIGestureRecognizer] {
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
        let streets = model.streets
        let statuses = model.statuses
        let congestionZone = model.congestionZone
        let isDriving = navigator.isDriving
        let isGuiding = navigator.isGuiding     // then only the route is on the map
        let showsParking = model.showsParking && !fuel.isOn && !isGuiding
        let showsCongestion = model.showsCongestion && !isGuiding
        let ulez = model.showsULEZ && !isGuiding ? ULEZZone.shared.polygons : []
        // Between bays, the street's outline would only cover the road markings.
        let selection = isGuiding || look.isBetweenBays ? nil : model.selection
        let cameraTarget = model.cameraTarget
        let isLooking = look.isOpen

        context.coordinator.applyStyle(isSatellite: isSatellite, to: mapView)
        mapView.layoutMargins = isLooking ? Self.lookMargins(height: mapView.bounds.height, safeArea: mapView.safeAreaInsets)
            : Self.layoutMargins(isDriving: isDriving, routes: navigator.phase == .routes ? navigator.routes.count : 0, safeArea: mapView.safeAreaInsets)
        mapView.showsBuildings = !isGuiding

        context.coordinator.apply(zones: zones, streets: streets, bays: bays, statuses: statuses,
                                   congestionZone: congestionZone, ulez: ulez, showsParking: showsParking,
                                   showsCongestion: showsCongestion, selection: selection, to: mapView)

        context.coordinator.fuelLayer.apply(stations: fuel.isOn && !isDriving && !isGuiding ? fuel.stations : [], typical: fuel.prices?.typical,
                                            selectedID: fuel.selectedID, to: mapView)
        context.coordinator.syncFuelTransition(isOn: fuel.isOn, mapView: mapView)

        context.coordinator.applyNavigation(to: mapView)
        context.coordinator.applyCar(isGuiding ? nil : parked.coordinate, to: mapView)

        let status = CLLocationManager().authorizationStatus
        mapView.showsUserLocation = status == .authorizedWhenInUse || status == .authorizedAlways

        if let target = cameraTarget {
            context.coordinator.go(to: target, width: model.cameraWidth, mapView: mapView)
            // Mutating the model here, inside updateUIView, isn't allowed — defer it a tick.
            DispatchQueue.main.async { model.cameraTarget = nil; model.cameraWidth = nil }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(model: model, navigator: navigator, fuel: fuel, look: look) }

    /// In absolute screen terms (the view's `insetsLayoutMarginsFromSafeArea` is off, so this is
    /// the whole story): enough at the bottom for the logo and legal link to clear the sheet at
    /// rest, and enough at the top for the compass to clear the map buttons, or, while driving,
    /// the turn banner.
    /// With `routes` to choose from, all of them have to show between the buttons and their sheet.
    static func layoutMargins(isDriving: Bool, routes: Int = 0, safeArea: UIEdgeInsets) -> UIEdgeInsets {
        if routes > 0 { return UIEdgeInsets(top: safeArea.top + 24, left: 24, bottom: SheetHeight.routePoints(routes) + 34, right: 76) }
        return UIEdgeInsets(top: safeArea.top + (isDriving ? turnBannerHeight + 12 : mapButtonsClearance),
                     left: max(8, safeArea.left), bottom: safeArea.bottom + (isDriving ? SheetHeight.drivePoints : SheetHeight.peekPoints) + 8,
                     right: max(8, safeArea.right))
    }

    /// The map left under a street photo.
    static func lookMargins(height: CGFloat, safeArea: UIEdgeInsets) -> UIEdgeInsets {
        UIEdgeInsets(top: height * StreetLook.photoShare + 8, left: max(8, safeArea.left), bottom: safeArea.bottom + 8, right: max(8, safeArea.right))
    }

    // MARK: - Coordinator

    @MainActor final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        let model: AppModel
        let navigator: Navigator?
        let fuel: FuelModel?
        let look: StreetLook?
        let fuelLayer = FuelLayer()
        var currentZoom: Double = 12
        private var wasFuelOn = false
        /// Fuel mode: the map to go back to for parking, and since when it has been waiting for stations to show.
        private var parkingView: MKMapRect?
        private var waitsForStations: Date?
        /// Where `show` is taking the map, until it gets there. What's on screen is somewhere on the way.
        var headingFor: MKMapRect?
        private var checkedAt: CFTimeInterval = 0
        var isSatellite: Bool?     // Owned by MapOverlays: nil until a style is set

        // Owned by MapDriving.
        var routeLines: [RouteLine] = []
        var drawnRoutes: [UUID] = [], drawnTags: [UUID] = []
        var cameraFix: DriveFix?
        var wasDriving = false
        // Owned by MapTaps: a tap that may turn out to be the first half of a double-tap.
        var pendingTap: Task<Void, Never>?
        // Owned by MapPins.
        var pin: DestinationPin?
        var carPin: ParkedCarPin?
        // Owned by MapOverlays: one overlay (and the ids that went into it) per status, so a dense
        // borough never means thousands of MKOverlay objects, plus the zone letters.
        var zoneOverlays: [ParkingStatus: ZoneStatusOverlay] = [:]
        var zoneSignatures: [ParkingStatus: Int] = [:]
        var zoneShapes: [Int: [MKPolygon]] = [:]     // by zone id
        var drawnFrom: DrawnFrom?
        var outlineOverlay: BoroughOutlineOverlay?
        var outlineSignature: Int?
        var streetOverlays: [ParkingStatus: StreetStatusOverlay] = [:]
        var streetSignatures: [ParkingStatus: Int] = [:]
        var bayOverlays: [ParkingStatus: BayStatusOverlay] = [:]
        var baySignatures: [ParkingStatus: Int] = [:]
        var redRouteOverlay: StreetStatusOverlay?
        var redRouteSignature: Int?
        var outsideOverlay: OutsideStreetsOverlay?
        var outsideSignature: Int?
        var cczOverlay: CongestionZoneOverlay?
        var cczSignature: Int?
        var ulezOverlay: ULEZOverlay?
        var showsULEZ = false
        var streetEdge: EdgeOverlay?
        var streetEdgeSignature: Int?
        var bayEdge: EdgeOverlay?
        var bayEdgeSignature: Int?
        var selectionOverlays: [SelectionOverlay] = []
        var drawnSelection: MapSelection?
        var drawnSelectionSignature: Int?
        var labelAnnotations: [ZoneLabelAnnotation] = []
        // Owned by StreetSigns.
        var signs: [StreetSign] = []
        var signSpots: [String: StreetSigns.Spot?] = [:]     // by street id; nil where there's no line to put one on
        var signsDrawnAt: MKMapRect?

        init(model: AppModel, navigator: Navigator? = nil, fuel: FuelModel? = nil, look: StreetLook? = nil) {
            self.model = model; self.navigator = navigator; self.fuel = fuel; self.look = look
        }

        // MARK: Fuel mode

        /// Streets aren't loaded while fuel mode hides them (see `regionDidChangeAnimated` below);
        /// switching back to parking needs a fresh fetch for wherever the map ended up, not
        /// `model.reloadStreets()`'s stale `lastBox` from before fuel mode started.
        ///
        /// Stations are much further apart than streets, so the fuel map opens pulled back to the nearest few, once
        /// there are prices, and parking gets the map back as it was.
        func syncFuelTransition(isOn: Bool, mapView: MKMapView) {
            defer { wasFuelOn = isOn }
            if isOn {
                if !wasFuelOn { parkingView = headingFor ?? mapView.screenRect(); waitsForStations = .now }
                // With somewhere to go, `go` does it.
                guard let since = waitsForStations, model.cameraTarget == nil, let fuel, !fuel.stations.isEmpty else { return }
                waitsForStations = nil
                if let touched = model.mapTouchedAt, touched > since { return }     // being looked at by hand
                if let full = stationsView(mapView) { show(full, on: mapView) }
            } else if wasFuelOn {
                let back = parkingView, now = mapView.screenRect()
                parkingView = nil; waitsForStations = nil
                if let back, model.cameraTarget == nil, !isBusy, abs(back.width - now.width) + abs(back.midX - now.midX) + abs(back.midY - now.midY) > now.width * 0.01 {
                    show(back, on: mapView)     // its streets load as it gets there
                } else {
                    let box = GeoBox(mapView.region), width = MapGeometry.width(of: mapView)
                    Task { await model.mapMoved(to: box, width: width) }
                }
            }
        }

        /// Worked out from the parking map, as the map itself may still be moving.
        private func stationsView(_ mapView: MKMapView) -> MKMapRect? {
            guard !isBusy, let fuel, let parkingView else { return nil }
            return Self.rect(showing: fuel.stations.map(\.coordinate), from: parkingView, size: mapView.bounds.size, top: mapView.safeAreaInsets.top)
        }

        /// Directions and street view have the map to themselves.
        private var isBusy: Bool { navigator?.isGuiding == true || navigator?.isDriving == true || look?.isOpen == true }

        /// `model.cameraTarget`. On the fuel map that's the place with the stations near it, and then the place is what
        /// parking comes back to.
        func go(to target: CLLocationCoordinate2D, width: Double?, mapView: MKMapView) {
            guard fuel?.isOn == true, !isBusy, width == nil, let before = parkingView else { return moveCamera(to: target, mapView: mapView, width: width) }
            let degrees = before.width / MKMapSize.world.width * 360
            let there = Self.rect(showing: target, from: before, span: mapView.region.span, size: mapView.bounds.size,
                                  width: degrees < AppModel.streetSpan ? degrees : AppModel.streetSpan * 0.4)
            parkingView = there
            if fuel?.stations.isEmpty == false { waitsForStations = nil }
            show(stationsView(mapView) ?? there, on: mapView)
        }

        // MARK: MKMapViewDelegate — every pan or zoom

        /// Called for every frame of a move. Now and then is enough to load streets before they're in view.
        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
            let now = CACurrentMediaTime()
            guard fuel?.isOn != true, now - checkedAt > 0.15 else { return }
            checkedAt = now
            let box = GeoBox(mapView.region), width = MapGeometry.width(of: mapView)
            Task { await model.mapMoved(to: box, width: width, isMoving: true) }
        }

        func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) { look?.mapMoves() }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            headingFor = nil
            currentZoom = MapGeometry.zoomLevel(span: mapView.region.span, viewWidthPoints: Double(mapView.bounds.width))
            let fuelOn = fuel?.isOn == true
            let isGuiding = navigator?.isGuiding == true
            let showsParking = model.showsParking && !fuelOn && !isGuiding
            updateLineWidths(mapView)
            updateLabels(mapView, zones: showsParking ? model.zones : [], statuses: model.statuses)
            if fuelOn, let fuel {
                // Re-thin for the new zoom/pan live, the way updateLabels re-thins zone letters —
                // updateUIView only runs on a SwiftUI-observed change, not on every pan tick.
                fuelLayer.apply(stations: isGuiding || navigator?.isDriving == true ? [] : fuel.stations,
                                 typical: fuel.prices?.typical, selectedID: fuel.selectedID, to: mapView)
            }
            let box = GeoBox(mapView.region), width = MapGeometry.width(of: mapView)
            let at = mapView.convert(CGPoint(x: mapView.bounds.midX, y: mapView.bounds.height * spotHeight), toCoordinateFrom: mapView)
            let focus = isGuiding || navigator?.isDriving == true ? model.focus : .init(latitude: at.latitude, longitude: at.longitude, width: width)
            let seen = mapView.screenBox(downTo: 1 - SheetHeight.halfFraction)
            let turn = look?.turn ?? 0, heading = mapView.camera.heading
            Task {
                if model.focus != focus { model.focus = focus }
                // The list shows with the sheet half way up, so it's of what's above that.
                fuel?.mapMoved(to: seen)
                // Never load street tiles while fuel mode hides them; syncFuelTransition catches up
                // on the live box once parking comes back.
                if !fuelOn { await model.mapMoved(to: box, width: width) }
                look?.mapStopped(at: at, heading: heading, turn: turn)
            }
        }
    }
}

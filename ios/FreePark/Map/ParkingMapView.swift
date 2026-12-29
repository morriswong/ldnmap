import CoreLocation
import MapKit
import SwiftUI

/// The parking map: zones and streets tinted by status, the Congestion Charge zone outlined, zone
/// letters at middle zooms, and taps that select a street or zone (see MapGeometry for the pure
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

    /// How far a finger's tap can land from a street and still select it, in screen points.
    static let tapToleranceScreenPoints = 22.0

    /// How much of the screen, from the bottom, the sheet covers at rest — `SheetHeight.peek` in
    /// SheetPages.swift. Apple's logo and legal link need to sit clear of it (App Review requires
    /// both stay reachable), so the map's bottom layout margin is at least this.
    static let peekSheetHeight: CGFloat = 176
    /// Roughly how much a turn banner covers at the top while driving (`TurnBanner`), so the
    /// compass — which only shows once the map's turned away from north — has room below it.
    static let turnBannerHeight: CGFloat = 120
    /// Room for the locate button (top right, hidden while driving; see MapControls), so the
    /// compass never lands under it.
    static let locateButtonClearance: CGFloat = 64

    func makeUIView(context: Context) -> MKMapView {
        let mapView = MKMapView()
        mapView.delegate = context.coordinator
        // A muted style with points of interest off, so the parking colours read clearly over it
        // in both light and dark, the way app.js keeps its own symbols minimal under the layer.
        mapView.preferredConfiguration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        mapView.pointOfInterestFilter = .excludingAll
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
        let isDriving = navigator.isDriving
        let showsParking = model.showsParking && !fuel.isOn
        let showsCongestion = model.showsCongestion
        let selection = model.selection
        let cameraTarget = model.cameraTarget

        mapView.layoutMargins = Self.layoutMargins(isDriving: isDriving, safeArea: mapView.safeAreaInsets)

        context.coordinator.apply(zones: zones, streets: streets, bays: bays, statuses: statuses,
                                   congestionZone: congestionZone, showsParking: showsParking,
                                   showsCongestion: showsCongestion, selection: selection, to: mapView)

        context.coordinator.fuelLayer.apply(stations: fuel.isOn && !isDriving ? fuel.stations : [], typical: fuel.prices?.typical,
                                            selectedID: fuel.selectedID, to: mapView)
        context.coordinator.syncFuelTransition(isOn: fuel.isOn, mapView: mapView)

        context.coordinator.applyNavigation(to: mapView)
        context.coordinator.applyCar(parked.coordinate, to: mapView)

        let status = CLLocationManager().authorizationStatus
        mapView.showsUserLocation = status == .authorizedWhenInUse || status == .authorizedAlways

        if let target = cameraTarget {
            context.coordinator.moveCamera(to: target, mapView: mapView)
            // Mutating the model here, inside updateUIView, isn't allowed — defer it a tick.
            DispatchQueue.main.async { model.cameraTarget = nil }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(model: model, navigator: navigator, fuel: fuel) }

    /// In absolute screen terms (the view's `insetsLayoutMarginsFromSafeArea` is off, so this is
    /// the whole story): enough at the bottom for the logo and legal link to clear the sheet at
    /// rest, and enough at the top for the compass to clear the locate button, or, while driving,
    /// the turn banner.
    static func layoutMargins(isDriving: Bool, safeArea: UIEdgeInsets) -> UIEdgeInsets {
        UIEdgeInsets(top: safeArea.top + (isDriving ? turnBannerHeight + 12 : locateButtonClearance),
                     left: max(8, safeArea.left), bottom: safeArea.bottom + peekSheetHeight + 8,
                     right: max(8, safeArea.right))
    }

    // MARK: - Coordinator

    @MainActor final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        let model: AppModel
        let navigator: Navigator?
        let fuel: FuelModel?
        let fuelLayer = FuelLayer()
        var currentZoom: Double = 12
        private var wasFuelOn = false

        // Owned by MapDriving.
        var routeLines: [RouteLine] = []
        var drawnRoutes: [UUID] = []
        var cameraFix: DriveFix?
        var wasDriving = false
        // Owned by MapPins.
        var pin: DestinationPin?
        var carPin: ParkedCarPin?
        // Owned by MapOverlays: one overlay (and the ids that went into it) per status, so a dense
        // borough never means thousands of MKOverlay objects, plus the zone letters.
        var zoneOverlays: [ParkingStatus: ZoneStatusOverlay] = [:]
        var zoneSignatures: [ParkingStatus: Int] = [:]
        var outlineOverlay: BoroughOutlineOverlay?
        var outlineSignature: Int?
        var streetOverlays: [ParkingStatus: StreetStatusOverlay] = [:]
        var streetSignatures: [ParkingStatus: Int] = [:]
        var bayOverlays: [ParkingStatus: BayStatusOverlay] = [:]
        var baySignatures: [ParkingStatus: Int] = [:]
        var redRouteOverlay: StreetStatusOverlay?
        var redRouteSignature: Int?
        var cczOverlay: CongestionZoneOverlay?
        var cczSignature: Int?
        var selectionOverlay: SelectionOverlay?
        var drawnSelection: MapSelection?
        var labelAnnotations: [ZoneLabelAnnotation] = []

        init(model: AppModel, navigator: Navigator? = nil, fuel: FuelModel? = nil) { self.model = model; self.navigator = navigator; self.fuel = fuel }

        // MARK: Fuel mode

        /// Streets aren't loaded while fuel mode hides them (see `regionDidChangeAnimated` below);
        /// switching back to parking needs a fresh fetch for wherever the map ended up, not
        /// `model.reloadStreets()`'s stale `lastBox` from before fuel mode started.
        func syncFuelTransition(isOn: Bool, mapView: MKMapView) {
            if wasFuelOn, !isOn {
                let box = GeoBox(mapView.region)
                Task { await model.mapMoved(to: box) }
            }
            wasFuelOn = isOn
        }

        // MARK: MKMapViewDelegate — every pan or zoom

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
    }
}

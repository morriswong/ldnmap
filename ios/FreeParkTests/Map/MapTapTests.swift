import MapKit
import XCTest

/// Taps through the coordinator with real streets, the way a finger reaches it.
@MainActor final class MapTapTests: XCTestCase {
    private let soho = CLLocationCoordinate2D(latitude: 51.5136, longitude: -0.1340)

    private func setUpMap(span: Double) async -> (AppModel, ParkingMapView.Coordinator, MKMapView) {
        let model = AppModel(rules: DevRules(), data: DevParkingData())
        await model.start()
        let map = MKMapView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        map.setRegion(MKCoordinateRegion(center: soho, span: MKCoordinateSpan(latitudeDelta: span / 4, longitudeDelta: span)), animated: false)
        return (model, ParkingMapView.Coordinator(model: model), map)
    }

    func testATapFromFarOutZoomsInAndTheNextTapSelects() async {
        let (model, coordinator, map) = await setUpMap(span: 0.08)
        coordinator.tapped(at: soho, in: map)
        XCTAssertNil(model.selection)
        XCTAssertLessThan(map.region.span.longitudeDelta, AppModel.streetSpan)
        await model.mapMoved(to: GeoBox(map.region))
        XCTAssertFalse(model.streets.isEmpty)
        coordinator.tapped(at: soho, in: map)
        XCTAssertNotNil(model.selection)
    }

    /// The parking isn't on the map then, so a tap on where a street was does nothing.
    func testATapDoesNothingWhileChoosingARoute() async {
        let (model, _, map) = await setUpMap(span: 0.01)
        await model.mapMoved(to: GeoBox(map.region))
        let nav = Navigator(finder: StubFinder(), location: StubLocation(), voice: StubVoice())
        let coordinator = ParkingMapView.Coordinator(model: model, navigator: nav)
        await nav.directions(to: soho, title: "Test Street")     // no connection
        XCTAssertTrue(nav.isGuiding)
        coordinator.tapped(at: soho, in: map)
        XCTAssertNil(model.selection)
        nav.stepBack()
        coordinator.tapped(at: soho, in: map)
        XCTAssertNotNil(model.selection)
    }

    func testADoubleTapSelectsNothing() async throws {
        let (model, coordinator, map) = await setUpMap(span: 0.01)
        await model.mapMoved(to: GeoBox(map.region))
        coordinator.tapSoon(at: soho, in: map)
        coordinator.forgetTap()     // what the second finger-down does
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertNil(model.selection)
        coordinator.tapSoon(at: soho, in: map)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertNotNil(model.selection)
    }

    func testAPickBehindTheSheetComesUpAndOneInViewStaysPut() async {
        let (model, coordinator, map) = await setUpMap(span: 0.01)
        await model.mapMoved(to: GeoBox(map.region))
        func tap(_ height: Double) -> Double {
            let c = map.convert(CGPoint(x: 195, y: 844 * height), toCoordinateFrom: map)
            coordinator.tapped(at: c, in: map)
            XCTAssertNotNil(model.selection)
            return Double(map.convert(c, toPointTo: map).y) / 844
        }
        XCTAssertEqual(tap(0.4), 0.4, accuracy: 0.01)
        XCTAssertEqual(tap(0.8), 0.8, accuracy: 0.01, "something is picked already, so the sheet won't come up over this")
        model.selection = nil
        XCTAssertLessThan(tap(0.8), 0.45)
    }

    func testAFingersReachIsScreenPointsNotTenTimesThat() async throws {
        let (model, _, map) = await setUpMap(span: 0.01)
        await model.mapMoved(to: GeoBox(map.region))
        let perPoint = map.visibleMapRect.width / 390
        let line = [CLLocationCoordinate2D(latitude: 51.51, longitude: -0.14), CLLocationCoordinate2D(latitude: 51.52, longitude: -0.14)]
        let street = StreetFeature(id: "t:1", borough: "t", name: "T", zone: "T", ruleKey: "t:T", isRedRoute: false,
                                   roadClass: 4, lines: [line], box: GeoBox(west: -0.14, south: 51.51, east: -0.14, north: 51.52))
        let on = MKMapPoint(CLLocationCoordinate2D(latitude: 51.515, longitude: -0.14))
        func hit(_ points: Double) -> Bool {
            let c = MKMapPoint(x: on.x + points * perPoint, y: on.y).coordinate
            return MapGeometry.nearestStreet(in: [street], near: c, toleranceMapPoints: 22 * perPoint) != nil
        }
        XCTAssertTrue(hit(20))
        XCTAssertFalse(hit(30))
    }

    func testLabelsAreReplacedNotLeftBehindWhenTheTimeChanges() async {
        let (model, coordinator, map) = await setUpMap(span: 0.05)
        coordinator.currentZoom = 13
        func show(_ status: ParkingStatus) -> [ZoneLabelAnnotation] {
            let all = Dictionary(uniqueKeysWithValues: model.statuses.keys.map { ($0, status) })
            coordinator.apply(zones: model.zones, streets: [], statuses: all, congestionZone: [], showsParking: true,
                              showsCongestion: false, selection: nil, to: map)
            return map.annotations.compactMap { $0 as? ZoneLabelAnnotation }
        }
        let first = show(.ctrl), again = show(.ctrl), changed = show(.free)
        XCTAssertGreaterThan(first.count, 4)
        XCTAssertEqual(Set(first.map(ObjectIdentifier.init)), Set(again.map(ObjectIdentifier.init)))
        XCTAssertEqual(changed.count, first.count)
        XCTAssertTrue(changed.allSatisfy { $0.status == .free })
    }
}

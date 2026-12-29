import CoreLocation
import MapKit
import XCTest

// MARK: - Fixtures

private func fuelStation(_ id: String, _ lat: Double, _ lon: Double, pence: Double) -> FuelStation {
    FuelStation(id: id, name: "Station \(id)", brand: "Shell", address: nil, postcode: nil, borough: nil,
                latitude: lat, longitude: lon, pence: pence, updated: nil)
}

/// Eight stations close enough together, at this test's zoom, to force thinning: distinct prices
/// (150 down to 143) so "the cheapest wins" has only one right answer.
private func crowdedCluster(around centre: CLLocationCoordinate2D) -> [FuelStation] {
    (0..<8).map { i in
        fuelStation("cluster\(i)", centre.latitude + Double(i) * 0.00006, centre.longitude, pence: 150.0 - Double(i))
    }
}

/// `count` stations spread across Greater London, deterministic (no real randomness) so the
/// performance test below is repeatable run to run.
private func londonStations(_ count: Int) -> [FuelStation] {
    (0..<count).map { i in
        let a = Double((i &* 2_654_435_761) % 1_000_000) / 1_000_000   // roughly Croydon..Enfield
        let b = Double((i &* 40_503) % 1_000_000) / 1_000_000          // roughly Heathrow..Dartford
        let lat = 51.30 + a * 0.40
        let lon = -0.50 + b * 0.85
        let pence = 128.0 + Double((i &* 17) % 200) / 10
        return fuelStation("s\(i)", lat, lon, pence: pence)
    }
}

private func fuelTestMap(_ region: MKCoordinateRegion) -> MKMapView {
    let m = MKMapView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    m.setRegion(region, animated: false)
    return m
}

private let sohoRegion = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 51.5136, longitude: -0.1340),
                                             span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02))

/// The real `FuelDataProviding`, returning exactly what it's given — no real network, so the fuel
/// tap and selection tests below are self-contained.
private final class StubFuelData: FuelDataProviding, @unchecked Sendable {
    private let list: [FuelStation]
    init(_ list: [FuelStation]) { self.list = list }
    func prices(_ kind: FuelKind) async throws -> FuelPrices {
        FuelPrices(kind: kind, stations: list, typical: 140, fetched: Date(), isStale: false)
    }
    func weeks() async throws -> [FuelWeek] { [] }
}

// MARK: - Thinning and selection (FuelLayer, no MKMapViewDelegate needed)

@MainActor final class FuelLayerTests: XCTestCase {

    func testThinningFavoursTheCheapestAndIsDeterministic() {
        let stations = crowdedCluster(around: sohoRegion.center)
        let cheapest = stations.min { $0.pence < $1.pence }!.id   // cluster7: 150 - 7 = 143

        let map1 = fuelTestMap(sohoRegion)
        FuelLayer().apply(stations: stations, typical: 140, selectedID: nil, to: map1)
        let tags1 = tagIDs(on: map1)

        XCTAssertTrue(tags1.contains(cheapest), "the cheapest station in a crowded cluster should keep its tag")
        XCTAssertEqual(tags1.count, 1, "this tight a cluster should keep exactly one tag: the cheapest")

        // Same input, same viewport, a fresh layer: the same station becomes the tag every time.
        let map2 = fuelTestMap(sohoRegion)
        FuelLayer().apply(stations: stations, typical: 140, selectedID: nil, to: map2)
        XCTAssertEqual(tags1, tagIDs(on: map2))
    }

    /// Two stations placed exactly between the dot- and tag-spacing thresholds: too close for both
    /// to be tags, far enough apart that the dearer one is thinned to a dot, not dropped outright.
    func testAStationJustOutsideTagSpacingBecomesADotNotNothing() {
        let map = fuelTestMap(sohoRegion)
        let perPoint = map.visibleMapRect.size.width / Double(map.bounds.width)
        let cheap = sohoRegion.center
        let gapPoints = (46.0 + 14.0) / 2 * perPoint   // halfway between the tag- and dot-spacing radii
        let dearCoordinate = MKMapPoint(x: MKMapPoint(cheap).x + gapPoints, y: MKMapPoint(cheap).y).coordinate
        let stations = [fuelStation("cheap", cheap.latitude, cheap.longitude, pence: 130),
                         fuelStation("dear", dearCoordinate.latitude, dearCoordinate.longitude, pence: 150)]

        FuelLayer().apply(stations: stations, typical: 140, selectedID: nil, to: map)

        let cheapAnnotation = map.annotations.compactMap { $0 as? FuelAnnotation }.first { $0.station.id == "cheap" }
        let dearAnnotation = map.annotations.compactMap { $0 as? FuelAnnotation }.first { $0.station.id == "dear" }
        XCTAssertEqual(cheapAnnotation?.showsTag, true)
        XCTAssertNotNil(dearAnnotation, "too close to tag, but still far enough to show as a dot rather than vanish")
        XCTAssertEqual(dearAnnotation?.showsTag, false)
    }

    func testSelectedStationAlwaysShowsAsATagEvenWhenCrowdedOut() {
        let stations = crowdedCluster(around: sohoRegion.center)
        let dearest = stations.max { $0.pence < $1.pence }!   // would be a dot on its own merits

        let map = fuelTestMap(sohoRegion)
        FuelLayer().apply(stations: stations, typical: 140, selectedID: dearest.id, to: map)

        let annotation = map.annotations.compactMap { $0 as? FuelAnnotation }.first { $0.station.id == dearest.id }
        XCTAssertEqual(annotation?.showsTag, true)
        XCTAssertEqual(annotation?.isSelected, true)
    }

    func testRepeatedApplyWithNoChangeTouchesNoAnnotation() {
        let stations = crowdedCluster(around: sohoRegion.center)
        let layer = FuelLayer()
        let map = fuelTestMap(sohoRegion)
        layer.apply(stations: stations, typical: 140, selectedID: nil, to: map)
        let before = Set(map.annotations.compactMap { ($0 as? FuelAnnotation).map(ObjectIdentifier.init) })

        layer.apply(stations: stations, typical: 140, selectedID: nil, to: map)   // identical input, identical viewport
        let after = Set(map.annotations.compactMap { ($0 as? FuelAnnotation).map(ObjectIdentifier.init) })

        XCTAssertEqual(before, after, "nothing should be rebuilt when the stations and the viewport haven't changed")
    }

    func testAChangedPriceRebuildsOnlyThatStationNotEveryAnnotation() {
        let stations = crowdedCluster(around: sohoRegion.center)
        let layer = FuelLayer()
        let map = fuelTestMap(sohoRegion)
        layer.apply(stations: stations, typical: 140, selectedID: nil, to: map)
        let before = Dictionary(uniqueKeysWithValues: map.annotations.compactMap { a -> (String, ObjectIdentifier)? in
            guard let f = a as? FuelAnnotation else { return nil }
            return (f.station.id, ObjectIdentifier(f))
        })

        var changed = stations
        changed[7] = fuelStation(changed[7].id, changed[7].latitude, changed[7].longitude, pence: changed[7].pence - 5)
        layer.apply(stations: changed, typical: 140, selectedID: nil, to: map)
        let after = Dictionary(uniqueKeysWithValues: map.annotations.compactMap { a -> (String, ObjectIdentifier)? in
            guard let f = a as? FuelAnnotation else { return nil }
            return (f.station.id, ObjectIdentifier(f))
        })

        // Every station's annotation object is the same instance: prices are refreshed in place
        // (per `reuse`), never by tearing down and re-adding every annotation on the map.
        for id in before.keys { XCTAssertEqual(before[id], after[id], "\(id)'s annotation should be reused, not rebuilt") }
        let shown = map.annotations.compactMap { ($0 as? FuelAnnotation)?.station }.first { $0.id == changed[7].id }
        XCTAssertEqual(shown?.pence, changed[7].pence, "the tag must show the new price")
    }

    private func tagIDs(on map: MKMapView) -> Set<String> {
        Set(map.annotations.compactMap { ($0 as? FuelAnnotation).flatMap { $0.showsTag ? $0.station.id : nil } })
    }
}

// MARK: - Taps (through the real Coordinator, like MapTapTests)

@MainActor final class FuelTapTests: XCTestCase {
    private let soho = CLLocationCoordinate2D(latitude: 51.5136, longitude: -0.1340)

    func testTapInFuelModeSelectsTheNearestStationAndNeverTouchesParking() async {
        let model = AppModel(rules: DevRules(), data: DevParkingData())
        await model.start()
        await model.mapMoved(to: GeoBox(west: soho.longitude - 0.01, south: soho.latitude - 0.01,
                                         east: soho.longitude + 0.01, north: soho.latitude + 0.01))
        // A real zone sits here, so if the fuel-mode guard in `tapped` were missing, this would
        // prove it by setting model.selection — not just happen to stay nil for lack of data.
        XCTAssertNotNil(MapGeometry.zone(containing: soho, in: model.zones))

        let fuel = FuelModel(data: StubFuelData([fuelStation("near", soho.latitude, soho.longitude, pence: 140)]))
        await fuel.show(.fuel)
        XCTAssertEqual(fuel.stations.map(\.id), ["near"])

        let coordinator = ParkingMapView.Coordinator(model: model, fuel: fuel)
        let map = fuelTestMap(sohoRegion)
        coordinator.fuelLayer.apply(stations: fuel.stations, typical: fuel.prices?.typical, selectedID: fuel.selectedID, to: map)

        coordinator.tapped(at: soho, in: map)
        XCTAssertEqual(fuel.selectedID, "near")
        XCTAssertNil(model.selection, "fuel mode must never select a parking street, zone or bay")

        // A tap well away from the station and any tolerance clears the selection instead of
        // falling through to a zone zoom-in or a street/bay pick.
        let away = CLLocationCoordinate2D(latitude: soho.latitude + 0.05, longitude: soho.longitude + 0.05)
        coordinator.tapped(at: away, in: map)
        XCTAssertNil(fuel.selectedID)
        XCTAssertNil(model.selection)
    }

    func testTapPrefersAShownTagOverACloserDot() {
        // Two stations: a dearer one right at the tap point (thinned to a dot by a cheaper
        // neighbour) and a cheaper one a little further off, kept as the shown tag.
        let centre = soho
        let dot = fuelStation("dot", centre.latitude, centre.longitude, pence: 150)
        let tag = fuelStation("tag", centre.latitude + 0.00004, centre.longitude, pence: 130)
        let map = fuelTestMap(sohoRegion)
        let layer = FuelLayer()
        layer.apply(stations: [dot, tag], typical: 140, selectedID: nil, to: map)

        let dotAnnotation = map.annotations.compactMap { $0 as? FuelAnnotation }.first { $0.station.id == "dot" }
        let tagAnnotation = map.annotations.compactMap { $0 as? FuelAnnotation }.first { $0.station.id == "tag" }
        XCTAssertEqual(dotAnnotation?.showsTag, false)
        XCTAssertEqual(tagAnnotation?.showsTag, true)

        let mapPointsPerScreenPoint = map.visibleMapRect.size.width / Double(map.bounds.width)
        let tolerance = ParkingMapView.tapToleranceScreenPoints * mapPointsPerScreenPoint
        // A tap right on the dot still finds the tag, because both are within reach and a tag wins.
        XCTAssertEqual(layer.nearestStation(to: centre, toleranceMapPoints: tolerance), "tag")
    }

    func testLongPressClearsTheFuelSelection() {
        let model = AppModel(rules: DevRules(), data: DevParkingData())
        let fuel = FuelModel(data: StubFuelData([]))
        fuel.selectedID = "whatever"
        let navigator = Navigator(finder: StubFinder(), location: StubLocation(), voice: StubVoice())
        let coordinator = ParkingMapView.Coordinator(model: model, navigator: navigator, fuel: fuel)

        coordinator.pressed(at: CLLocationCoordinate2D(latitude: 51.5, longitude: -0.1))

        XCTAssertNil(fuel.selectedID)
    }
}

@MainActor private final class StubFinder: RouteFinding {
    func routes(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D) async throws -> [RoutePlan] { throw URLError(.notConnectedToInternet) }
    func name(of c: CLLocationCoordinate2D) async -> (title: String, subtitle: String?)? { nil }
}
@MainActor private final class StubLocation: DriveLocating {
    var onFix: ((DriveFix) -> Void)?
    func current() async throws -> CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: 0, longitude: 0) }
    func start() {}
    func stop() {}
}
@MainActor private final class StubVoice: DriveSpeaking {
    func say(_ text: String) {}
    func stop() {}
}

// MARK: - Performance (not a pass/fail gate — see MapPerformanceTests for why)

final class FuelLayerPerformanceTests: XCTestCase {

    @MainActor
    func testApplySevenHundredStations() {
        let stations = londonStations(700)
        let layer = FuelLayer()
        let map = MKMapView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        // Zoomed out to roughly all of Greater London, where thinning has the most work to do.
        map.setRegion(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 51.50, longitude: -0.10),
                                          span: MKCoordinateSpan(latitudeDelta: 0.5, longitudeDelta: 0.5)), animated: false)

        let first = time { layer.apply(stations: stations, typical: 138, selectedID: nil, to: map) }
        print("PERF first-apply stations=\(stations.count) ms=\(format(first))")

        // A small pan: most stations keep their tag/dot status, but the signature still changes.
        map.setRegion(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 51.52, longitude: -0.09),
                                          span: map.region.span), animated: false)
        let panned = time { layer.apply(stations: stations, typical: 138, selectedID: nil, to: map) }
        print("PERF panned-apply stations=\(stations.count) ms=\(format(panned))")

        // No change at all: the signature matches, so nothing should be touched.
        let noChange = time { layer.apply(stations: stations, typical: 138, selectedID: nil, to: map) }
        print("PERF no-change-apply stations=\(stations.count) ms=\(format(noChange))")
    }

    private func time(_ body: () -> Void) -> Double {
        let start = CFAbsoluteTimeGetCurrent()
        body()
        return (CFAbsoluteTimeGetCurrent() - start) * 1000
    }

    private func format(_ ms: Double) -> String { String(format: "%.2f", ms) }
}

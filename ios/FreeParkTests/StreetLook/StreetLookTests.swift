import CoreLocation
import MapKit
import XCTest

/// The photo, the answer and the map are always about the same spot.
@MainActor final class StreetLookTests: XCTestCase {
    private final class Data: ParkingDataProviding, @unchecked Sendable {
        let street: StreetFeature?, bays: [BayFeature], fails: Bool
        init(_ street: StreetFeature?, _ bays: [BayFeature], fails: Bool = false) { self.street = street; self.bays = bays; self.fails = fails }
        func loadZones() async throws -> [ZoneFeature] { [] }
        func loadCongestionZone() async throws -> [[[CLLocationCoordinate2D]]] { [] }
        func streets(in box: GeoBox) async throws -> [StreetFeature] { if fails { throw Offline() }; return [street].compactMap { $0 } }
        func bays(in box: GeoBox) async -> [BayFeature] { bays }
    }
    fileprivate struct Offline: Error {}
    private let a = CLLocationCoordinate2D(latitude: 51.4893, longitude: -0.2068)
    private var model: AppModel!, navigator: Navigator!, asked: [CLLocationCoordinate2D] = []

    private func look(in borough: String = "hf", _ answer: @escaping () throws -> MKLookAroundScene? = { nil }) async -> StreetLook {
        let box = GeoBox(west: -0.21, south: 51.488, east: -0.20, north: 51.491)
        let street = StreetFeature(id: "\(borough):1", borough: borough, name: "A", zone: "A", ruleKey: "hf:A", isRedRoute: false, roadClass: 4, lines: [[a, a.moved(200, towards: 90)]], box: box)
        let kerb = a.moved(4, towards: 0)
        let bay = BayFeature(id: 7, borough: "hf", kind: "paid", ruleKey: "bay:1", street: "A", zone: "A", hours: nil, maxStayMin: nil, noReturnMin: nil, price: nil, payCode: nil,
                             text: nil, asOf: nil, source: "", lines: [[kerb.moved(20, towards: 90), kerb.moved(40, towards: 90)]], box: box)
        model = AppModel(rules: DevRules(), data: Data(street, [bay]))
        navigator = Navigator(finder: AppleRouteFinder(), location: DriveLocation(), voice: DriveVoice())
        await model.mapMoved(to: GeoBox(west: -0.2085, south: 51.4885, east: -0.2045, north: 51.4905))
        return StreetLook(model: model, navigator: navigator, fuel: FuelModel(data: FuelStore(), kind: .e10)) { [unowned self] in asked.append($0); return try answer() }
    }
    private func settle(_ look: StreetLook, at c: CLLocationCoordinate2D) async {
        look.mapStopped(at: c, heading: 0, turn: look.turn)
        for _ in 0..<20 { await Task.yield() }
    }

    func testItOpensOnTheKerbsideBayNotTheMiddleOfTheRoad() async {
        let look = await look()
        look.open(at: a.moved(30, towards: 90))
        XCTAssertEqual(MKMapPoint(model.cameraTarget!).distance(to: MKMapPoint(a.moved(30, towards: 90).moved(4, towards: 0))), 0, accuracy: 0.3)
        await settle(look, at: model.cameraTarget!)
        guard case let .bay(bay)? = model.selection else { return XCTFail("the bay is what the photo is of") }
        XCTAssertEqual(bay.id, 7)
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(asked[0].latitude, look.spot!.latitude)
        XCTAssertEqual(look.steps.count, 2)
    }

    func testAwayFromAnyStreetItGoesToTheNearestButDoesntTryForEver() async {
        let look = await look()
        look.open(at: a.moved(100, towards: 90))
        let off = a.moved(100, towards: 90).moved(40, towards: 180)
        look.mapMoves()
        await settle(look, at: off)
        XCTAssertNil(look.spot, "on its way there")
        XCTAssertEqual(MKMapPoint(model.cameraTarget!).distance(to: MKMapPoint(a.moved(100, towards: 90))), 0, accuracy: 0.3)
        for _ in 0..<2 { look.mapMoves(); await settle(look, at: off) }
        XCTAssertNotNil(look.spot, "the map couldn't get there")
    }

    /// The map wouldn't move, so it would never say it had stopped.
    func testATapOnTheSpotItselfChangesNothing() async {
        let look = await look(), here = a.moved(100, towards: 90)
        look.open(at: here)
        await settle(look, at: here)
        look.go(to: here)
        XCTAssertNotNil(look.spot)
        XCTAssertEqual(look.photo, .missing)
        XCTAssertEqual(asked.count, 1)
    }

    func testATapOnTheSpotTriesAPhotoThatFailedAgain() async {
        let look = await look { throw Offline() }, here = a.moved(100, towards: 90)
        look.open(at: here)
        await settle(look, at: here)
        look.go(to: here)
        for _ in 0..<20 { await Task.yield() }
        XCTAssertEqual(asked.count, 2)
    }

    /// As soon as the map moves, neither the photo nor the answer is for where it is.
    func testMovingTheMapDropsThePhotoAndTheAnswer() async {
        let look = await look()
        look.open(at: a.moved(100, towards: 90))
        await settle(look, at: a.moved(100, towards: 90))
        XCTAssertEqual(look.photo, .missing)
        XCTAssertNotNil(look.answer)
        let old = look.turn
        look.mapMoves()
        XCTAssertEqual(look.photo, .loading)
        XCTAssertNil(look.answer)
        look.photoArrived()
        XCTAssertEqual(look.photo, .loading, "the last spot's photo")
        look.mapStopped(at: a, heading: 0, turn: old)
        XCTAssertNil(look.spot, "a stop from before the last move")
    }

    /// The gap between two bays may be a bus stop. The street's own answer, "Pay to park", would be for somewhere else on it.
    func testWhereEveryBayIsKnownAGapBetweenThemIsNotAnAnswerForTheStreet() async {
        XCTAssertTrue(BayStore.knowsBays(in: "camden")); XCTAssertFalse(BayStore.knowsBays(in: "hf"))
        for (borough, isGap) in [("camden", true), ("hf", false)] {
            let look = await look(in: borough), gap = a.moved(100, towards: 90)
            look.open(at: gap)
            await settle(look, at: gap)
            if case .noBay? = look.answer { XCTAssertTrue(isGap) } else if case .zone? = look.answer { XCTAssertFalse(isGap, "its zone's hours, never a yes to this very spot") } else { XCTFail(borough) }
            look.open(at: a.moved(30, towards: 90)); look.go(to: a.moved(30, towards: 90))
            await settle(look, at: model.cameraTarget!)
            guard case .street? = look.answer else { return XCTFail("on the bay itself") }
        }
    }

    /// The least there can be: no streets at all, outside London or because they didn't load. Those aren't the same.
    func testWithNoStreetsItSaysWhyAndStillShowsThePhoto() async {
        for fails in [false, true] {
            model = AppModel(rules: DevRules(), data: Data(nil, [], fails: fails))
            navigator = Navigator(finder: AppleRouteFinder(), location: DriveLocation(), voice: DriveVoice())
            await model.mapMoved(to: GeoBox(west: -0.2085, south: 51.4885, east: -0.2045, north: 51.4905))
            asked = []
            let look = StreetLook(model: model, navigator: navigator, fuel: FuelModel(data: FuelStore(), kind: .e10)) { [unowned self] in asked.append($0); return nil }
            look.open(at: a)
            await settle(look, at: a)
            if case .failed? = look.answer { XCTAssertTrue(fails) } else if case .unknown? = look.answer { XCTAssertFalse(fails) } else { XCTFail("\(fails)") }
            XCTAssertEqual(asked.count, 1)
            XCTAssertTrue(look.steps.isEmpty)
        }
    }

    func testAPhotoThatCantLoadIsNotTheSameAsNone() async {
        let look = await look { throw Offline() }
        look.open(at: a.moved(100, towards: 90))
        await settle(look, at: a.moved(100, towards: 90))
        XCTAssertEqual(look.photo, .failed)
    }

    func testClosingGoesBackToWhereItWasOpenedFrom() async {
        let look = await look(), here = a.moved(100, towards: 90)
        look.open(at: here)
        await settle(look, at: here)
        look.close()
        XCTAssertNil(model.selection, "opened from the map")
        look.open(at: here)
        await settle(look, at: here)
        look.close(showingStreet: true)
        XCTAssertNotNil(model.selection, "the answer was tapped")
        look.open(at: here)
        await settle(look, at: a.moved(120, towards: 90))
        look.close()
        guard case let .street(_, at: c)? = model.selection else { return XCTFail("opened from a street's page") }
        XCTAssertEqual(MKMapPoint(c).distance(to: MKMapPoint(a.moved(120, towards: 90))), 0, accuracy: 0.3, "the street being looked at, not the first one")
        XCTAssertFalse(look.isOpen)
    }
}

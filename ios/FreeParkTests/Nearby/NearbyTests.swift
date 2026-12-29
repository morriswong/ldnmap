import CoreLocation
import XCTest

private let here = CLLocationCoordinate2D(latitude: 51.5400, longitude: -0.1350)
private func at(_ d: Int, _ h: Int, _ min: Int = 0) -> Date {
    ParkedText.london.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: min))!
}

/// hf:E is paid every day from 8:30am to 11pm, 90 minutes at most; 29 December 2026 is a Tuesday.
@MainActor final class NearbyTests: XCTestCase {
    private final class Place: DriveLocating {
        var onFix: ((DriveFix) -> Void)?, error: Error?
        func current() async throws -> CLLocationCoordinate2D { if let error { throw error }; return here }
        func start() {}
        func stop() {}
    }
    private final class Data: ParkingDataProviding, @unchecked Sendable {
        var bays: [BayFeature] = [], streets: [StreetFeature]? = []
        func loadZones() async throws -> [ZoneFeature] { [] }
        func loadCongestionZone() async throws -> [[[CLLocationCoordinate2D]]] { [] }
        func streets(in box: GeoBox) async throws -> [StreetFeature] { if let streets { return streets }; throw URLError(.notConnectedToInternet) }
        func bays(in box: GeoBox) async -> [BayFeature] { bays }
    }
    private let rules = RulesEngine(), data = Data(), place = Place()
    private var clock = at(29, 12)
    private lazy var model = NearbyModel(rules: rules, data: data, location: place, now: { [unowned self] in clock })

    private func line(_ metres: Double) -> ([[CLLocationCoordinate2D]], GeoBox) {
        let a = here.moved(metres, towards: 0), b = a.moved(20, towards: 90)
        return ([[a, b]], GeoBox(west: a.longitude, south: a.latitude, east: b.longitude, north: a.latitude))
    }
    private func bay(_ id: Int, _ street: String, _ metres: Double, kind: String = "paid", rule: String? = "hf:E", max: Int? = 90) -> BayFeature {
        let (lines, box) = line(metres)
        return BayFeature(id: id, borough: "hf", kind: kind, ruleKey: rule, street: street, zone: "E", hours: nil, maxStayMin: max, noReturnMin: nil,
                          price: nil, payCode: nil, text: nil, asOf: nil, source: "x", lines: lines, box: box)
    }
    private func street(_ name: String, _ metres: Double, rule: String = "hf:E", red: Bool = false, road: Int = 4) -> StreetFeature {
        let (lines, box) = line(metres)
        return StreetFeature(id: "hf:\(name)", borough: "hf", name: name, zone: "E", ruleKey: rule, isRedRoute: red, roadClass: road, lines: lines, box: box)
    }

    func testOneRowAStreetNearestFirst() async {
        data.bays = [bay(1, "Far Street", 300), bay(2, "Near Street", 100), bay(3, "Near Street", 60)]
        data.streets = [street("Zone Street", 200)]
        await model.find()
        XCTAssertEqual(model.spots.map(\.street), ["Near Street", "Zone Street", "Far Street"])
        XCTAssertEqual(model.spots.map(\.bays), [2, 0, 1])
        XCTAssertEqual(model.spots[0].distance, 60, accuracy: 2)
        XCTAssertEqual(model.spots[0].stay, "Pay to park, move by 1:30pm")
    }

    func testOnlyWhatIsClearlyAllowed() async {
        data.bays = [bay(1, "Blue Badge", 10, kind: "disabled", rule: nil), bay(2, "Yellow Line", 20, kind: "single_yellow"),
                     bay(3, "Unclear", 30, rule: "nowhere:Z")]
        data.streets = [street("Red Route", 40, red: true), street("Unclear Too", 50, rule: "nowhere:Z"),
                        street("Main Road", 60, road: 1), street("Car Park Lane", 70, road: 5), street("", 80)]
        clock = at(29, 23, 30)     // the yellow line is off, but still isn't offered
        await model.find()
        XCTAssertTrue(model.spots.isEmpty)
        XCTAssertNotNil(model.error)
    }

    func testAStayTooShortToBeWorthTheDriveIsLeftOut() async {
        data.bays = [bay(1, "Quick Stop", 10, max: 20), bay(2, "Proper Stop", 50)]
        await model.find()
        XCTAssertEqual(model.spots.map(\.street), ["Proper Stop"])
    }

    func testFreeAtNightSaysWhenPayingStarts() async {
        data.bays = [bay(1, "Night Street", 10)]
        clock = at(29, 23, 30)
        await model.find()
        XCTAssertEqual(model.spots.first?.status, .free)
        XCTAssertEqual(model.spots.first?.stay, "Free, pay from 8:30am tomorrow")
    }

    func testAStreetAlreadyDrivenToGoesLast() async {
        data.bays = [bay(1, "First", 10), bay(2, "Second", 50)]
        await model.find()
        model.driving(to: model.spots[0])
        await model.find()
        XCTAssertEqual(model.spots.map(\.street), ["Second", "First"])
        model.startAfresh()
        await model.find()
        XCTAssertEqual(model.spots.first?.street, "First")
    }

    func testLooksFurtherOnlyWhenLittleIsClose() async {
        data.bays = [bay(1, "Close", 100), bay(2, "Further", 1200)]
        await model.find()
        XCTAssertEqual(model.spots.count, 2)
        data.bays += (3...6).map { bay($0, "Street \($0)", 200) }
        await model.find()
        XCTAssertFalse(model.spots.contains { $0.street == "Further" })
    }

    func testOfflineStillListsBaysAndSaysWhenItCannot() async {
        data.streets = nil; data.bays = [bay(1, "Offline Street", 10)]
        await model.find()
        XCTAssertEqual(model.spots.count, 1); XCTAssertNil(model.error)
        data.bays = []
        await model.find()
        XCTAssertEqual(model.error, "Couldn’t load the streets around you. Check your connection.")
        place.error = DriveError.denied
        await model.find()
        XCTAssertTrue(model.isDenied)
    }
}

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
    private let free = "hounslow:SP"     // Monday to Friday 9am to 11am
    private lazy var model = NearbyModel(rules: rules, data: data, location: place, now: { [unowned self] in clock })

    private func line(_ metres: Double) -> ([[CLLocationCoordinate2D]], GeoBox) {
        let a = here.moved(metres, towards: 0), b = a.moved(20, towards: 90)
        return ([[a, b]], GeoBox(west: a.longitude, south: a.latitude, east: b.longitude, north: a.latitude))
    }
    private func bay(_ id: Int, _ street: String, _ metres: Double, kind: String = "paid", rule: String? = "hf:E", max: Int? = 90, zone: String = "E", price: String? = nil) -> BayFeature {
        let (lines, box) = line(metres)
        return BayFeature(id: id, borough: "hf", kind: kind, ruleKey: rule, street: street, zone: zone, hours: nil, maxStayMin: max, noReturnMin: nil,
                          price: price, payCode: nil, text: nil, asOf: nil, source: "x", lines: lines, box: box)
    }
    private func street(_ name: String, _ metres: Double, rule: String = "hf:E", red: Bool = false, road: Int = 4) -> StreetFeature {
        let (lines, box) = line(metres)
        return StreetFeature(id: "hf:\(name)", borough: "hf", name: name, zone: "E", ruleKey: rule, isRedRoute: red, roadClass: road, lines: lines, box: box)
    }

    private var all: [NearbySpot] { model.free + model.paid }

    func testOneRowAStreetWithItsCostForTheStay() async throws {
        data.bays = [bay(1, "Far Street", 300), bay(2, "Near Street", 100), bay(3, "Near Street", 60)]
        data.streets = [street("Zone Street", 200)]
        await model.find(minutes: 60)
        XCTAssertEqual(model.paid.map(\.street), ["Near Street", "Zone Street", "Far Street"])     // one price, so nearest first
        XCTAssertEqual(model.paid.map(\.bays), [2, 0, 1])
        XCTAssertEqual(model.paid[0].distance, 60, accuracy: 2)
        XCTAssertEqual(model.paid[0].stay, "Move by 1:30pm")
        XCTAssertEqual(try XCTUnwrap(model.paid[0].cost).min, 2.8, accuracy: 0.001)     // Hammersmith & Fulham's cleanest band
    }

    func testFreeFirstThenCheapestAndUnknownPricesLast() async {
        data.bays = [bay(1, "No Price", 10, zone: "nowhere"), bay(2, "Dear", 20, price: "£9"), bay(3, "Cheap", 200, price: "£2"),
                     bay(4, "Free For Now", 400, rule: free)]
        await model.find(minutes: 60)
        XCTAssertEqual(model.free.map(\.street), ["Free For Now"])
        XCTAssertEqual(model.paid.map(\.street), ["Cheap", "Dear", "No Price"])
        XCTAssertNil(model.paid.last?.cost)
    }

    func testOnlyWhatIsClearlyAllowed() async {
        data.bays = [bay(1, "Blue Badge", 10, kind: "disabled", rule: nil), bay(2, "Yellow Line", 20, kind: "single_yellow"),
                     bay(3, "Unclear", 30, rule: "nowhere:Z")]
        data.streets = [street("Red Route", 40, red: true), street("Unclear Too", 50, rule: "nowhere:Z"),
                        street("Main Road", 60, road: 1), street("Car Park Lane", 70, road: 5), street("", 80)]
        clock = at(29, 23, 30)     // the yellow line is off, but still isn't offered
        await model.find(minutes: 60)
        XCTAssertTrue(all.isEmpty)
        XCTAssertNotNil(model.error)
    }

    func testOnlyPlacesThatAllowTheWholeStay() async {
        data.bays = [bay(1, "Quick Stop", 10, max: 60), bay(2, "Long Stop", 50, max: 240)]
        await model.find(minutes: 60)
        XCTAssertEqual(all.count, 2)
        await model.find(minutes: 120)
        XCTAssertEqual(all.map(\.street), ["Long Stop"])
        await model.find(minutes: 480)
        XCTAssertEqual(model.error, "Nothing we can be sure of within a mile for 8 hours. Try a shorter stay.")
    }

    func testOnlyPaidMinutesCost() async {
        data.bays = [bay(1, "Evening Street", 10, price: "£6")]
        clock = at(29, 22, 30)     // paid until 11pm
        await model.find(minutes: 120)
        XCTAssertEqual(model.paid.first?.paidMinutes, 30)
        XCTAssertEqual(model.paid.first?.cost, HourlyRate(min: 3, max: 3))
        XCTAssertEqual(model.paid.first?.stay, "Pay until 11pm, then free")
        clock = at(29, 23, 30)
        await model.find(minutes: 120)
        XCTAssertEqual(model.free.first?.stay, "Pay from 8:30am tomorrow")
    }

    func testAStreetAlreadyDrivenToGoesLast() async {
        data.bays = [bay(1, "First", 10), bay(2, "Second", 50)]
        await model.find(minutes: 60)
        model.driving(to: model.paid[0])
        await model.find(minutes: 60)
        XCTAssertEqual(model.paid.map(\.street), ["Second", "First"])
        model.startAfresh()
        await model.find(minutes: 60)
        XCTAssertEqual(model.paid.first?.street, "First")
    }

    func testLooksFurtherForFreeButKeepsPaidClose() async {
        data.bays = (1...6).map { bay($0, "Paid \($0)", 200) } + [bay(7, "Paid Far", 1200), bay(8, "Free Far", 1200, rule: free)]
        await model.find(minutes: 60)
        XCTAssertEqual(model.free.map(\.street), ["Free Far"])
        XCTAssertEqual(model.paid.map(\.street), ["Paid 1", "Paid 2", "Paid 3", "Paid 4", "Paid 5"])
    }

    func testOfflineStillListsBaysAndSaysWhenItCannot() async {
        data.streets = nil; data.bays = [bay(1, "Offline Street", 10)]
        await model.find(minutes: 60)
        XCTAssertEqual(all.count, 1); XCTAssertNil(model.error)
        data.bays = []
        await model.find(minutes: 60)
        XCTAssertEqual(model.error, "Couldn’t load the streets around you. Check your connection.")
        place.error = DriveError.denied
        await model.find(minutes: 60)
        XCTAssertTrue(model.isDenied)
    }

    func testPricesFromTheCouncilsWords() {
        let camden = "EV: £4.05 / 1: £4.87 (AQ surcharge: Petrol: £1.21 / Diesel: £2.43) / 2: £6.33(AQ surcharge: Petrol: £1.58 / Diesel: £3.17)"
        XCTAssertEqual(BayText.hourlyRate(camden)?.min, 4.05)
        XCTAssertEqual(BayText.hourlyRate(camden)?.max ?? 0, 9.5, accuracy: 0.001)
        XCTAssertNil(BayText.hourlyRate("See the machine"))
        XCTAssertEqual(NearbyParking.text(HourlyRate(min: 8.1, max: 19)), "£8.10–£19")
        XCTAssertEqual(NearbyParking.text(HourlyRate(min: 4.25, max: nil)), "from £4.25")
    }

    /// The real bays: a weekday lunchtime in Bloomsbury and in Hackney, quickly, and with prices.
    func testRealStreets() async throws {
        for (name, c) in [("camden", CLLocationCoordinate2D(latitude: 51.5230, longitude: -0.1390)), ("hackney", CLLocationCoordinate2D(latitude: 51.5450, longitude: -0.0750))] {
            let e = 0.022, n = 0.0135
            let bays = await BayStore.shared.bays(in: GeoBox(west: c.longitude - e, south: c.latitude - n, east: c.longitude + e, north: c.latitude + n))
            let began = Date()
            let found = NearbyParking.near(c, within: 1500, minutes: 60, bays: bays, streets: [], rules: rules, now: at(29, 12))
            print(name, bays.count, "bays", Date().timeIntervalSince(began), "s", found.free.map(\.street), found.paid.map { "\($0.street) \($0.cost.map(NearbyParking.text) ?? "?") \($0.stay)" })
            XCTAssertLessThan(Date().timeIntervalSince(began), 1.5)
            XCTAssertFalse(found.paid.isEmpty)
            XCTAssertTrue(found.paid.allSatisfy { $0.cost != nil }, name)
        }
    }
}

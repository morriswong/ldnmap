import CoreLocation
import XCTest

private let here = CLLocationCoordinate2D(latitude: 51.5400, longitude: -0.1350)
private func at(_ d: Int, _ h: Int, _ min: Int = 0) -> Date {
    ParkedText.london.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: min))!
}

/// hf:E is paid every day from 8:30am to 11pm, 90 minutes at most; 29 December 2026 is a Tuesday.
@MainActor final class NearbyTests: XCTestCase {
    private final class Place: DriveLocating {
        var onFix: ((DriveFix) -> Void)?, error: Error?, at = here, onAsk: (() -> Void)?
        func current() async throws -> CLLocationCoordinate2D { onAsk?(); if let error { throw error }; return at }
        func start() {}
        func stop() {}
    }
    private final class Data: ParkingDataProviding, @unchecked Sendable {
        var bays: [BayFeature] = [], streets: [StreetFeature]? = [], missing = 0
        func loadZones() async throws -> [ZoneFeature] { [] }
        func loadCongestionZone() async throws -> [[[CLLocationCoordinate2D]]] { [] }
        func streets(in box: GeoBox) async throws -> [StreetFeature] {
            guard let streets else { throw URLError(.notConnectedToInternet) }
            if missing > 0 { throw StreetsIncomplete(streets: streets, missing: missing) }
            return streets
        }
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

    // MARK: Around a place, for later

    func testAroundAPlaceItNeverAsksWhereThePhoneIs() async {
        place.error = DriveError.denied
        data.bays = [bay(1, "Far", 200, price: "£2"), bay(2, "Near", 20, price: "£9")]
        model.startAfresh(near: .init(coordinate: here, title: "The Forum"))
        let middle = await model.find(minutes: 60)
        XCTAssertEqual(model.destination?.title, "The Forum")
        XCTAssertFalse(model.isDenied); XCTAssertNil(model.error)
        XCTAssertEqual(model.paid.map(\.street), ["Near", "Far"])     // nearest to the place, not cheapest
        XCTAssertEqual(middle.map(model.shouldShow), false)            // the map's already there
        model.startAfresh()
        XCTAssertNil(model.destination)
        await model.find(minutes: 60)
        XCTAssertTrue(model.isDenied)
    }

    func testTheAnswerIsForTheArrivalTime() async {
        data.bays = [bay(1, "Test Street", 10, price: "£6")]
        model.startAfresh(near: .init(coordinate: here, title: "The Forum"))
        model.arrive(at: at(30, 9))
        await model.find(minutes: 60)
        XCTAssertEqual(model.paid.first?.stay, "Move by 10:30am")      // 90 minutes from arriving, not from now
        model.arrive(at: at(30, 22, 30))
        XCTAssertTrue(all.isEmpty)     // those rows were for another time
        await model.find(minutes: 60)
        XCTAssertEqual(model.paid.first?.paidMinutes, 30)
        model.arrive(at: at(30, 23, 30))
        await model.find(minutes: 60)
        XCTAssertEqual(model.free.first?.stay, "Pay from 8:30am Thu")  // "tomorrow" would be Wednesday, read on Tuesday
        clock = at(30, 23, 45)
        await model.find(minutes: 60)
        XCTAssertNil(model.arrival)    // it has come
        XCTAssertEqual(model.free.first?.stay, "Pay from 8:30am tomorrow")
    }

    func testWhereThereIsNoDataItSaysSo() async {
        model.startAfresh(near: .init(coordinate: CLLocationCoordinate2D(latitude: 52.2, longitude: 0.12), title: "Cambridge"))
        await model.find(minutes: 120)
        XCTAssertEqual(model.error?.hasPrefix("CanPark has no parking data around there."), true)
    }

    func testTheCongestionChargeIsForTheDateOfTheStay() async {
        let soho = here.moved(-2900, towards: 0)
        data.bays = [bay(1, "Soho Street", -2950)]
        model.startAfresh(near: .init(coordinate: soho, title: "Soho"))
        await model.find(minutes: 60)
        XCTAssertEqual(model.congestion, "No Congestion Charge for these times")     // it doesn't run between Christmas and New Year
        model.arrive(at: at(29, 11).addingTimeInterval(7 * 86400))
        await model.find(minutes: 60)
        XCTAssertEqual(model.congestion?.hasSuffix("Congestion Charge") == true || model.congestion == "Congestion Charge applies", true)
        model.arrive(at: ParkedText.london.date(from: DateComponents(year: 2027, month: 1, day: 5, hour: 6, minute: 30)))
        await model.find(minutes: 60)
        XCTAssertEqual(model.congestion?.hasSuffix("if you leave at 7:30am"), true)
    }

    // MARK: Coming back to the list

    func testTheListStaysUpForACoupleOfMinutes() async {
        data.bays = [bay(1, "First", 10), bay(2, "Second", 50)]
        var up = 0
        place.onAsk = { [unowned self] in up = all.count }
        await model.find(minutes: 60)
        XCTAssertEqual(up, 0)
        clock = clock.addingTimeInterval(60)
        await model.find(minutes: 60); XCTAssertEqual(up, 2)
        XCTAssertFalse(model.isSettling)     // the same rows, so nothing has moved
        await model.find(minutes: 30); XCTAssertEqual(up, 0)
        clock = clock.addingTimeInterval(180)
        await model.find(minutes: 30); XCTAssertEqual(up, 0)
        model.driving(to: model.paid[0])
        await model.find(minutes: 30); XCTAssertEqual(up, 0)
        XCTAssertEqual(model.paid.map(\.street), ["Second", "First"])
    }

    func testRowsThatChangePlacesArentTappableForAMoment() async {
        data.bays = [bay(1, "First", 50)]
        await model.find(minutes: 60)
        data.bays.append(bay(2, "Closer", 10))
        await model.find(minutes: 60)
        XCTAssertEqual(model.paid.map(\.street), ["Closer", "First"])
        XCTAssertTrue(model.isSettling)
    }

    func testAFullListIsntSwappedForWhatsLeftWithoutAConnection() async {
        data.streets = [street("Zone Street", 100)]; data.bays = [bay(1, "Bay Street", 50)]
        await model.find(minutes: 60)
        data.streets = nil
        await model.find(minutes: 60)
        XCTAssertEqual(all.count, 2); XCTAssertFalse(model.isMissingStreets)
        clock = clock.addingTimeInterval(300)
        await model.find(minutes: 60)
        XCTAssertEqual(all.count, 1); XCTAssertTrue(model.isMissingStreets)
    }

    func testStreetsThatPartlyLoadAreListedAndSaidToBePartial() async {
        data.streets = [street("Zone Street", 100)]; data.missing = 2
        await model.find(minutes: 60)
        XCTAssertEqual(model.paid.map(\.street), ["Zone Street"])     // still there after looking further out
        XCTAssertTrue(model.isMissingStreets); XCTAssertNil(model.error)
        data.missing = 0
        await model.find(minutes: 60)
        XCTAssertFalse(model.isMissingStreets)
        XCTAssertTrue(model.isSettling)     // the warning above the rows has gone, so they moved
        data.streets = [street("Unclear", 100, rule: "nowhere:Z")]; data.missing = 1
        clock = clock.addingTimeInterval(300)
        await model.find(minutes: 60)
        XCTAssertEqual(model.error?.hasPrefix("Some streets around you couldn’t load"), true)
    }

    func testTheMapMovesOnceAHunt() async {
        XCTAssertTrue(model.shouldShow(here))
        XCTAssertFalse(model.shouldShow(here.moved(100, towards: 90)))
        XCTAssertTrue(model.shouldShow(here.moved(2000, towards: 90)))     // a drive went somewhere else
        model.startAfresh()
        XCTAssertTrue(model.shouldShow(here.moved(2000, towards: 90)))
    }

    func testFindingParkingOnTheRoadForgetsThePlaceButNotTheHunt() async {
        data.bays = [bay(1, "First", 10)]
        model.startAfresh(near: .init(coordinate: here, title: "The Forum"))
        await model.find(minutes: 60)
        model.driving(to: model.paid[0])
        model.lookAroundPhone()
        XCTAssertNil(model.destination); XCTAssertEqual(model.tried.count, 1)
    }

    func testPricesFromTheCouncilsWords() {
        let camden = "EV: £4.05 / 1: £4.87 (AQ surcharge: Petrol: £1.21 / Diesel: £2.43) / 2: £6.33(AQ surcharge: Petrol: £1.58 / Diesel: £3.17)"
        XCTAssertEqual(BayText.hourlyRate(camden)?.min, 4.05)
        XCTAssertEqual(BayText.hourlyRate(camden)?.max ?? 0, 9.5, accuracy: 0.001)
        XCTAssertNil(BayText.hourlyRate("See the machine"))
        XCTAssertEqual(NearbyParking.text(HourlyRate(min: 8.1, max: 19)), "£8.10–£19")
        XCTAssertEqual(NearbyParking.text(HourlyRate(min: 4.25, max: nil)), "from £4.25")
    }

    /// The list says what the street's own page says.
    func testPricesAreForTheDriversCar() async throws {
        data.streets = [street("A Road", 40)]
        let car = CarFacts(fuel: "PETROL", firstUsed: "2015-03", co2: 130)
        let any = NearbyModel(rules: rules, data: data, location: place, now: { at(29, 12) }), mine = NearbyModel(rules: rules, data: data, location: place, now: { at(29, 12) })
        await any.find(minutes: 60); await mine.find(minutes: 60, car: car)
        let general = try XCTUnwrap(any.paid.first), own = try XCTUnwrap(mine.paid.first)
        XCTAssertFalse(general.isForCar); XCTAssertTrue(own.isForCar)
        XCTAssertEqual(own.rate, rules.tariff(ruleKey: "hf:E", car: car)?.rate)
        XCTAssertNotEqual(own.rate, general.rate)
    }

    // MARK: Quick enough for the main thread

    /// Counts the week-long plans asked for: each is a run of JavaScript on the main thread.
    private final class Counting: RulesProviding {
        var plans = 0, status = ParkingStatus.free
        func moment(for date: Date) -> ParkingMoment { ParkingMoment(day: 2, minutes: 720) }
        func statuses(at moment: ParkingMoment) -> [String: ParkingStatus] { Dictionary(uniqueKeysWithValues: (0..<400).map { ("hf:\($0)", status) }) }
        func card(for selection: MapSelection, at moment: ParkingMoment) -> ParkingCard { ParkingCard(title: "", status: status, statusText: "", rows: []) }
        func hasEventDays(ruleKey: String) -> Bool { false }
        func congestion(at date: Date) -> CongestionStatus { CongestionStatus(isCharging: false, text: "") }
        func isInCongestionZone(_ c: CLLocationCoordinate2D) -> Bool { false }
        func rate(ruleKey: String) -> HourlyRate? { HourlyRate(min: 4, max: 4) }
        func stay(ruleKey: String?, isLine: Bool, maxStayMin: Int?, usesRuleMaxStay: Bool, from start: Date) -> (start: ParkedKind, steps: [ParkedStep]) {
            plans += 1
            return (status == .free ? .free : .pay, [])
        }
    }

    func testPlansAreOnlyWorkedOutForAboutTheRowsShown() async {
        let counting = Counting()
        func find(near place: Bool) async -> NearbyModel {
            counting.plans = 0
            let model = NearbyModel(rules: counting, data: data, location: self.place, now: { at(29, 12) })
            if place { model.startAfresh(near: .init(coordinate: here, title: "The Forum")) }
            await model.find(minutes: 60)
            return model
        }
        // Free on arriving can still turn paid, so with nothing paid yet the search goes on, but only once a rule.
        data.streets = (0..<400).map { street("Street \($0)", Double($0), rule: "hf:\($0 % 8)") }
        let free = await find(near: true)
        XCTAssertEqual(free.free.map(\.street), (0..<5).map { "Street \($0)" })
        XCTAssertLessThan(counting.plans, 11)
        // Four hundred streets, every one with a rule of its own.
        data.streets = (0..<400).map { street("Street \($0)", Double($0), rule: "hf:\($0)") }
        counting.status = .ctrl
        let paid = await find(near: true)
        XCTAssertEqual(paid.paid.map(\.street), (0..<5).map { "Street \($0)" })
        XCTAssertLessThan(counting.plans, 11)
        // Near the phone the cheapest is wanted, so every rule counts, but only once however many streets share it.
        data.streets = (0..<400).map { street("Street \($0)", Double($0), rule: "hf:\($0 % 8)") }
        let cheapest = await find(near: false)
        XCTAssertEqual(cheapest.paid.count, 5)
        XCTAssertLessThan(counting.plans, 11)
        // Nothing here can be parked on, so there's nothing to plan.
        counting.status = .permit
        _ = await find(near: true)
        XCTAssertEqual(counting.plans, 0)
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

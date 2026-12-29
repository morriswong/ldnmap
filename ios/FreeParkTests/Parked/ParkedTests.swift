import CoreLocation
import XCTest

private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date {
    ParkedText.london.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
}

/// Expected times come from the council hours in rules.json and the bays' own data, worked out by hand.
@MainActor final class ParkedStayTests: XCTestCase {
    private let rules = RulesEngine()
    private func stay(_ key: String, line: Bool = false, max: Int? = nil, zone: Bool = false, _ from: Date) -> (start: ParkedKind, steps: [ParkedStep]) {
        rules.stay(ruleKey: key, isLine: line, maxStayMin: max, usesRuleMaxStay: zone, from: from)
    }
    private func bayRule(_ hours: String, permit: Bool) throws -> String {
        let url = try XCTUnwrap(BayStore.folder?.appendingPathComponent("index.json"))
        let all = try XCTUnwrap((try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])?["rules"] as? [String: [String: Any]])
        return try XCTUnwrap(all.first { $0.value["hours"] as? String == hours && ($0.value["permitOnly"] as? Bool ?? false) == permit && $0.value["borough"] as? String == "camden" }?.key)
    }

    // hf:E: every day 8:30am to 11pm, 90 minutes.
    func testOvernightEndsAtNextMorningsMaxStay() {
        let s = stay("hf:E", zone: true, at(2026, 12, 29, 23, 30))
        XCTAssertEqual(s.start, .free)
        XCTAssertEqual(s.steps, [.init(date: at(2026, 12, 30, 8, 30), kind: .pay), .init(date: at(2026, 12, 30, 10), kind: .maxStay)])
    }
    func testShortPaidRunBeforeFreeTimeIsNotMaxStay() {
        let s = stay("hf:E", zone: true, at(2026, 12, 29, 22))
        XCTAssertEqual(s.start, .pay)
        XCTAssertEqual(s.steps.first, .init(date: at(2026, 12, 29, 23), kind: .free))
    }
    func testBankHolidayLaterInTheStayCounts() {
        // New Year's Day is free in Hammersmith & Fulham, so nothing starts until Saturday the 2nd.
        let s = stay("hf:E", zone: true, at(2026, 12, 31, 23, 30))
        XCTAssertEqual(s.steps.first, .init(date: at(2027, 1, 2, 8, 30), kind: .pay))
    }
    func testPermitBay() throws {
        let key = try bayRule("mon-fri 10:00-12:00", permit: true)
        XCTAssertEqual(stay(key, at(2026, 12, 29, 20)).steps, [.init(date: at(2026, 12, 30, 10), kind: .permit)])
        XCTAssertEqual(stay(key, at(2026, 12, 29, 11)).start, .permit)
        XCTAssertEqual(stay(key, at(2026, 12, 29, 11)).steps, [])
        // The data doesn't say whether New Year's Day counts: check, don't guess.
        XCTAssertEqual(stay(key, at(2026, 12, 31, 20)).steps, [.init(date: at(2027, 1, 1, 10), kind: .check)])
        // Over a weekend.
        XCTAssertEqual(stay(key, at(2027, 1, 8, 13)).steps, [.init(date: at(2027, 1, 11, 10), kind: .permit)])
    }
    func testYellowLineMeansNoParking() throws {
        let key = try bayRule("mon-fri 08:30-18:30", permit: false)
        XCTAssertEqual(stay(key, line: true, at(2026, 12, 29, 20)).steps, [.init(date: at(2026, 12, 30, 8, 30), kind: .noParking)])
    }
    func testNoRuleAndUnknownRule() {
        XCTAssertEqual(rules.stay(ruleKey: nil, isLine: false, maxStayMin: nil, usesRuleMaxStay: false, from: at(2026, 12, 29, 9)).start, .noParking)
        let s = stay("nowhere:Z", at(2026, 12, 29, 9))
        XCTAssertEqual(s.start, .check); XCTAssertEqual(s.steps, [])
    }
    func testClocksGoingForward() {
        // Sunday 28 March 2027 loses an hour; 8:30 is still 8:30 on the wall.
        XCTAssertEqual(stay("hf:E", zone: true, at(2027, 3, 27, 23, 30)).steps.first, .init(date: at(2027, 3, 28, 8, 30), kind: .pay))
    }
}

final class ParkedCarTests: XCTestCase {
    private func car(_ rules: [ParkedStep], start: ParkedKind = .free, ticket: Date? = nil) -> ParkedCar {
        ParkedCar(latitude: 51.5, longitude: -0.1, place: "Rosslyn Hill", parkedAt: at(2026, 12, 29, 20), start: start, rules: rules, ticketEnds: ticket)
    }
    func testWords() {
        let now = at(2026, 12, 29, 20)
        XCTAssertEqual(ParkedText.when(at(2026, 12, 29, 22, 30), from: now), "10:30pm")
        XCTAssertEqual(ParkedText.when(at(2026, 12, 30, 0), from: now), "midnight tonight")
        XCTAssertEqual(ParkedText.when(at(2026, 12, 30, 8, 30), from: now), "8:30am tomorrow")
        XCTAssertEqual(ParkedText.when(at(2027, 1, 4, 9), from: now), "9am Mon")
        let c = car([.init(date: at(2026, 12, 30, 10), kind: .permit)])
        XCTAssertEqual(c.headline(at: now), "Move by 10am tomorrow")
        XCTAssertEqual(c.nowText(at: now), "Free now")
        XCTAssertEqual(c.headline(at: at(2026, 12, 30, 10)), "Time to move your car")
        XCTAssertEqual(car([.init(date: at(2026, 12, 29, 23), kind: .free)], start: .pay).headline(at: now), "Pay until 11pm")
        XCTAssertEqual(WhenToMoveIntent.answer(c, now: now), "Rosslyn Hill: Move by 10am tomorrow. It’s permit holders only after that. Always check the sign.")
    }
    func testTicketCoversPaidHoursButNotPermitHours() {
        let rules = [ParkedStep(date: at(2026, 12, 30, 8, 30), kind: .pay), ParkedStep(date: at(2026, 12, 30, 10), kind: .permit)]
        XCTAssertEqual(car(rules, ticket: at(2026, 12, 30, 9, 30)).steps.map(\.kind), [.ticket, .permit])
        XCTAssertEqual(car(rules, ticket: at(2026, 12, 30, 11)).steps.map(\.kind), [.permit, .ticket])
        XCTAssertEqual(car([], start: .pay, ticket: at(2026, 12, 29, 22)).nowText(at: at(2026, 12, 29, 21)), "Paid for now")
    }
    func testAlerts() {
        let step = ParkedStep(date: at(2026, 12, 30, 10), kind: .permit)
        let all = ParkedAlertPlan.alerts(for: car([step]), now: at(2026, 12, 29, 20))
        XCTAssertEqual(all.map(\.date), [at(2026, 12, 30, 9, 30), at(2026, 12, 30, 9, 50)])
        XCTAssertEqual(all[0].title, "Move by 10am")     // said on the day, so not "tomorrow"
        XCTAssertEqual(ParkedAlertPlan.alerts(for: car([step]), now: at(2026, 12, 30, 9, 55)).map(\.date), [step.date])
        XCTAssertEqual(ParkedAlertPlan.alerts(for: car([step]), now: at(2026, 12, 30, 10, 5)), [])
        XCTAssertEqual(ParkedAlertPlan.alerts(for: car([.init(date: step.date, kind: .free)]), now: at(2026, 12, 29, 20)), [])
        var off = car([step]); off.alertsOn = false
        XCTAssertEqual(ParkedAlertPlan.alerts(for: off, now: at(2026, 12, 29, 20)), [])
    }
    @MainActor func testCountdownOnlyWithinEightHours() {
        let c = car([.init(date: at(2026, 12, 30, 10), kind: .permit)])
        XCTAssertFalse(ParkedLiveActivity.isWorthShowing(c, now: at(2026, 12, 29, 20)))
        XCTAssertTrue(ParkedLiveActivity.isWorthShowing(c, now: at(2026, 12, 30, 7)))
        XCTAssertFalse(ParkedLiveActivity.isWorthShowing(c, now: at(2026, 12, 30, 10)))
    }
}

@MainActor final class ParkedModelTests: XCTestCase {
    private final class Store: ParkedCarStoring, @unchecked Sendable {
        var car: ParkedCar?; var works = true
        func load() -> ParkedCar? { car }
        func save(_ c: ParkedCar?) -> Bool { if works { car = c }; return works }
    }
    private final class Place: ParkedLocating {
        var result: Result<CLLocationCoordinate2D, Error> = .success(.init(latitude: 51.5399, longitude: -0.1347))
        var hold: CheckedContinuation<Void, Never>?; var holds = false
        func current() async throws -> CLLocationCoordinate2D {
            if holds { await withCheckedContinuation { hold = $0 } }
            return try result.get()
        }
    }
    private final class Alerts: ParkedAlerting {
        var allowed = true, set: [ParkedAlert] = []
        func allow() async -> Bool { allowed }
        func isDenied() async -> Bool { !allowed }
        func set(_ a: [ParkedAlert]) async { set = a }
    }
    private final class Display: ParkedShowing { var shown: [ParkedCar?] = []; func show(_ c: ParkedCar?) async { shown.append(c) } }
    private final class Data: ParkingDataProviding, @unchecked Sendable {
        var bays: [BayFeature] = []
        func loadZones() async throws -> [ZoneFeature] { try await ParkingStore().loadZones() }
        func loadCongestionZone() async throws -> [[[CLLocationCoordinate2D]]] { [] }
        func streets(in box: GeoBox) async throws -> [StreetFeature] { throw URLError(.notConnectedToInternet) }
        func bays(in box: GeoBox) async -> [BayFeature] { bays }
    }
    private let store = Store(), place = Place(), alerts = Alerts(), display = Display(), data = Data(), rules = RulesEngine()
    private lazy var model = ParkedModel(rules: rules, data: data, store: store, location: place, alerts: alerts, display: display, clock: { at(2026, 12, 29, 20) })

    private func bay(_ id: Int, _ kind: String, metresNorth: Double, rule: String?) -> BayFeature {
        let lat = 51.5399 + metresNorth / 111_200
        let line = [CLLocationCoordinate2D(latitude: lat, longitude: -0.1349), .init(latitude: lat, longitude: -0.1345)]
        return BayFeature(id: id, borough: "camden", kind: kind, ruleKey: rule, street: "Test Street", zone: "CA-F", hours: nil, maxStayMin: nil, noReturnMin: nil,
                          price: nil, payCode: nil, text: nil, asOf: nil, source: "x", lines: [line], box: GeoBox(west: -0.1349, south: lat, east: -0.1345, north: lat))
    }

    func testParkingOfflineUsesTheZone() async {
        await model.parkHere()
        XCTAssertNotNil(store.car); XCTAssertTrue(store.car!.place.hasPrefix("Zone "))
        XCTAssertFalse(alerts.set.isEmpty); XCTAssertEqual(display.shown.last??.place, store.car?.place)
        XCTAssertFalse(model.isSaving)
    }
    func testNearestUsableBayThenACorrection() async {
        data.bays = [bay(1, "double_yellow", metresNorth: 1, rule: nil), bay(2, "paid", metresNorth: 6, rule: "hf:E"), bay(3, "disabled", metresNorth: 50, rule: nil)]
        await model.parkHere()
        XCTAssertEqual(model.spots.map(\.id), ["bay-2", "bay-1"])
        XCTAssertEqual(store.car?.start, .pay)
        await model.choose(model.spots[1])
        XCTAssertEqual(store.car?.start, .noParking); XCTAssertEqual(alerts.set, [])
    }
    func testMoved() async {
        await model.parkHere(); await model.moved()
        XCTAssertNil(store.car); XCTAssertNil(model.car); XCTAssertEqual(alerts.set, []); XCTAssertEqual(display.shown.last, .some(nil))
    }
    func testFailuresSaveNothingAndSayWhy() async {
        for e in [ParkedLocationError.denied, .tooVague, .none] {
            place.result = .failure(e)
            await model.parkHere()
            XCTAssertNil(store.car); XCTAssertNotNil(model.error); XCTAssertEqual(model.needsSettings, e == .denied)
        }
        place.result = .success(.init(latitude: 51.5399, longitude: -0.1347)); store.works = false
        await model.parkHere()
        XCTAssertNil(model.car); XCTAssertNotNil(model.error)
    }
    func testClosingTheSheetStopsALateSave() async {
        place.holds = true
        let run = Task { await model.parkHere() }
        while place.hold == nil { await Task.yield() }
        model.stopLooking()
        place.hold?.resume()
        await run.value
        XCTAssertNil(store.car); XCTAssertFalse(model.isSaving)
    }
    func testAlertsRefusedIsShown() async {
        alerts.allowed = false
        await model.parkHere()
        XCTAssertTrue(model.alertsDenied)
    }
}

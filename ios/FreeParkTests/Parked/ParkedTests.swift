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
    private func car(_ rules: [ParkedStep], start: ParkedKind = .free, reminder: ParkedReminder = .automatic) -> ParkedCar {
        ParkedCar(latitude: 51.5, longitude: -0.1, place: "Rosslyn Hill", parkedAt: at(2026, 12, 29, 20), start: start, rules: rules, reminder: reminder)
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
        // Paying: the council's pay app times the session, so this is a fact under the headline, not the headline itself.
        let paying = car([.init(date: at(2026, 12, 29, 23), kind: .free)], start: .pay)
        XCTAssertEqual(paying.headline(at: now), "Pay to park now")
        XCTAssertEqual(paying.detail(at: now), "Free from 11pm.")
        XCTAssertEqual(WhenToMoveIntent.answer(c, now: now), "Rosslyn Hill: Move by 10am tomorrow. It’s permit holders only after that. Always check the sign.")
    }
    func testOwnTimeCoversPaidHoursButNotPermitHours() {
        let rules = [ParkedStep(date: at(2026, 12, 30, 8, 30), kind: .pay), ParkedStep(date: at(2026, 12, 30, 10), kind: .permit)]
        XCTAssertEqual(car(rules, reminder: .own(at(2026, 12, 30, 9, 30))).steps.map(\.kind), [.ticket, .permit])
        XCTAssertEqual(car(rules, reminder: .own(at(2026, 12, 30, 11))).steps.map(\.kind), [.permit, .ticket])
        XCTAssertEqual(car([], start: .pay, reminder: .own(at(2026, 12, 29, 22))).nowText(at: at(2026, 12, 29, 21)), "Paid for now")
    }
    func testAlerts() {
        let step = ParkedStep(date: at(2026, 12, 30, 10), kind: .permit)
        let all = ParkedAlertPlan.alerts(for: car([step]), now: at(2026, 12, 29, 20))
        XCTAssertEqual(all.map(\.date), [at(2026, 12, 30, 9, 30), at(2026, 12, 30, 9, 50)])
        XCTAssertEqual(all[0].title, "Move by 10am")     // said on the day, so not "tomorrow"
        XCTAssertEqual(ParkedAlertPlan.alerts(for: car([step]), now: at(2026, 12, 30, 9, 55)).map(\.date), [step.date])
        XCTAssertEqual(ParkedAlertPlan.alerts(for: car([step]), now: at(2026, 12, 30, 10, 5)), [])
        XCTAssertEqual(ParkedAlertPlan.alerts(for: car([.init(date: step.date, kind: .free)]), now: at(2026, 12, 29, 20)), [])
        // A paid bay's own longest stay isn't alerted on either: the driver already set that time themselves.
        XCTAssertEqual(ParkedAlertPlan.alerts(for: car([.init(date: step.date, kind: .maxStay)], start: .pay), now: at(2026, 12, 29, 20)), [])
        XCTAssertEqual(ParkedAlertPlan.alerts(for: car([step], reminder: .off), now: at(2026, 12, 29, 20)), [])
    }
    @MainActor func testCountdownOnlyWithinEightHours() {
        let c = car([.init(date: at(2026, 12, 30, 10), kind: .permit)])
        XCTAssertFalse(ParkedLiveActivity.isWorthShowing(c, now: at(2026, 12, 29, 20)))
        XCTAssertTrue(ParkedLiveActivity.isWorthShowing(c, now: at(2026, 12, 30, 7)))
        XCTAssertFalse(ParkedLiveActivity.isWorthShowing(c, now: at(2026, 12, 30, 10)))
    }
}

/// `deadline(after:)` is the one place the page, alerts, widgets, Live Activity and Siri all read the
/// timer from. Each case the owner needs managed clearly, worked through and checked here.
final class ParkedDeadlineTests: XCTestCase {
    private func car(_ rules: [ParkedStep], start: ParkedKind = .free, reminder: ParkedReminder = .automatic) -> ParkedCar {
        ParkedCar(latitude: 51.5, longitude: -0.1, place: "Rosslyn Hill", parkedAt: at(2026, 12, 29, 20), start: start, rules: rules, reminder: reminder)
    }
    func testFreeAllDay() {
        let c = car([]), now = at(2026, 12, 29, 20)
        XCTAssertNil(c.deadline(after: now)); XCTAssertNil(c.detail(at: now))
        XCTAssertEqual(c.headline(at: now), "Free now")
    }
    func testPayingNowSaysWhenItsFreeInsteadOfCountingDown() {
        let c = car([.init(date: at(2026, 12, 29, 23), kind: .free)], start: .pay), now = at(2026, 12, 29, 20)
        XCTAssertNil(c.deadline(after: now))
        XCTAssertEqual(c.headline(at: now), "Pay to park now")
        XCTAssertEqual(c.detail(at: now), "Free from 11pm.")
    }
    func testPayingBaysLongestStayIsAFactNotACountdown() {
        // Parked while already paying, with a 2-hour cap that comes sooner than anything else.
        let c = car([.init(date: at(2026, 12, 29, 22), kind: .maxStay)], start: .pay), now = at(2026, 12, 29, 20)
        XCTAssertNil(c.deadline(after: now))
        XCTAssertEqual(c.detail(at: now), "Up to 2 hours, until 10pm.")
        // No advance warning was given for it, but once it's passed the truth is still plain.
        XCTAssertEqual(c.headline(at: at(2026, 12, 29, 22, 1)), "Time to move your car")
    }
    func testPermitLaterStillCountsWhilePaying() {
        // Paid, then permit holders only: nothing the pay app times in between, so this still counts down.
        let c = car([.init(date: at(2026, 12, 30, 18, 30), kind: .permit)], start: .pay)
        XCTAssertEqual(c.deadline(after: at(2026, 12, 29, 20))?.kind, .permit)
        XCTAssertEqual(c.headline(at: at(2026, 12, 29, 20)), "Move by 6:30pm tomorrow")
    }
    func testPaidHoursReturningAfterAFreeNightCountOnlyOnceItsFree() {
        let free = at(2026, 12, 29, 18), paysAgain = at(2026, 12, 30, 8)
        let c = car([.init(date: free, kind: .free), .init(date: paysAgain, kind: .pay)], start: .pay)
        XCTAssertNil(c.deadline(after: at(2026, 12, 29, 15)))                          // still paying: not shown yet
        XCTAssertEqual(c.deadline(after: at(2026, 12, 29, 18, 30))?.date, paysAgain)   // free now: counts down to tomorrow's pay
        // Its alert is set in advance regardless, so it isn't missed while the countdown is hidden.
        let alerts = ParkedAlertPlan.alerts(for: c, now: at(2026, 12, 29, 15))
        XCTAssertTrue(alerts.contains { $0.date == paysAgain.addingTimeInterval(-1800) })
    }
    func testUnknownHoursCountDownLikeAMustMoveTime() {
        let c = car([.init(date: at(2026, 12, 30, 9), kind: .check)], start: .pay)
        XCTAssertEqual(c.deadline(after: at(2026, 12, 29, 20))?.kind, .check)
    }
    func testOwnTimeSet() {
        let own = at(2026, 12, 30, 9)
        let c = car([.init(date: at(2026, 12, 30, 18, 30), kind: .permit)], start: .pay, reminder: .own(own))
        XCTAssertEqual(c.deadline(after: at(2026, 12, 29, 20))?.date, own)      // someone paying can still choose their own time
        XCTAssertEqual(c.headline(at: at(2026, 12, 29, 20)), "Move by 9am tomorrow")
        XCTAssertTrue(c.mustMove(at: own.addingTimeInterval(60)))              // once it passes, it's time to act
    }
    func testOffHasNoDeadlineOrAlertsButStillTellsTheTruth() {
        let c = car([.init(date: at(2026, 12, 30, 10), kind: .permit)], reminder: .off)
        XCTAssertNil(c.deadline(after: at(2026, 12, 29, 20)))
        XCTAssertEqual(ParkedAlertPlan.alerts(for: c, now: at(2026, 12, 29, 20)), [])
        XCTAssertEqual(c.headline(at: at(2026, 12, 30, 10)), "Time to move your car")   // still true once it happens
    }
    func testDeadlinePassedMeansMustMove() {
        let c = car([.init(date: at(2026, 12, 30, 10), kind: .permit)])
        XCTAssertNil(c.deadline(after: at(2026, 12, 30, 10)))
        XCTAssertTrue(c.mustMove(at: at(2026, 12, 30, 10)))
    }
}

/// A car saved by the build before the Reminder group (separate "My ticket ends" and alerts switches) must
/// still load, as `ParkedReminder`.
final class ParkedCarMigrationTests: XCTestCase {
    private struct LegacyCar: Codable {
        var latitude, longitude: Double
        var place: String
        var area: String?
        var parkedAt: Date
        var start: ParkedKind
        var rules: [ParkedStep]
        var ticketEnds: Date?
        var alertsOn = true
        var hasEventDays = false
    }
    private func decode(_ legacy: LegacyCar) throws -> ParkedCar { try JSONDecoder().decode(ParkedCar.self, from: JSONEncoder().encode(legacy)) }

    func testAlertsOffBecomesReminderOff() throws {
        let legacy = LegacyCar(latitude: 51.55, longitude: -0.17, place: "Rosslyn Hill", parkedAt: at(2026, 12, 29, 20), start: .pay,
                               rules: [.init(date: at(2026, 12, 30, 10), kind: .permit)], ticketEnds: nil, alertsOn: false)
        let car = try decode(legacy)
        XCTAssertEqual(car.reminder, .off); XCTAssertEqual(car.place, "Rosslyn Hill"); XCTAssertEqual(car.rules, legacy.rules)
    }
    func testTicketEndsBecomesOwnTime() throws {
        let ends = at(2026, 12, 30, 9, 30)
        let legacy = LegacyCar(latitude: 51.55, longitude: -0.17, place: "Rosslyn Hill", parkedAt: at(2026, 12, 29, 20), start: .pay,
                               rules: [.init(date: at(2026, 12, 30, 10), kind: .permit)], ticketEnds: ends, alertsOn: true)
        XCTAssertEqual(try decode(legacy).reminder, .own(ends))
    }
    func testNeitherBecomesAutomatic() throws {
        let legacy = LegacyCar(latitude: 51.55, longitude: -0.17, place: "Rosslyn Hill", parkedAt: at(2026, 12, 29, 20), start: .free,
                               rules: [], ticketEnds: nil, alertsOn: true)
        XCTAssertEqual(try decode(legacy).reminder, .automatic)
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

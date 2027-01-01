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
    private func bayRule(_ hours: String, permit: Bool, neverControlled: Bool = false) throws -> String {
        let url = try XCTUnwrap(BayStore.folder?.appendingPathComponent("index.json"))
        let all = try XCTUnwrap((try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])?["rules"] as? [String: [String: Any]])
        return try XCTUnwrap(all.first { $0.value["hours"] as? String == hours && ($0.value["permitOnly"] as? Bool ?? false) == permit && $0.value["borough"] as? String == "camden"
            && ($0.value["periods"] as? [Any])?.isEmpty == neverControlled }?.key)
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
    /// "1 or 2 hours" is a limit, though which bay has which isn't known.
    func testALimitInWordsThatNameSeveralIsTheShortest() {
        for (words, minutes) in [("1 or 2 hours", 60), ("4 or 10 hours", 240), ("1, 2 or 4 hours", 60), ("30 minutes or 2 hours", 30),
                                 ("6 hours in the new pay and display bays on parts of these roads; 2 hours in other bays", 120)] {
            XCTAssertEqual(ParkedPlan.shortestStay(words), minutes, words)
        }
        XCTAssertNil(ParkedPlan.shortestStay("no limit"))
        let morning = at(2026, 12, 30, 8, 30)
        XCTAssertEqual(stay("wandsworth:A1", zone: true, at(2026, 12, 29, 20)).steps, [.init(date: morning, kind: .pay), .init(date: at(2026, 12, 30, 9, 30), kind: .maxStay)])
        XCTAssertEqual(stay("hf:H-long", zone: true, at(2026, 12, 29, 23)).steps, [.init(date: morning, kind: .pay), .init(date: at(2026, 12, 30, 10, 30), kind: .maxStay)])
    }
    /// Pancras Road's drop-off bays: free at any time, for 2 minutes.
    func testAFreeBaysLimitCountsWhileItsFreeAndAPaidOnesDoesnt() throws {
        func bay(_ kind: String, _ rule: String, max: Int?) -> BayFeature {
            BayFeature(id: 1, borough: "camden", kind: kind, ruleKey: rule, street: "Pancras Road", zone: "CA-G", hours: nil, maxStayMin: max, noReturnMin: nil, price: nil,
                       payCode: nil, text: nil, asOf: nil, source: "x", lines: [[.init(latitude: 51.5399, longitude: -0.1349), .init(latitude: 51.5399, longitude: -0.1345)]],
                       box: GeoBox(west: -0.1349, south: 51.5399, east: -0.1345, north: 51.5399))
        }
        let now = at(2026, 12, 29, 20), free = try bayRule("at any time", permit: false, neverControlled: true), paid = try bayRule("mon-fri 08:30-18:30", permit: false)
        let short = ParkedSpots.spot(bay("free", free, max: 2), rules: rules, now: now)
        XCTAssertEqual(short.start, .free); XCTAssertEqual(short.steps, [.init(date: now.addingTimeInterval(120), kind: .maxStay)])
        XCTAssertEqual(ParkedSpots.spot(bay("free", free, max: nil), rules: rules, now: now).steps, [])
        XCTAssertEqual(ParkedSpots.spot(bay("paid", paid, max: 60), rules: rules, now: now).steps,
                       [.init(date: at(2026, 12, 30, 8, 30), kind: .pay), .init(date: at(2026, 12, 30, 9, 30), kind: .maxStay)])
        // The limit is up before the paid hours start, or only once it's free again after them.
        let day = [ParkedStep(date: at(2026, 12, 30, 8, 30), kind: .pay), ParkedStep(date: at(2026, 12, 30, 9), kind: .free)]
        XCTAssertEqual(ParkedPlan.limitingFree((.pay, [day[1]]), from: at(2026, 12, 30, 8, 30), maxStayMin: 60).steps, [day[1], .init(date: at(2026, 12, 30, 10), kind: .maxStay)])
        XCTAssertEqual(ParkedPlan.limitingFree((.free, day), from: now, maxStayMin: 60).steps, [.init(date: at(2026, 12, 29, 21), kind: .maxStay)])
        func found(_ max: Int?) -> Int {
            let near = NearbyParking.near(.init(latitude: 51.5399, longitude: -0.1347), within: 100, minutes: 480, bays: [bay("free", free, max: max)], streets: [], rules: rules, now: now)
            return near.free.count + near.paid.count
        }
        XCTAssertEqual(found(2), 0); XCTAssertEqual(found(nil), 1)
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
    /// "Time to move your car" on its own doesn't say why, or that it may be an old spot.
    func testOnceTimeIsUpItSaysWhyAndSinceWhen() {
        let c = car([.init(date: at(2026, 12, 30, 10), kind: .permit)])
        XCTAssertNil(c.overdue(at: at(2026, 12, 30, 9, 59)))
        XCTAssertEqual(c.overdue(at: at(2026, 12, 30, 13)), "Permit holders only from 10am.")
        XCTAssertEqual(c.overdue(at: at(2026, 12, 31, 9)), "Permit holders only from 10am yesterday.")
        XCTAssertEqual(c.overdue(at: at(2027, 1, 2, 9)), "Permit holders only from 10am on Wed.")
        XCTAssertEqual(c.overdue(at: at(2027, 1, 8, 9)), "Permit holders only from 10am on 30 Dec.")
        XCTAssertEqual(car([.init(date: at(2026, 12, 29, 22), kind: .maxStay)], start: .pay).overdue(at: at(2026, 12, 29, 23)), "The longest stay here ended at 10pm.")
        XCTAssertEqual(car([], reminder: .own(at(2026, 12, 29, 22))).overdue(at: at(2026, 12, 29, 23)), "You chose 10pm.")
        XCTAssertNil(car([.init(date: at(2026, 12, 29, 22), kind: .pay)]).overdue(at: at(2026, 12, 29, 23)))
    }
    /// Free on the last evening known isn't free for ever.
    func testHoursThatHaveRunOutSayCheckNeverFree() {
        let rules = [ParkedStep(date: at(2026, 12, 30, 8, 30), kind: .pay), ParkedStep(date: at(2026, 12, 30, 18, 30), kind: .free)]
        for reminder in [ParkedReminder.automatic, .off] {
            var c = car(rules, reminder: reminder)      // parked on Tuesday the 29th, so known up to the 5th
            XCTAssertEqual(c.headline(at: at(2027, 1, 4, 23)), "Free now")
            XCTAssertEqual(c.headline(at: at(2027, 1, 5, 11)), "Check the sign"); XCTAssertEqual(c.nowKind(at: at(2027, 1, 5, 11)), .check)
            XCTAssertNotNil(c.detail(at: at(2027, 1, 5, 11)))
            XCTAssertFalse(WhenToMoveIntent.answer(c, now: at(2027, 1, 5, 11)).contains("Free"))
            c.isHome = true
            XCTAssertEqual(c.headline(at: at(2027, 1, 5, 11)), "Parked at home")
        }
        XCTAssertEqual(car([], start: .pay).headline(at: at(2027, 1, 5, 11)), "Check the sign")
        // One whose stay has ended has nothing more to know.
        XCTAssertEqual(car([.init(date: at(2026, 12, 30, 10), kind: .permit)]).headline(at: at(2027, 1, 5, 11)), "Time to move your car")
    }
    func testAnOwnTimeCanBeSetHoweverLongTheCarHasBeenThere() {
        let c = car([]), now = at(2027, 1, 20, 9)
        XCTAssertTrue(c.ownTimes(at: now).contains(now.addingTimeInterval(3600))); XCTAssertTrue(c.ownTimes(at: now).contains(at(2027, 1, 27, 8)))
        XCTAssertEqual(c.ownTimes(at: at(2026, 12, 29, 19)).lowerBound, c.parkedAt)     // the clock a little behind
    }
    func testCarryingOnCountsALimitFromWhenThePaidHoursBegan() {
        let began = at(2027, 1, 4, 22)
        var asked: [Date] = []
        let more = ParkedPlan.carryOn(car([.init(date: began, kind: .pay)]), to: at(2027, 1, 12, 0), now: at(2027, 1, 5, 1)) { from in
            asked.append(from)
            return (.pay, [.init(date: from.addingTimeInterval(4 * 3600), kind: .maxStay)])
        }
        XCTAssertEqual(asked, [began]); XCTAssertEqual(more?.rules, [.init(date: began, kind: .pay), .init(date: at(2027, 1, 5, 2), kind: .maxStay)])
        // Not the hours that were saved: nothing is made up from them.
        XCTAssertNil(ParkedPlan.carryOn(car([.init(date: began, kind: .pay)]), to: at(2027, 1, 12, 0), now: began) { _ in (.free, []) })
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
        // Nobody asked to be told to move, so it's only what's changed.
        XCTAssertFalse(c.mustMove(at: at(2026, 12, 30, 10))); XCTAssertTrue(c.hasEnded(at: at(2026, 12, 30, 10)))
        XCTAssertEqual(c.headline(at: at(2026, 12, 30, 10)), "The hours here have changed")
        XCTAssertEqual(c.overdue(at: at(2026, 12, 30, 10)), "Permit holders only from 10am.")
        XCTAssertEqual(WhenToMoveIntent.answer(c, now: at(2026, 12, 30, 11)), "Rosslyn Hill: The hours here have changed. Permit holders only from 10am. Check the sign on the street.")
        XCTAssertEqual(car([.init(date: at(2026, 12, 29, 22), kind: .maxStay)], start: .pay, reminder: .off).headline(at: at(2026, 12, 29, 23)), "The longest stay is over")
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
        XCTAssertFalse(try decode(legacy).needsRules)
    }
}

@MainActor final class ParkedModelTests: XCTestCase {
    private final class Store: ParkedCarStoring, @unchecked Sendable {
        var car: ParkedCar?; var works = true
        func load() -> ParkedCar? { car }
        func save(_ c: ParkedCar?) -> Bool { if works { car = c }; return works }
    }
    private final class Home: HomeStoring, @unchecked Sendable {
        var spot: HomeSpot?; var works = true
        func load() -> HomeSpot? { spot }
        func save(_ s: HomeSpot?) -> Bool { if works { spot = s }; return works }
    }
    private final class Place: ParkedLocating {
        var result: Result<CLLocationCoordinate2D, Error> = .success(.init(latitude: 51.5399, longitude: -0.1347))
        var hold: CheckedContinuation<Void, Never>?; var holds = false
        private(set) var awake = 0
        func stayAwake() -> @MainActor () -> Void { awake += 1; return { self.awake -= 1 } }
        func current() async throws -> CLLocationCoordinate2D {
            if holds { await withCheckedContinuation { hold = $0 } }
            return try result.get()
        }
    }
    private final class Alerts: ParkedAlerting {
        var allowed = true
        var set: [ParkedAlert] = [] { didSet { if !set.isEmpty { timesSet += 1 } } }
        private(set) var timesSet = 0
        func allow() async -> Bool { allowed }
        func isDenied() async -> Bool { !allowed }
        func set(_ a: [ParkedAlert]) async { set = a }
    }
    private final class Display: ParkedShowing { var shown: [ParkedCar?] = []; func show(_ c: ParkedCar?) async { shown.append(c) } }
    /// Holds up the street data, as a poor connection does.
    private actor Gate {
        private var isOpen = false, waiting: CheckedContinuation<Void, Never>?
        func wait() async { if !isOpen { await withCheckedContinuation { waiting = $0 } } }
        func open() { isOpen = true; waiting?.resume(); waiting = nil }
    }
    private final class Data: ParkingDataProviding, @unchecked Sendable {
        var bays: [BayFeature] = [], gate: Gate?
        func loadZones() async throws -> [ZoneFeature] { try await ParkingStore().loadZones() }
        func loadCongestionZone() async throws -> [[[CLLocationCoordinate2D]]] { [] }
        func streets(in box: GeoBox) async throws -> [StreetFeature] { await gate?.wait(); throw URLError(.notConnectedToInternet) }
        func bays(in box: GeoBox) async -> [BayFeature] { bays }
    }
    private let store = Store(), home = Home(), place = Place(), alerts = Alerts(), display = Display(), data = Data(), rules = RulesEngine()
    /// Nothing chosen yet, as on a new phone.
    private let defaults = UserDefaults(suiteName: "ParkedModelTests-" + UUID().uuidString)!
    private lazy var model = ParkedModel(rules: rules, data: data, store: store, homeStore: home, location: place, alerts: alerts, display: display, defaults: defaults, clock: { self.time })
    private var time = at(2026, 12, 29, 20)

    private func bay(_ id: Int, _ kind: String, metresNorth: Double, rule: String?) -> BayFeature {
        let lat = 51.5399 + metresNorth / 111_200
        let line = [CLLocationCoordinate2D(latitude: lat, longitude: -0.1349), .init(latitude: lat, longitude: -0.1345)]
        return BayFeature(id: id, borough: "camden", kind: kind, ruleKey: rule, street: "Test Street", zone: "CA-F", hours: nil, maxStayMin: nil, noReturnMin: nil,
                          price: nil, payCode: nil, text: nil, asOf: nil, source: "x", lines: [line], box: GeoBox(west: -0.1349, south: lat, east: -0.1345, north: lat))
    }

    func testParkingOfflineUsesTheZone() async {
        place.result = .success(.init(latitude: 51.5450, longitude: -0.1050))     // Islington: no single bays in the data
        await model.setRemindsToMove(true)
        await model.parkHere()
        XCTAssertNotNil(store.car); XCTAssertTrue(store.car!.place.hasPrefix("Zone "))
        XCTAssertFalse(alerts.set.isEmpty); XCTAssertEqual(display.shown.last??.place, store.car?.place)
        XCTAssertFalse(model.isSaving)
    }
    /// Every bay in Camden is known, so with none here the zone's hours would be a guess.
    func testWhereBaysAreKnownTheZonesHoursAreNeverUsed() async {
        await model.parkHere()
        XCTAssertEqual(store.car?.start, .check); XCTAssertEqual(store.car?.rules, []); XCTAssertEqual(alerts.set, [])
        let gower = StreetFeature(id: "camden:x", borough: "camden", name: "Gower Street", zone: "CAE", ruleKey: "camden:CAE", isRedRoute: false,
                                  roadClass: 3, lines: [[.init(latitude: 51.5399, longitude: -0.1349), .init(latitude: 51.5399, longitude: -0.1345)]],
                                  box: GeoBox(west: -0.1349, south: 51.5399, east: -0.1345, north: 51.5399))
        let near = ParkedSpots.near(.init(latitude: 51.5399, longitude: -0.1347), bays: [], streets: [gower], zones: [], rules: rules, now: at(2026, 12, 29, 11))
        XCTAssertEqual(near.map(\.place), ["Gower Street"]); XCTAssertEqual(near.first?.start, .check)
        await model.park(in: .street(gower, at: .init(latitude: 51.5399, longitude: -0.1347)))
        XCTAssertEqual(store.car?.place, "Gower Street"); XCTAssertEqual(store.car?.start, .check); XCTAssertEqual(store.car?.rules, [])
    }
    func testNearestUsableBayThenACorrection() async {
        data.bays = [bay(1, "double_yellow", metresNorth: 1, rule: nil), bay(2, "paid", metresNorth: 6, rule: "hf:E"), bay(3, "disabled", metresNorth: 50, rule: nil)]
        await model.parkHere()
        XCTAssertEqual(model.spots.map(\.id), ["bay-2", "bay-1"])
        XCTAssertEqual(store.car?.start, .pay)
        await model.choose(model.spots[1])
        XCTAssertEqual(store.car?.start, .noParking); XCTAssertEqual(alerts.set, [])
    }
    func testRemindersAreOffUntilAskedForThenStayOn() async {
        place.result = .success(.init(latitude: 51.5450, longitude: -0.1050))
        await model.parkHere()
        XCTAssertEqual(store.car?.reminder, .off); XCTAssertEqual(store.car?.rules.isEmpty, false); XCTAssertEqual(alerts.set, [])
        await model.setReminder(.automatic)
        XCTAssertFalse(alerts.set.isEmpty); XCTAssertTrue(model.remindsToMove)
        await model.moved(); await model.parkHere()
        XCTAssertEqual(store.car?.reminder, .automatic); XCTAssertFalse(alerts.set.isEmpty)
        // A time of their own is about one car, and the choice on its own leaves it be.
        await model.setReminder(.own(at(2026, 12, 29, 22))); await model.setRemindsToMove(false)
        XCTAssertEqual(store.car?.reminder, .own(at(2026, 12, 29, 22))); XCTAssertFalse(model.remindsToMove)
        await model.moved(); await model.parkHere()
        XCTAssertEqual(store.car?.reminder, .off); XCTAssertEqual(alerts.set, [])
    }
    func testACarFromBeforeTheChoiceGoesQuietOnce() async {
        let old = ParkedCar(latitude: 51.5, longitude: -0.1, place: "Test Street", parkedAt: at(2026, 12, 29, 9), start: .pay, rules: [.init(date: at(2026, 12, 29, 13), kind: .maxStay)])
        store.car = old
        alerts.set = [ParkedAlert(id: "old", date: at(2026, 12, 29, 21), title: "", body: "")]
        await model.refresh()
        XCTAssertEqual(store.car?.reminder, .off); XCTAssertEqual(model.car?.mustMove(at: at(2026, 12, 29, 20)), false); XCTAssertEqual(alerts.set, [])
        // One chosen since is kept the next time the app opens.
        await model.setReminder(.automatic)
        let again = ParkedModel(rules: rules, data: data, store: store, homeStore: home, location: place, alerts: alerts, display: display, defaults: defaults)
        XCTAssertEqual(again.car?.reminder, .automatic); XCTAssertTrue(again.remindsToMove)
    }
    // MARK: Parked for longer than a week

    private func weekdays(permit: Bool = false) throws -> String {
        let url = try XCTUnwrap(BayStore.folder?.appendingPathComponent("index.json"))
        let all = try XCTUnwrap((try JSONSerialization.jsonObject(with: Foundation.Data(contentsOf: url)) as? [String: Any])?["rules"] as? [String: [String: Any]])
        return try XCTUnwrap(all.first { $0.value["hours"] as? String == "mon-fri 08:30-18:30" && ($0.value["permitOnly"] as? Bool ?? false) == permit && $0.value["borough"] as? String == "camden" }?.key)
    }
    private func refreshed() async {
        await model.refresh()
        while model.isLookingUp { await Task.yield() }
    }
    func testTheHoursAreWorkedOutAgainForTheBayThatWasChosen() async throws {
        // The nearest is another kind, on the same street: the driver put it right.
        data.bays = [bay(1, "paid", metresNorth: 1, rule: "hf:E"), bay(2, "shared", metresNorth: 8, rule: try weekdays())]
        await model.setRemindsToMove(true)
        await model.parkHere(); await model.choose(model.spots[1])
        let parkedAt = store.car?.parkedAt
        // Still inside the first week, and already a week ahead again.
        time = at(2027, 1, 2, 12); await refreshed()
        XCTAssertEqual(store.car?.next(after: time), .init(date: at(2027, 1, 4, 8, 30), kind: .pay))
        XCTAssertTrue(store.car!.rulesEnd >= at(2027, 1, 9, 0)); XCTAssertTrue(store.car!.rules.contains(.init(date: at(2027, 1, 7, 8, 30), kind: .pay)))
        // The data's numbers change with every new copy.
        data.bays = [bay(8, "paid", metresNorth: 1, rule: "hf:E"), bay(9, "shared", metresNorth: 8, rule: try weekdays())]
        time = at(2027, 1, 20, 11); await refreshed()
        XCTAssertEqual(store.car?.headline(at: time), "Pay to park now"); XCTAssertEqual(store.car?.detail(at: time), "Free from 6:30pm.")
        XCTAssertEqual(store.car?.parkedAt, parkedAt); XCTAssertEqual(store.car?.rules.first, .init(date: at(2027, 1, 20, 8, 30), kind: .pay))
        XCTAssertTrue(alerts.set.contains { $0.date == at(2027, 1, 21, 8) }); XCTAssertLessThan(store.car!.rules.count, 20)
        // That bay's gone from the data: another one's hours won't do.
        data.bays = [bay(8, "paid", metresNorth: 1, rule: "hf:E")]
        time = at(2027, 2, 10, 11); await refreshed()
        XCTAssertEqual(store.car?.headline(at: time), "Check the sign")
    }
    func testACarSavedBeforeItsBayWasNotedIsFoundByItsHours() async throws {
        let mine = bay(2, "shared", metresNorth: 8, rule: try weekdays())
        data.bays = [bay(1, "paid", metresNorth: 1, rule: "hf:E"), mine]
        await model.park(in: .bay(mine))
        store.car?.rulesFrom = nil
        time = at(2027, 1, 12, 11)
        let later = ParkedModel(rules: rules, data: data, store: store, homeStore: home, location: place, alerts: alerts, display: display, defaults: defaults, clock: { self.time })
        await later.refresh()
        while later.isLookingUp { await Task.yield() }
        XCTAssertEqual(store.car?.headline(at: time), "Pay to park now"); XCTAssertEqual(store.car?.rulesFrom?.hasPrefix("bay|camden|shared"), true)
        XCTAssertEqual(try? JSONDecoder().decode(ParkedCar.self, from: JSONEncoder().encode(store.car!)), store.car)
    }
    func testChoosingTheRightBayNearHomeIsAtHome() async throws {
        home.spot = HomeSpot(latitude: 51.5399 + 60 / 111_200, longitude: -0.1347)
        data.bays = [bay(1, "double_yellow", metresNorth: 0, rule: nil), bay(2, "permit", metresNorth: -14, rule: try weekdays(permit: true))]
        await model.parkHere()
        XCTAssertEqual(store.car?.start, .noParking); XCTAssertEqual(store.car?.isHome, false)
        await model.choose(model.spots[1])
        XCTAssertEqual(store.car?.isHome, true)
    }
    /// The app may have ended before it had cleared or set them, or notifications been off then.
    func testAlertsArePutRightWhenTheAppStarts() async throws {
        let left = ParkedAlert(id: "parked-0", date: at(2026, 12, 30, 8), title: "Move by 8:30am", body: "")
        func start(_ reminder: ParkedReminder) async {
            store.car = ParkedCar(latitude: 51.5, longitude: -0.1, place: "Test Street", parkedAt: at(2026, 12, 29, 19), start: .free,
                                  rules: [.init(date: at(2026, 12, 30, 8, 30), kind: .permit)], reminder: reminder)
            await ParkedModel(rules: rules, data: data, store: store, homeStore: home, location: place, alerts: alerts, display: display, defaults: defaults, clock: { self.time }).refresh()
        }
        defaults.set(false, forKey: "remindsToMove")      // the once-only change has been made already
        alerts.set = [left]; await start(.off)
        XCTAssertEqual(alerts.set, [])
        await start(.automatic)
        XCTAssertEqual(alerts.set.map(\.date), [at(2026, 12, 30, 8), at(2026, 12, 30, 8, 20)])
    }
    func testLockingThePhoneDoesntStopItBeforeTheAlertsAreSet() async {
        let (gate, run) = await parkSlowly()
        XCTAssertEqual(place.awake, 1)
        await gate.open(); await run.value
        XCTAssertEqual(place.awake, 0)
    }
    func testSayingYesToBeingAtHomeSavesBoth() async {
        await model.parkHere(atHome: true)
        XCTAssertEqual(home.spot, HomeSpot(latitude: 51.5399, longitude: -0.1347)); XCTAssertEqual(model.home, home.spot)
        XCTAssertEqual(store.car?.isSettledAtHome, true); XCTAssertEqual(store.car?.needsRules, false); XCTAssertEqual(alerts.set, [])
        await model.moved(); home.spot = nil
        place.result = .failure(ParkedLocationError.denied)
        await model.parkHere(atHome: true)
        XCTAssertNil(home.spot); XCTAssertNil(store.car); XCTAssertTrue(model.needsSettings)
    }
    func testHomeNeverAsksToMove() async {
        data.bays = [bay(1, "paid", metresNorth: 1, rule: "hf:E")]
        await model.parkHere(); await model.setReminder(.own(at(2026, 12, 29, 19)))
        XCTAssertTrue(store.car!.mustMove(at: at(2026, 12, 29, 20)))
        await model.setHome()
        XCTAssertEqual(home.spot, HomeSpot(latitude: 51.5399, longitude: -0.1347))
        XCTAssertEqual(store.car?.headline(at: at(2026, 12, 30, 12)), "Parked at home"); XCTAssertNil(store.car?.overdue(at: at(2026, 12, 30, 12)))
        XCTAssertEqual(alerts.set, []); XCTAssertEqual(store.car?.isSettledAtHome, true)
        // A time of their own still works there.
        await model.setReminder(.own(at(2026, 12, 29, 22)))
        XCTAssertEqual(store.car?.headline(at: at(2026, 12, 29, 20)), "Move by 10pm"); XCTAssertFalse(alerts.set.isEmpty)
    }
    func testHomeCanBeSetWithNoCarAndKnowsACarThatsThere() async {
        let saved = await model.setHomeHere()
        XCTAssertTrue(saved); XCTAssertEqual(home.spot, HomeSpot(latitude: 51.5399, longitude: -0.1347)); XCTAssertNil(store.car)
        XCTAssertTrue(home.spot!.isNear(.init(latitude: 51.5408, longitude: -0.1347))); XCTAssertFalse(home.spot!.isNear(.init(latitude: 51.5420, longitude: -0.1347))); XCTAssertFalse(home.spot!.isNear(nil))
        await model.parkHere()
        XCTAssertEqual(store.car?.isHome, true)
        _ = await model.setHome(at: .init(latitude: 51.6, longitude: -0.1))
        XCTAssertEqual(store.car?.isHome, false, "home is somewhere else now")
        place.result = .failure(ParkedLocationError.denied)
        let failed = await model.setHomeHere()
        XCTAssertFalse(failed); XCTAssertTrue(model.needsSettings); XCTAssertEqual(home.spot?.latitude, 51.6, "the old one stays")
    }
    func testAResetForgetsTheCarItsHomeAndItsReminders() async {
        data.bays = [bay(1, "paid", metresNorth: 1, rule: "hf:E")]
        await model.parkHere(); await model.setHome(); await model.setReminder(.own(at(2026, 12, 29, 22)))
        XCTAssertFalse(alerts.set.isEmpty)
        home.works = false
        let failed = await model.reset()
        XCTAssertFalse(failed, "home is still saved, so it isn’t said to be gone")
        home.works = true
        let done = await model.reset()
        XCTAssertTrue(done); XCTAssertNil(store.car); XCTAssertNil(home.spot); XCTAssertEqual(alerts.set, []); XCTAssertFalse(model.remindsToMove)
        XCTAssertNil(display.shown.last ?? nil)
    }
    func testTimeLeftIsForADeadlineSoon() {
        func left(_ end: Date) -> TimeLeft? {
            TimeLeft(ParkedCar(latitude: 51.5, longitude: -0.1, place: "Thurlow Road", parkedAt: at(2026, 12, 29, 20), start: .free, rules: [.init(date: end, kind: .permit)], reminder: .automatic), now: at(2026, 12, 29, 20))
        }
        XCTAssertEqual(left(at(2026, 12, 29, 20, 42))?.title, "42 min left")
        XCTAssertEqual(left(at(2026, 12, 29, 20, 42))?.detail, "Move by 8:42pm, Thurlow Road")
        XCTAssertEqual(left(at(2026, 12, 29, 22))?.title, "2 hr left")
        XCTAssertEqual(left(at(2026, 12, 29, 22, 5))?.title, "2 hr 5 min left")
        XCTAssertNil(left(at(2026, 12, 30, 18)))
    }
    func testParkingAtHomeAgainIsKnown() async {
        home.spot = HomeSpot(latitude: 51.5399, longitude: -0.1347)
        data.bays = [bay(1, "paid", metresNorth: 1, rule: "hf:E")]
        await model.parkHere()
        XCTAssertEqual(store.car?.isHome, true); XCTAssertEqual(alerts.set, [])
        // Saved with the car, so the widgets know too.
        XCTAssertEqual(try? JSONDecoder().decode(ParkedCar.self, from: JSONEncoder().encode(store.car!)), store.car)
        await model.moved()
        XCTAssertNil(store.car); XCTAssertNotNil(home.spot)
        await model.parkHere(); await model.forgetHome()
        XCTAssertNil(home.spot); XCTAssertEqual(store.car?.isHome, false); XCTAssertEqual(store.car?.start, .pay)
    }
    func testHomeCoversTheStreetsAroundItButNotWhereParkingIsBanned() async {
        let house = HomeSpot(latitude: 51.5399, longitude: -0.1347)
        func car(_ metres: Double) -> ParkedCar {
            ParkedCar(latitude: 51.5399 + metres / 111_200, longitude: -0.1347, place: "x", parkedAt: at(2026, 12, 29, 20), start: .check, rules: [])
        }
        func spot(_ kind: ParkedKind) -> ParkedSpot { ParkedSpot(id: "x", name: "x", place: "x", area: nil, start: kind, steps: [], hasEventDays: false) }
        XCTAssertTrue(house.covers(car(10), spot: nil))                  // the same space, whatever the data says about it
        XCTAssertTrue(house.covers(car(10), spot: spot(.noParking)))
        for kind in [ParkedKind.permit, .pay, .free] { XCTAssertTrue(house.covers(car(80), spot: spot(kind))) }
        XCTAssertFalse(house.covers(car(80), spot: spot(.noParking))); XCTAssertFalse(house.covers(car(80), spot: spot(.check)))
        XCTAssertFalse(house.covers(car(80), spot: nil)); XCTAssertFalse(house.covers(car(150), spot: spot(.permit)))
    }
    func testAHomeThatCouldntBeSavedChangesNothing() async {
        data.bays = [bay(1, "paid", metresNorth: 1, rule: "hf:E")]
        await model.parkHere(); home.works = false; await model.setHome()
        XCTAssertNil(model.home); XCTAssertEqual(store.car?.isHome, false); XCTAssertNotNil(model.error)
    }
    func testMoved() async {
        await model.parkHere(); await model.moved()
        XCTAssertNil(store.car); XCTAssertNil(model.car); XCTAssertEqual(alerts.set, []); XCTAssertEqual(display.shown.last, .some(nil))
    }
    func testFailuresSaveNothingAndSayWhy() async {
        for e in [ParkedLocationError.denied, .imprecise, .tooVague, .none] {
            place.result = .failure(e)
            await model.parkHere()
            XCTAssertNil(store.car); XCTAssertNotNil(model.error); XCTAssertEqual(model.needsSettings, e == .denied || e == .imprecise)
            XCTAssertEqual(model.error?.contains("Precise Location"), e == .imprecise)
        }
        place.result = .success(.init(latitude: 51.5399, longitude: -0.1347)); store.works = false
        await model.parkHere()
        XCTAssertNil(model.car); XCTAssertNotNil(model.error)
    }
    func testFindingANewSpotCanBeTriedAgainWithAnOldOneStillSaved() async {
        await model.parkHere()
        let old = store.car
        place.result = .failure(ParkedLocationError.none)
        await model.parkHere()
        XCTAssertEqual(store.car, old); XCTAssertTrue(model.couldntFind)
        // Any other trouble isn't one that parking again would put right.
        home.works = false; await model.setHome()
        XCTAssertNotNil(model.error); XCTAssertFalse(model.couldntFind)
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
    // MARK: Saved first, the rules after

    /// Parked, with the rules still on their way.
    private func parkSlowly() async -> (gate: Gate, run: Task<Void, Never>) {
        let gate = Gate()
        data.gate = gate
        let run = Task { await model.parkHere() }
        while store.car == nil { await Task.yield() }
        return (gate, run)
    }
    func testTheSpotIsSavedBeforeItsRules() async {
        place.result = .success(.init(latitude: 51.5450, longitude: -0.1050))     // Islington: the zone's hours are all there is
        alerts.set = [ParkedAlert(id: "old", date: at(2026, 12, 29, 21), title: "", body: "")]
        await model.setRemindsToMove(true)
        let (gate, run) = await parkSlowly()
        XCTAssertEqual(store.car?.latitude, 51.5450); XCTAssertEqual(store.car?.needsRules, true)
        XCTAssertFalse(model.isSaving); XCTAssertTrue(model.isLookingUp)
        XCTAssertEqual(store.car?.headline(at: at(2026, 12, 29, 20)), "Check the sign")
        while !alerts.set.isEmpty { await Task.yield() }     // the last car's
        await gate.open(); await run.value
        XCTAssertEqual(store.car?.place.hasPrefix("Zone "), true); XCTAssertEqual(store.car?.needsRules, false)
        XCTAssertFalse(model.isLookingUp)
        XCTAssertEqual(alerts.timesSet, 2)     // the old car's above, then this one's once
    }
    func testClosedBeforeTheRulesCameTheyAreLookedUpNextTime() async {
        let parkedAt = at(2026, 12, 29, 18)
        store.car = ParkedCar(latitude: 51.5399, longitude: -0.1347, place: "Your car", parkedAt: parkedAt, start: .check, rules: [], needsRules: true)
        await model.refresh()
        while model.isLookingUp { await Task.yield() }
        XCTAssertEqual(store.car?.needsRules, false); XCTAssertEqual(store.car?.place.hasPrefix("Zone "), true)
        XCTAssertEqual(store.car?.parkedAt, parkedAt)
    }
    func testRulesThatComeLateNeverBringBackACarThatsMoved() async {
        let (gate, run) = await parkSlowly()
        await model.moved()
        await gate.open(); await run.value
        XCTAssertNil(store.car); XCTAssertNil(model.car); XCTAssertEqual(alerts.set, []); XCTAssertFalse(model.isLookingUp)
    }
    func testRulesThatComeLateNeverReplaceANewerSpot() async {
        let (gate, run) = await parkSlowly()
        await model.park(in: .bay(bay(7, "paid", metresNorth: 400, rule: "hf:E")))
        await gate.open(); await run.value
        XCTAssertEqual(store.car?.place, "Test Street"); XCTAssertEqual(model.spotID, "bay-7")
    }
    func testAReminderSetMeanwhileIsKept() async {
        let (gate, run) = await parkSlowly()
        await model.setReminder(.off)
        await gate.open(); await run.value
        XCTAssertEqual(store.car?.reminder, .off); XCTAssertEqual(store.car?.needsRules, false); XCTAssertEqual(alerts.set, [])
    }
    func testClosingThePageKeepsASavedSpotAndItsRules() async {
        let (gate, run) = await parkSlowly()
        model.stopLooking()
        await gate.open(); await run.value
        XCTAssertEqual(store.car?.needsRules, false)
    }
    func testABayInAMatchDayZoneWarnsWhenItsOwnWordsDont() {
        let quiet = BayFeature(id: 1, borough: "hackney", kind: "shared", ruleKey: "hf:E", street: "Test Street", zone: "G", hours: "mon-fri 08:30-18:30", maxStayMin: nil,
                               noReturnMin: nil, price: nil, payCode: nil, text: nil, asOf: nil, source: "x", lines: [], box: GeoBox(west: 0, south: 0, east: 0, north: 0))
        XCTAssertTrue(ParkedSpots.spot(quiet, rules: rules, now: at(2026, 12, 29, 20)).hasEventDays)
    }

    func testAlertsRefusedIsShown() async {
        alerts.allowed = false
        await model.parkHere()
        XCTAssertFalse(model.alertsDenied)     // no reminders asked for, so nothing was asked
        await model.setReminder(.automatic)
        XCTAssertTrue(model.alertsDenied)
    }
}

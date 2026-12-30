import XCTest

/// The yearly dates: which comes first, moving one on a year, and the buttons on its reminders.
@MainActor final class CarDatesTests: XCTestCase {
    private struct Lookup: PlateLooking { func find(_ plate: String) async throws -> PlateRecord { CarDatesTests.record() } }
    private final class Alerts: ParkedAlerting {
        var set: [ParkedAlert] = []
        func allow() async -> Bool { true }
        func isDenied() async -> Bool { false }
        func set(_ a: [ParkedAlert]) async { set = a }
    }
    nonisolated private static func record(tax: String? = nil, due: String? = nil, mot: String? = "Valid", expiry: String? = "2027-03-14", year: Int? = 2016) -> PlateRecord {
        PlateRecord(registration: "AB12CDE", make: "MAZDA", model: "3", colour: "RED", year: year, taxStatus: tax, taxDue: due, motStatus: mot, motExpiry: expiry)
    }
    private func at(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 12) -> Date { ParkedText.london.date(from: DateComponents(year: y, month: mo, day: d, hour: h))! }

    private let alerts = Alerts()
    private var saved: MyCar?, saves = true
    private lazy var clock = at(2026, 12, 30)
    private func model(_ car: MyCar) -> MyCarModel {
        MyCarModel(saved: car, store: { [unowned self] in if saves { saved = $0 }; return saves }, lookup: Lookup(), alerts: alerts, clock: { [unowned self] in clock })
    }
    private func car(_ record: PlateRecord? = record(), _ own: [CarDate: Date] = [:]) -> MyCar {
        MyCar(record: record, ownDates: Dictionary(uniqueKeysWithValues: own.map { ($0.key.rawValue, $0.value) }))
    }

    func testSoonestFirst() {
        let all = car(Self.record(), [.permit: at(2027, 6, 9), .insurance: at(2027, 9, 18), .tax: at(2027, 11, 1)])
        XCTAssertEqual(all.inOrder(now: clock), [.mot, .permit, .insurance, .tax]); XCTAssertEqual(all.next(now: clock), .mot); XCTAssertEqual(all.daysLeft(.mot, now: clock), 74)
        // The ones with no date wait at the end, in their usual order.
        XCTAssertEqual(car(Self.record(), [.permit: at(2027, 1, 9)]).inOrder(now: clock), [.permit, .mot, .tax, .insurance])
        XCTAssertNil(car(nil).next(now: clock)); XCTAssertEqual(car(nil).inOrder(now: clock), CarDate.allCases)
    }

    func testWhatIsAlreadyWrongComesFirst() {
        let own: [CarDate: Date] = [.insurance: at(2026, 12, 20), .permit: at(2027, 1, 2)]
        let untaxed = car(Self.record(tax: "Untaxed", due: "2026-12-01"), own)
        XCTAssertEqual(untaxed.inOrder(now: clock), [.tax, .insurance, .permit, .mot]); XCTAssertEqual(untaxed.next(now: clock), .tax); XCTAssertNil(untaxed.daysLeft(.tax, now: clock))
        XCTAssertEqual(untaxed.daysLeft(.insurance, now: clock), -10)
        // Off the road, or too old to need an MOT: nothing to wait for.
        XCTAssertEqual(car(Self.record(tax: "SORN", due: "2026-12-01"), own).inOrder(now: clock).last, .tax)
        let old = car(Self.record(mot: "Not valid", expiry: "2020-05-01", year: 1980))
        XCTAssertNil(old.next(now: clock)); XCTAssertNil(old.daysLeft(.mot, now: clock))
    }

    /// GOV.UK's own example: one that runs out on 15 May can be renewed from 16 April.
    func testEarliestMOT() {
        let may = car(Self.record(expiry: "2027-05-15"))
        XCTAssertEqual(may.earlyMOT(now: clock), at(2027, 4, 16, 0)); XCTAssertNil(may.earlyMOT(now: at(2027, 4, 16)), "it's that day already")
        XCTAssertEqual(car().earlyMOT(now: clock), at(2027, 2, 15, 0)); XCTAssertNil(car(nil).earlyMOT(now: clock))
    }

    func testOnlyTheDriversOwnDatesCanBeRenewedAndOnlyWhenDue() {
        let due = car(Self.record(tax: "Taxed", due: "2027-01-10", expiry: "2027-01-10"), [.insurance: at(2027, 1, 29), .permit: at(2027, 1, 30)])
        XCTAssertEqual(CarDate.allCases.filter { due.canRenew($0, now: clock) }, [.insurance], "30 days, not 31, and not what the lookup knows")
        XCTAssertTrue(car(Self.record(), [.tax: at(2027, 1, 10)]).canRenew(.tax, now: clock), "typed in until DVLA's lookup is on")
    }

    func testRenewalsMoveToNextYear() {
        func renewed(_ date: Date) -> Date? { car(nil, [.insurance: date]).renewal(of: .insurance, now: clock) }
        XCTAssertEqual(renewed(at(2027, 1, 9)), at(2028, 1, 9)); XCTAssertEqual(renewed(at(2026, 12, 20)), at(2027, 12, 20), "a little late")
        XCTAssertEqual(renewed(at(2024, 6, 1)), at(2027, 6, 1), "missed for years: the next one still to come")
        XCTAssertNil(renewed(at(2027, 6, 1)))
        clock = at(2028, 2, 20)
        XCTAssertEqual(renewed(at(2028, 2, 29)), at(2029, 2, 28), "no 29 February next year")
    }

    func testRenewingAndUndoing() async {
        let due = car(Self.record(), [.permit: at(2027, 1, 5), .insurance: at(2027, 9, 18)]), mine = model(due)
        XCTAssertTrue(mine.needsAttention); XCTAssertEqual(mine.car.next(now: clock), .permit)
        await mine.renew(.permit)
        XCTAssertEqual(saved?.date(.permit), at(2028, 1, 5)); XCTAssertEqual(mine.renewal, .init(which: .permit, from: at(2027, 1, 5), to: at(2028, 1, 5)))
        XCTAssertFalse(mine.needsAttention); XCTAssertEqual(mine.car.next(now: clock), .mot)
        XCTAssertFalse(alerts.set.contains { $0.about == "permit" && $0.date < at(2027, 12, 1) }, "no more reminders about the old date")
        await mine.renew(.permit); XCTAssertEqual(saved?.date(.permit), at(2028, 1, 5), "pressed twice, or on an old reminder")
        await mine.undoRenewal()
        XCTAssertEqual(saved?.date(.permit), at(2027, 1, 5)); XCTAssertNil(mine.renewal); XCTAssertTrue(alerts.set.contains { $0.about == "permit" && $0.date == at(2027, 1, 4, 9) })
        await mine.undoRenewal(); XCTAssertEqual(saved?.date(.permit), at(2027, 1, 5))
        saves = false; await mine.renew(.permit)
        XCTAssertEqual(mine.car.date(.permit), at(2027, 1, 5)); XCTAssertNil(mine.renewal, "nothing to undo"); XCTAssertNotNil(mine.error)
    }

    func testPickingAnotherDateLeavesNothingToUndo() async {
        let mine = model(car(Self.record(), [.permit: at(2027, 1, 5)]))
        await mine.renew(.permit); await mine.set(.permit, to: at(2028, 2, 1))
        XCTAssertNil(mine.renewal); await mine.undoRenewal(); XCTAssertEqual(saved?.date(.permit), at(2028, 2, 1))
    }

    func testReminderWordsAndButtons() async {
        let mine = model(car())
        await mine.set(.permit, to: at(2027, 6, 9))
        let permit = alerts.set.filter { $0.about == "permit" }, mot = alerts.set.filter { $0.about == "mot" }
        XCTAssertEqual(permit.map(\.title), ["Parking permit: 30 days left", "Parking permit: 7 days left", "Parking permit: 1 day left"])
        XCTAssertEqual(permit[1].date, at(2027, 6, 2, 9)); XCTAssertEqual(permit[1].body, "Runs out Wed 9 Jun. Renew it to avoid a fine.")
        XCTAssertEqual(Set(permit.map(\.buttons)), ["mycar.own"]); XCTAssertEqual(Set(mot.map(\.buttons)), ["mycar.official"])
        await mine.add(.dartford)
        XCTAssertTrue(alerts.set.filter { $0.title.hasPrefix("Dartford") }.allSatisfy { $0.buttons == nil && $0.about == nil })
        let made = Dictionary(uniqueKeysWithValues: CarReminder.categories.map { ($0.identifier, $0.actions.map(\.title)) })
        XCTAssertEqual(made, ["mycar.own": ["I’ve renewed it", "Remind me tomorrow"], "mycar.official": ["Remind me tomorrow"]])
        XCTAssertTrue(CarReminder.Button.renewed.action.options.contains(.authenticationRequired))
    }

    func testRemindMeTomorrow() async {
        clock = at(2027, 6, 2, 10)
        let mine = model(car(nil, [.permit: at(2027, 6, 9)]))
        func days() -> [Date] { alerts.set.map(\.date) }
        await CarReminder.press("mycar.tomorrow", about: "permit", mine: mine)
        XCTAssertEqual(days(), [at(2027, 6, 3, 9), at(2027, 6, 8, 9)]); XCTAssertEqual(alerts.set[0].title, "Parking permit: 6 days left")
        clock = at(2027, 6, 7, 10); await CarReminder.press("mycar.tomorrow", about: "permit", mine: mine)
        XCTAssertEqual(days(), [at(2027, 6, 8, 9)], "one, not two at the same time")
        clock = at(2027, 6, 8, 10); await CarReminder.press("mycar.tomorrow", about: "permit", mine: mine)
        XCTAssertEqual(days(), [at(2027, 6, 9, 9)]); XCTAssertEqual(alerts.set[0].title, "Parking permit: runs out today"); XCTAssertEqual(alerts.set[0].body, "Renew it to avoid a fine.")
        await CarReminder.press("mycar.renewed", about: "permit", mine: mine)
        XCTAssertEqual(saved?.date(.permit), at(2028, 6, 9)); XCTAssertFalse(days().contains(at(2027, 6, 9, 9)), "renewed, so not reminded after all")
    }

    func testPutOffThenRenewedOnTheRecordsStaysQuiet() async {
        clock = at(2027, 3, 7, 10)
        let mine = model(car())
        await mine.remindTomorrow(.mot); XCTAssertEqual(alerts.set.first?.date, at(2027, 3, 8, 9))
        var after = mine.car; after.record = Self.record(expiry: "2028-03-14")
        XCTAssertFalse(after.alerts(now: clock).contains { $0.date < at(2028, 1, 1) })
    }

    func testOtherPressesDoNothing() async {
        let before = car(Self.record(), [.permit: at(2027, 1, 5)]), mine = model(before)
        for (button, about) in [("com.apple.UNNotificationDefaultActionIdentifier", "permit"), ("mycar.renewed", nil), ("mycar.renewed", "boat"), ("mycar.renewed", "mot"), ("mycar.tomorrow", "mot")] as [(String, String?)] {
            await CarReminder.press(button, about: about, mine: mine)
        }
        XCTAssertEqual(mine.car, before); XCTAssertNil(saved)
    }

    func testACarSavedByAnOlderBuildStillOpens() throws {
        let old = try JSONDecoder().decode(MyCar.self, from: Data(#"{"ownDates":{"permit":801234000},"bills":[]}"#.utf8))
        XCTAssertNil(old.putOff); XCTAssertNotNil(old.date(.permit))
    }
}

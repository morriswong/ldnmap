import Foundation
import XCTest

final class FuelTrendMathTests: XCTestCase {
    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date {
        Calendar.gmtWeeks.date(from: DateComponents(year: y, month: m, day: d))!
    }
    private func week(_ y: Int, _ m: Int, _ d: Int, petrol: Double, diesel: Double) -> FuelWeek {
        FuelWeek(date: date(y, m, d), petrol: petrol, diesel: diesel)
    }

    // MARK: headline

    func testHeadlineEmptyData() {
        XCTAssertNil(FuelTrendMath.headline([], family: .petrol))
    }

    func testHeadlineSingleWeekHasNoComparison() {
        let weeks = [week(2026, 12, 21, petrol: 148.3, diesel: 181.7)]
        let h = FuelTrendMath.headline(weeks, family: .petrol)
        XCTAssertEqual(h?.weeksBack, 0)
        XCTAssertEqual(h?.deltaPence, 0)
        XCTAssertEqual(FuelTrendMath.headlineSentence(h!, family: .petrol), "UK petrol is 148.3p.")
    }

    func testHeadlineFall() {
        let weeks = [
            week(2026, 11, 23, petrol: 161.96, diesel: 193.29),
            week(2026, 11, 30, petrol: 157.47, diesel: 190.02),
            week(2026, 12, 7, petrol: 153.62, diesel: 187.44),
            week(2026, 12, 14, petrol: 150.60, diesel: 184.74),
            week(2026, 12, 21, petrol: 148.30, diesel: 181.70),
        ]
        let h = FuelTrendMath.headline(weeks, family: .petrol)!
        XCTAssertEqual(h.weeksBack, 4)
        XCTAssertEqual(h.deltaPence, 148.30 - 161.96, accuracy: 0.001)
        let sentence = FuelTrendMath.headlineSentence(h, family: .petrol)
        XCTAssertEqual(sentence, "UK petrol is 148.3p, down 13.7p in 4 weeks.")
    }

    func testHeadlineRise() {
        let weeks = [
            week(2026, 1, 5, petrol: 130.0, diesel: 140.0),
            week(2026, 1, 12, petrol: 135.0, diesel: 141.0),
        ]
        let h = FuelTrendMath.headline(weeks, family: .petrol)!
        XCTAssertEqual(h.weeksBack, 1)
        XCTAssertEqual(h.deltaPence, 5.0, accuracy: 0.001)
        XCTAssertEqual(FuelTrendMath.headlineSentence(h, family: .petrol), "UK petrol is 135.0p, up 5.0p in 1 week.")
    }

    func testHeadlineNoChangeIsWordedAsUnchanged() {
        let weeks = [
            week(2026, 1, 5, petrol: 130.0, diesel: 140.0),
            week(2026, 1, 12, petrol: 130.02, diesel: 140.0),
        ]
        let h = FuelTrendMath.headline(weeks, family: .petrol)!
        XCTAssertEqual(FuelTrendMath.headlineSentence(h, family: .petrol), "UK petrol is 130.0p, unchanged over 1 week.")
    }

    func testHeadlineCapsLookbackToAvailableWeeks() {
        // Only two weeks of data: can't look back the full spellWeeks (4), so it uses what's there.
        let weeks = [
            week(2026, 1, 5, petrol: 130.0, diesel: 140.0),
            week(2026, 1, 12, petrol: 140.0, diesel: 150.0),
        ]
        XCTAssertEqual(FuelTrendMath.headline(weeks, family: .diesel)?.weeksBack, 1)
    }

    func testHeadlineUsesDieselColumnForDieselFamily() {
        let weeks = [week(2026, 12, 21, petrol: 148.3, diesel: 181.7)]
        XCTAssertEqual(FuelTrendMath.headline(weeks, family: .diesel)?.latestPence, 181.7)
    }

    // MARK: family note

    func testFamilyNoteOnlyForUntrackedGrades() {
        XCTAssertNil(FuelTrendMath.familyNote(for: .e10))
        XCTAssertNil(FuelTrendMath.familyNote(for: .diesel))
        XCTAssertNotNil(FuelTrendMath.familyNote(for: .e5))
        XCTAssertNotNil(FuelTrendMath.familyNote(for: .premiumDiesel))
    }

    // MARK: low/high

    func testLowHighEmptyIsNil() {
        XCTAssertNil(FuelTrendMath.lowHigh([], family: .petrol))
    }

    func testLowHighSingleWeekIsItsOwnLowAndHigh() {
        let w = week(2026, 1, 5, petrol: 130.0, diesel: 140.0)
        let lh = FuelTrendMath.lowHigh([w], family: .petrol)!
        XCTAssertEqual(lh.low.pence, 130.0)
        XCTAssertEqual(lh.high.pence, 130.0)
        XCTAssertEqual(lh.low.date, w.date)
    }

    func testLowHighFindsExtremesAndTheirDates() {
        let weeks = [
            week(2026, 1, 5, petrol: 150.0, diesel: 160.0),
            week(2026, 1, 12, petrol: 120.0, diesel: 200.0),   // petrol low, diesel high
            week(2026, 1, 19, petrol: 180.0, diesel: 150.0),   // petrol high, diesel low
        ]
        let petrol = FuelTrendMath.lowHigh(weeks, family: .petrol)!
        XCTAssertEqual(petrol.low.pence, 120.0); XCTAssertEqual(petrol.low.date, date(2026, 1, 12))
        XCTAssertEqual(petrol.high.pence, 180.0); XCTAssertEqual(petrol.high.date, date(2026, 1, 19))
        let diesel = FuelTrendMath.lowHigh(weeks, family: .diesel)!
        XCTAssertEqual(diesel.low.pence, 150.0); XCTAssertEqual(diesel.low.date, date(2026, 1, 19))
        XCTAssertEqual(diesel.high.pence, 200.0); XCTAssertEqual(diesel.high.date, date(2026, 1, 12))
    }

    // MARK: slice (ranges)

    func testSliceAllReturnsEverything() {
        let weeks = [week(2018, 1, 1, petrol: 120, diesel: 123), week(2026, 12, 21, petrol: 148, diesel: 182)]
        XCTAssertEqual(FuelTrendMath.slice(weeks, range: .all, now: date(2026, 12, 29)).count, 2)
    }

    func testSliceThreeMonthsDropsOlderWeeks() {
        let weeks = [
            week(2026, 1, 1, petrol: 100, diesel: 100),   // outside 3 months of Dec 2026
            week(2026, 10, 1, petrol: 110, diesel: 110),  // inside
            week(2026, 12, 21, petrol: 148, diesel: 182),
        ]
        let sliced = FuelTrendMath.slice(weeks, range: .threeMonths, now: date(2026, 12, 29))
        XCTAssertEqual(sliced.count, 2)
        XCTAssertEqual(sliced.first?.petrol, 110)
    }

    func testSliceEmptyInputStaysEmpty() {
        XCTAssertTrue(FuelTrendMath.slice([], range: .oneYear, now: .now).isEmpty)
    }

    // MARK: nearest

    func testNearestEmptyIsNil() {
        XCTAssertNil(FuelTrendMath.nearest([], to: .now))
    }

    func testNearestPicksCloserWeek() {
        let weeks = [week(2026, 1, 5, petrol: 1, diesel: 1), week(2026, 1, 12, petrol: 2, diesel: 2)]
        let touch = date(2026, 1, 10)   // closer to 12 Jan than 5 Jan
        XCTAssertEqual(FuelTrendMath.nearest(weeks, to: touch)?.date, date(2026, 1, 12))
    }

    // MARK: staleness

    func testIsStaleFalseForEmptyData() {
        XCTAssertFalse(FuelTrendMath.isStale([], now: .now))
    }

    func testIsStaleFalseWithinThreshold() {
        let weeks = [week(2026, 12, 21, petrol: 148, diesel: 182)]
        XCTAssertFalse(FuelTrendMath.isStale(weeks, now: date(2026, 12, 29)))  // 8 days old
    }

    func testIsStaleTrueBeyondThreshold() {
        let weeks = [week(2026, 11, 1, petrol: 148, diesel: 182)]
        XCTAssertTrue(FuelTrendMath.isStale(weeks, now: date(2026, 12, 29)))   // well over 3 weeks old
    }
}

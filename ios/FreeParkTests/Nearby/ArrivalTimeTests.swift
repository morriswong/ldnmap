import XCTest

private func at(_ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date {
    ParkedText.london.date(from: DateComponents(year: m > 6 ? 2026 : 2027, month: m, day: d, hour: h, minute: min))!
}

/// 29 December 2026 is a Tuesday.
final class ArrivalTimeTests: XCTestCase {
    private let now = at(12, 29, 12, 10)

    func testWords() {
        XCTAssertEqual(ArrivalTime.words(at(12, 29, 18), now: now), "6pm today")
        XCTAssertEqual(ArrivalTime.words(at(12, 30, 9), now: now), "9am tomorrow")
        XCTAssertEqual(ArrivalTime.words(at(1, 4, 9, 30), now: now), "9:30am Mon 4 Jan")
        XCTAssertEqual(ArrivalTime.words(at(1, 5, 12), now: now), "12pm Tue 5 Jan")     // not to be read as today
        XCTAssertEqual(ArrivalTime.words(at(12, 30, 0), now: now), "midnight tonight")
    }

    func testChangesDuringALaterStayNameTheDay() {
        XCTAssertEqual(ArrivalTime.change(at(12, 30, 8, 30), arriving: at(12, 29, 18), now: now), "8:30am tomorrow")
        XCTAssertEqual(ArrivalTime.change(at(12, 31, 8, 30), arriving: at(12, 30, 18), now: now), "8:30am Thu")
        XCTAssertEqual(ArrivalTime.change(at(12, 30, 18, 30), arriving: at(12, 30, 18), now: now), "6:30pm")
        XCTAssertEqual(ArrivalTime.change(at(12, 31, 0), arriving: at(12, 30, 18), now: now), "midnight")
    }

    func testLaterStartsAtTheNextHalfHour() {
        XCTAssertEqual(ArrivalTime.later(than: now), at(12, 29, 12, 30))
        XCTAssertEqual(ArrivalTime.later(than: at(12, 29, 12, 20)), at(12, 29, 13))
    }

    func testTheMapsPickedTimeBecomesADate() {
        XCTAssertEqual(ArrivalTime.next(ParkingMoment(day: 6, minutes: 14 * 60), after: now), at(1, 2, 14))
        XCTAssertEqual(ArrivalTime.next(ParkingMoment(day: 2, minutes: 15 * 60), after: now), at(12, 29, 15))
        XCTAssertEqual(ArrivalTime.next(ParkingMoment(day: 2, minutes: 9 * 60), after: now), at(1, 5, 9))
        XCTAssertNil(ArrivalTime.next(ParkingMoment(day: 2, minutes: 12 * 60 + 5), after: now))     // that's now
    }

    func testTheClocksGoingForward() {
        // Sunday 28 March 2027 loses an hour: a week later is the same time on the wall, and 9am is still 9am.
        let friday = at(3, 26, 12)
        XCTAssertEqual(ArrivalTime.latest(from: friday), at(4, 2, 12))
        XCTAssertEqual(ArrivalTime.next(ParkingMoment(day: 0, minutes: 9 * 60), after: friday), at(3, 28, 9))
        XCTAssertEqual(ArrivalTime.words(at(3, 28, 9), now: friday), "9am Sun 28 Mar")
    }
}

import Foundation
import XCTest

final class ParkingMomentPickerTests: XCTestCase {
    func testMomentFromHandTickedBankHoliday() {
        let pick = DayTimePick(day: 2, minutes: 600, isEventDay: true, isBankHoliday: true)
        let moment = pick.moment
        XCTAssertEqual(moment.day, 2)
        XCTAssertEqual(moment.minutes, 600)
        XCTAssertTrue(moment.isEventDay)
        XCTAssertEqual(moment.bankHoliday, "")  // "" means ticked by hand, never a found date
    }

    func testMomentWithNoBankHoliday() {
        let pick = DayTimePick(day: 5, minutes: 540, isEventDay: false, isBankHoliday: false)
        XCTAssertNil(pick.moment.bankHoliday)
    }

    func testRoundTripFromMoment() {
        let moment = ParkingMoment(day: 6, minutes: 720, isEventDay: true, bankHoliday: "")
        let pick = DayTimePick(moment: moment)
        XCTAssertEqual(pick.day, 6)
        XCTAssertEqual(pick.minutes, 720)
        XCTAssertTrue(pick.isEventDay)
        XCTAssertTrue(pick.isBankHoliday)
    }

    func testRoundTripFromFoundBankHolidayStillTicksTheBox() {
        // A date the calendar found ("12-25") still shows as ticked in the UI.
        let moment = ParkingMoment(day: 5, minutes: 0, isEventDay: false, bankHoliday: "12-25")
        XCTAssertTrue(DayTimePick(moment: moment).isBankHoliday)
    }

    func testSetTimeAndReadBack() {
        var pick = DayTimePick(day: 1, minutes: 0, isEventDay: false, isBankHoliday: false)
        let date = Calendar.current.date(bySettingHour: 14, minute: 30, second: 0, of: .now)!
        pick.setTime(date)
        XCTAssertEqual(pick.minutes, 14 * 60 + 30)
        let readBack = Calendar.current.dateComponents([.hour, .minute], from: pick.time)
        XCTAssertEqual(readBack.hour, 14)
        XCTAssertEqual(readBack.minute, 30)
    }

    func testWeekdaysAreMondayFirstAndCoverEveryDay() {
        let days = Set(DayTimePick.weekdays.map(\.day))
        XCTAssertEqual(days, Set(0...6))
        XCTAssertEqual(DayTimePick.weekdays.first?.label, "Mon")
        XCTAssertEqual(DayTimePick.weekdays.last?.label, "Sun")
    }
}

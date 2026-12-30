import XCTest

final class ParkedReminderListTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func car(_ reminder: ParkedReminder, _ rules: [ParkedStep], start: ParkedKind = .pay) -> ParkedCar {
        ParkedCar(latitude: 0, longitude: 0, place: "Test Road", parkedAt: now, start: start, rules: rules, reminder: reminder)
    }

    func testWhilePayingTheMorningIsAlreadyOnTheList() {
        let morning = ParkedStep(date: now.addingTimeInterval(50_000), kind: .pay)
        let c = car(.automatic, [ParkedStep(date: now.addingTimeInterval(3600), kind: .free), morning])
        XCTAssertNil(c.deadline(after: now))
        XCTAssertEqual(c.reminders(after: now), [morning])
    }

    func testOffHasNoRemindersButStillSaysWhatChanges() {
        let c = car(.off, [ParkedStep(date: now.addingTimeInterval(3600), kind: .permit)], start: .free)
        XCTAssertEqual(c.reminders(after: now), [])
        XCTAssertEqual(c.headline(at: now), "Free now")
        XCTAssertEqual(c.detail(at: now)?.hasPrefix("Permit holders only from"), true)
    }
}

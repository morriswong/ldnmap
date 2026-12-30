import XCTest

final class WelcomeCardTests: XCTestCase {
    func testItOnlyAsksWhatItDoesntKnow() {
        XCTAssertEqual(WelcomeCard.needed(location: .notDetermined, hasHome: false), [.location, .home, .parked, .find])
        XCTAssertEqual(WelcomeCard.needed(location: .denied, hasHome: true), [.location, .parked, .find])
        XCTAssertEqual(WelcomeCard.needed(location: .authorized, hasHome: false), [.home, .parked, .find])
        XCTAssertEqual(WelcomeCard.needed(location: .authorized, hasHome: true), [.parked, .find])
    }

    /// The map is behind the card, so it can't be the way out of a problem on it.
    func testAProblemSavingHomeHasAWayOutOfTheCard() {
        for needsSettings in [true, false] { XCTAssertFalse(WelcomeCard.homeProblem(needsSettings: needsSettings).contains("map")) }
        XCTAssertTrue(WelcomeCard.homeProblem(needsSettings: true).contains("Settings"))
        XCTAssertTrue(WelcomeCard.homeProblem(needsSettings: false).contains("This is home"))
    }
}

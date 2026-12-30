import XCTest

final class WelcomeCardTests: XCTestCase {
    func testItOnlyAsksWhatItDoesntKnow() {
        XCTAssertEqual(WelcomeCard.needed(location: .notDetermined, hasHome: false), [.location, .home, .parked, .find])
        XCTAssertEqual(WelcomeCard.needed(location: .denied, hasHome: true), [.location, .parked, .find])
        XCTAssertEqual(WelcomeCard.needed(location: .authorized, hasHome: false), [.home, .parked, .find])
        XCTAssertEqual(WelcomeCard.needed(location: .authorized, hasHome: true), [.parked, .find])
    }
}

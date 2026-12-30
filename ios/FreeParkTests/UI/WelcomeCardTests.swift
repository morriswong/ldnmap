import XCTest

final class WelcomeCardTests: XCTestCase {
    func testItOnlyAsksWhatItDoesntKnow() {
        XCTAssertEqual(WelcomeCard.needed(location: .notDetermined), [.location, .find])
        XCTAssertEqual(WelcomeCard.needed(location: .denied), [.location, .find])
        XCTAssertEqual(WelcomeCard.needed(location: .authorized), [.find])
    }
}

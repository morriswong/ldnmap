import XCTest

@MainActor final class ButtonTests: XCTestCase {
    /// The red dot is never only a dot, also before there's a car.
    func testMyCarSaysWhenItNeedsAttention() {
        XCTAssertEqual(MyCarButton.label(hasCar: true, needsAttention: false), "My car")
        XCTAssertEqual(MyCarButton.label(hasCar: true, needsAttention: true), "My car, needs attention")
        XCTAssertEqual(MyCarButton.label(hasCar: false, needsAttention: false), "Add my car")
        XCTAssertEqual(MyCarButton.label(hasCar: false, needsAttention: true), "Add my car, needs attention")
    }
}

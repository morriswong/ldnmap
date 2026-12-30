import XCTest

@MainActor final class ButtonTests: XCTestCase {
    /// A car at home stays saved when it's driven off, so there has to be a way to say where it is now.
    func testIParkedHereIsOfferedWithNoCarOrOneAtHome() {
        var car = ParkedCar(latitude: 51.5, longitude: -0.1, place: "Rosslyn Hill", parkedAt: Date(), start: .free, rules: [])
        XCTAssertTrue(ParkHereButton.isOffered(for: nil))
        XCTAssertFalse(ParkHereButton.isOffered(for: car))
        car.isHome = true
        XCTAssertTrue(ParkHereButton.isOffered(for: car))
    }

    /// The red dot is never only a dot, also before there's a car.
    func testMyCarSaysWhenItNeedsAttention() {
        XCTAssertEqual(MyCarButton.label(hasCar: true, needsAttention: false), "My car")
        XCTAssertEqual(MyCarButton.label(hasCar: true, needsAttention: true), "My car, needs attention")
        XCTAssertEqual(MyCarButton.label(hasCar: false, needsAttention: false), "Add my car")
        XCTAssertEqual(MyCarButton.label(hasCar: false, needsAttention: true), "Add my car, needs attention")
    }
}

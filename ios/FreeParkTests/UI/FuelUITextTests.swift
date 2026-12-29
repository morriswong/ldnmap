import Foundation
import XCTest

final class FuelUITextTests: XCTestCase {
    // MARK: comparison

    func testComparisonCheaper() {
        XCTAssertEqual(FuelUIText.comparison(138.9, typical: 143.9), "5.0p cheaper than typical in London")
    }

    func testComparisonDearer() {
        XCTAssertEqual(FuelUIText.comparison(146.9, typical: 143.9), "3.0p dearer than typical in London")
    }

    func testComparisonAboutTheSame() {
        XCTAssertEqual(FuelUIText.comparison(143.92, typical: 143.9), "About the same as typical in London")
    }

    func testComparisonNilTypical() {
        XCTAssertNil(FuelUIText.comparison(143.9, typical: nil))
    }

    // MARK: fillSense

    func testFillSenseCheaper() {
        XCTAssertEqual(FuelUIText.fillSense(138.9, typical: 143.9), "That’s about £2.50 less on a 50-litre fill.")
    }

    func testFillSenseDearer() {
        XCTAssertEqual(FuelUIText.fillSense(144.9, typical: 143.9), "That’s about £0.50 more on a 50-litre fill.")
    }

    func testFillSenseNegligibleDifferenceIsNil() {
        XCTAssertNil(FuelUIText.fillSense(143.91, typical: 143.9))
    }

    func testFillSenseNilTypical() {
        XCTAssertNil(FuelUIText.fillSense(143.9, typical: nil))
    }

    func testFillSenseCustomLitres() {
        XCTAssertEqual(FuelUIText.fillSense(138.9, typical: 143.9, litres: 70), "That’s about £3.50 less on a 70-litre fill.")
    }

    // MARK: updated (an injected clock, never the real one)

    func testUpdatedHoursAgo() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let updated = now.addingTimeInterval(-3 * 3600)
        XCTAssertEqual(FuelUIText.updated(updated, now: now), "Price reported 3 hours ago")
    }

    func testUpdatedMinutesAgo() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let updated = now.addingTimeInterval(-90)
        XCTAssertEqual(FuelUIText.updated(updated, now: now), "Price reported 1 minute ago")
    }

    func testUpdatedNilDate() {
        XCTAssertNil(FuelUIText.updated(nil, now: Date()))
    }

    // MARK: spoken text

    func testSpokenPence() {
        XCTAssertEqual(FuelUIText.spokenPence(143.9), "143.9 pence per litre")
    }

    func testSpokenLevelTypical() {
        XCTAssertEqual(FuelUIText.spokenLevel(.typical), "Typical for London")
    }

    func testSpokenLevelLowAndHigh() {
        XCTAssertEqual(FuelUIText.spokenLevel(.low), "Cheaper than typical in London")
        XCTAssertEqual(FuelUIText.spokenLevel(.high), "Dearer than typical in London")
    }
}

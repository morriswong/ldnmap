import SwiftUI
import XCTest

@MainActor final class SheetHeightsTests: XCTestCase {
    func testClosingAPageGoesBackToTheHeightBeforeIt() {
        for before in [SheetHeight.peek, SheetHeight.half, .large] {
            var heights = SheetHeights()
            let opened = heights.change(from: .home, to: .bay, at: before)
            XCTAssertEqual(opened, before == .large ? .large : SheetHeight.half)
            XCTAssertEqual(heights.change(from: .bay, to: .home, at: .large), before)
        }
    }

    func testPagesOverPagesEachGoBack() {
        var heights = SheetHeights()
        _ = heights.change(from: .home, to: .nearby, at: SheetHeight.peek)
        _ = heights.change(from: .nearby, to: .bay, at: .large)
        XCTAssertEqual(heights.change(from: .bay, to: .nearby, at: SheetHeight.half), .large)
        XCTAssertEqual(heights.change(from: .nearby, to: .home, at: .large), SheetHeight.peek)
    }

    func testAddingACarIsFullHeightAndClosingItGoesBack() {
        var heights = SheetHeights()
        _ = heights.change(from: .home, to: .mycar, at: SheetHeight.peek)
        XCTAssertEqual(heights.change(from: .mycar, to: .addcar, at: SheetHeight.half), .large)
        XCTAssertEqual(heights.change(from: .addcar, to: .mycar, at: .large), SheetHeight.half)
    }

    func testHowItWorksIsFullHeightAndClosingItGoesBack() {
        var heights = SheetHeights()
        XCTAssertEqual(heights.change(from: .home, to: .welcome, at: SheetHeight.half), .large)
        XCTAssertEqual(heights.change(from: .welcome, to: .home, at: .large), SheetHeight.half)
    }

    /// Directions from a bay: its page makes way for the place's, and closing that goes straight home.
    func testAPageReplacedByAnotherIsSkippedOnTheWayBack() {
        var heights = SheetHeights()
        _ = heights.change(from: .home, to: .bay, at: SheetHeight.peek)
        _ = heights.change(from: .bay, to: .place, at: SheetHeight.half)
        XCTAssertEqual(heights.change(from: .place, to: .home, at: SheetHeight.half), SheetHeight.peek)
        // And nothing's left over for next time.
        _ = heights.change(from: .home, to: .place, at: SheetHeight.half)
        XCTAssertEqual(heights.change(from: .place, to: .home, at: SheetHeight.half), SheetHeight.half)
    }

    func testADriveIsLowAndEndsAtHalf() {
        var heights = SheetHeights()
        _ = heights.change(from: .home, to: .nearby, at: .large)
        _ = heights.change(from: .nearby, to: .place, at: .large)
        XCTAssertEqual(heights.change(from: .place, to: .drive, at: .large), SheetHeight.drive)
        XCTAssertEqual(heights.change(from: .drive, to: .nearby, at: SheetHeight.drive), SheetHeight.half)
        XCTAssertEqual(heights.change(from: .nearby, to: .home, at: SheetHeight.half), SheetHeight.half)
    }

    /// The driving height isn't one the sheet can have once the drive is over.
    func testTheDrivingHeightIsNeverGoneBackTo() {
        var heights = SheetHeights()
        _ = heights.change(from: .home, to: .car, at: SheetHeight.drive)
        XCTAssertEqual(heights.change(from: .car, to: .home, at: SheetHeight.half), SheetHeight.half)
    }

    func testForgettingOpensHomeAtHalf() {
        var heights = SheetHeights()
        _ = heights.change(from: .home, to: .bay, at: .large)
        heights.forget()
        XCTAssertEqual(heights.change(from: .bay, to: .home, at: .large), SheetHeight.half)
    }

    /// Only the header at the lowest height, and everything at half: on the smallest iPhone, and at any text size.
    func testWhatsBelowTheHeaderFadesOnlyNearTheLowestHeight() {
        let halfOfAnSE = 300.0
        for peek in [82, 111, 150.0] {
            XCTAssertEqual(SheetFade.opacity(at: peek, peek: peek), 0)
            XCTAssertEqual(SheetFade.opacity(at: peek + 1, peek: peek), 0)     // gone for VoiceOver too, whatever the rounding
            XCTAssertEqual(SheetFade.opacity(at: halfOfAnSE, peek: peek), 1)
        }
        XCTAssertEqual(SheetFade.opacity(at: 127, peek: 82), 0.5, accuracy: 0.001)
    }
}

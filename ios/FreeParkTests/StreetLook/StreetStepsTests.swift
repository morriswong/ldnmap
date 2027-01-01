import CoreLocation
import MapKit
import XCTest

final class StreetStepsTests: XCTestCase {
    private let a = CLLocationCoordinate2D(latitude: 51.4893, longitude: -0.2068)
    private func street(_ name: String, _ line: [CLLocationCoordinate2D]) -> StreetFeature {
        StreetFeature(id: "hf:\(name)\(line[0].latitude)", borough: "hf", name: name, zone: "A", ruleKey: "hf:A", isRedRoute: false, roadClass: 4, lines: [line],
                      box: GeoBox(west: -1, south: 51, east: 1, north: 52))
    }
    private func metres(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double { MKMapPoint(a).distance(to: MKMapPoint(b)) }

    func testBothWaysAlongTheStreet() {
        let steps = StreetSteps.from(a.moved(50, towards: 90), in: [street("A", [a, a.moved(100, towards: 90)])])
        XCTAssertEqual(steps.map { $0.bearing.rounded() }, [90, 270])
        XCTAssertEqual(metres(steps[0].to, a.moved(60, towards: 90)), 0, accuracy: 0.3)
        XCTAssertEqual(metres(steps[1].to, a.moved(40, towards: 90)), 0, accuracy: 0.3)
    }

    /// The signs are on the kerb, so a step never crosses the road.
    func testItStaysOnItsOwnSide() {
        let kerb = a.moved(50, towards: 90).moved(4, towards: 0)
        for step in StreetSteps.from(kerb, in: [street("A", [a, a.moved(100, towards: 90)])]) {
            XCTAssertEqual(metres(step.to, kerb), StreetSteps.metres, accuracy: 0.3)
            XCTAssertGreaterThan(step.to.latitude, a.latitude)
        }
    }

    func testADeadEndHasOneWay() {
        let steps = StreetSteps.from(a.moved(1, towards: 90), in: [street("A", [a, a.moved(100, towards: 90)])])
        XCTAssertEqual(steps.map { $0.bearing.rounded() }, [90])
    }

    /// Streets come in pieces, drawn either way round. The next piece of this one beats a straighter side road.
    func testItGoesOnIntoTheNextPieceOfTheSameStreet() {
        let corner = a.moved(100, towards: 90), on = corner.moved(80, towards: 60)
        let steps = StreetSteps.from(a.moved(98, towards: 90), in: [street("A", [a, corner]), street("B", [corner, corner.moved(80, towards: 90)]), street("A", [on, corner])])
        XCTAssertEqual(metres(steps[0].to, corner.moved(8, towards: 60)), 0, accuracy: 0.5)
    }

    func testASideRoadDoesntTakeTheArrows() {
        let kerb = a.moved(50, towards: 90).moved(5, towards: 0), alley = street("Yard", [a.moved(50, towards: 90), a.moved(50, towards: 90).moved(60, towards: 0)])
        let streets = [street("High Street", [a, a.moved(100, towards: 90)]), alley]
        let steps = StreetSteps.from(kerb, along: "High Street", in: streets)
        XCTAssertEqual(steps.map { $0.bearing.rounded() }, [90, 270])
        XCTAssertEqual(steps.map(\.street), ["High Street", "High Street"])
        XCTAssertEqual(StreetSteps.from(kerb.moved(40, towards: 0), along: "High Street", in: streets).first?.street, "Yard", "too far up it to be on the street")
    }

    func testItNeverTurnsBackOnItselfOrGoesFarOff() {
        let corner = a.moved(100, towards: 90)
        let steps = StreetSteps.from(a.moved(99, towards: 90), in: [street("A", [a, corner]), street("A", [corner, a.moved(3, towards: 0)])])
        XCTAssertEqual(steps.count, 1)
        XCTAssertTrue(StreetSteps.from(a.moved(60, towards: 0), in: [street("A", [a, corner])]).isEmpty)
        XCTAssertTrue(StreetSteps.from(a, in: []).isEmpty)
    }

    func testTheAnswerMakesRoomForTheArrows() {
        for bearing in stride(from: 0.0, to: 360, by: 15) {
            let arrows = [bearing, bearing + 180], height = 52.0
            let bottom = StreetLookLayout.answer(height: height, arrows: arrows) + height / 2
            for arrow in arrows {
                let at = StreetLookLayout.arrow(towards: arrow)
                XCTAssertEqual(hypot(at.x, at.y), 46, accuracy: 0.01)
                XCTAssertLessThan(bottom, at.y - StreetLookLayout.arrowFace / 2)
            }
        }
        XCTAssertEqual(StreetLookLayout.compass(359), "north")
        XCTAssertEqual(StreetLookLayout.compass(136), "south east")
    }
}

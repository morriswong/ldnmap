import CoreLocation
import MapKit
import XCTest

final class StreetSignsTests: XCTestCase {
    private func sign(_ id: String, x: Double, length: Double = 100, _ status: ParkingStatus) -> StreetSigns.Candidate {
        .init(id: id, spot: .init(point: MKMapPoint(x: 1_000_000 + x, y: 1_000_000), length: length), status: status)
    }

    func testStreetsYouCanParkOnGetTheirSignsFirst() {
        let placed = StreetSigns.place([sign("no", x: 0, length: 900, .permit), sign("pay", x: 30, .ctrl)], perPoint: 1)
        XCTAssertEqual(placed.map(\.id), ["pay"], "a longer red street doesn’t push it out")
    }

    func testTheyNeverCrowd() {
        let all = (0..<400).map { sign("\($0)", x: Double($0) * 7, length: Double($0 % 13), [.free, .ctrl, .permit, .unknown][$0 % 4]) }
        let placed = StreetSigns.place(all, perPoint: 1)
        XCTAssertGreaterThan(placed.count, 20)
        for (i, a) in placed.enumerated() { for b in placed.dropFirst(i + 1) { XCTAssertGreaterThanOrEqual(abs(a.spot.point.x - b.spot.point.x), 44) } }
        XCTAssertLessThan(StreetSigns.place(all, perPoint: 4).count, placed.count, "fewer from further out")
        XCTAssertLessThanOrEqual(StreetSigns.place(all, perPoint: 0.01).count, StreetSigns.most)
    }

    func testASignIsHalfwayAlongTheStreet() throws {
        let a = CLLocationCoordinate2D(latitude: 51.5, longitude: -0.1), b = a.moved(30, towards: 90), c = a.moved(100, towards: 90)
        let street = StreetFeature(id: "1", borough: "hf", name: nil, zone: "A", ruleKey: "hf:A", isRedRoute: false, roadClass: 4, lines: [[a, b, c]], box: GeoBox(west: -1, south: 51, east: 1, north: 52))
        let spot = try XCTUnwrap(StreetSigns.spot(on: street))
        XCTAssertEqual(MKMapPoint(a).distance(to: spot.point), 50, accuracy: 1)
    }
}

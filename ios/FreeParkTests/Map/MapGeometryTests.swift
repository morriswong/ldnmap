import CoreLocation
import MapKit
import XCTest

// Sources (including MapGeometry.swift) are compiled straight into this test bundle — no
// `import FreePark`, per project.yml.

final class MapGeometryTests: XCTestCase {

    // MARK: - Point in polygon with holes

    func testPointInsideOuterRingAndOutsideHoleIsInside() {
        let outer = square(center: (0, 0), half: 10)
        let hole = square(center: (0, 0), half: 2)
        let point = CLLocationCoordinate2D(latitude: 5, longitude: 5)
        XCTAssertTrue(MapGeometry.pointInPolygon(point, rings: [outer, hole]))
    }

    func testPointInsideHoleIsOutside() {
        let outer = square(center: (0, 0), half: 10)
        let hole = square(center: (0, 0), half: 2)
        let point = CLLocationCoordinate2D(latitude: 0, longitude: 0)
        XCTAssertFalse(MapGeometry.pointInPolygon(point, rings: [outer, hole]))
    }

    func testPointOutsideOuterRingIsOutside() {
        let outer = square(center: (0, 0), half: 10)
        let point = CLLocationCoordinate2D(latitude: 20, longitude: 20)
        XCTAssertFalse(MapGeometry.pointInPolygon(point, rings: [outer]))
    }

    // MARK: - Smallest zone wins

    func testSmallestZoneWinsWhenZonesOverlap() {
        let point = CLLocationCoordinate2D(latitude: 0, longitude: 0)
        let big = makeZone(id: 1, ruleKey: "b:big", half: 10, label: nil)
        let small = makeZone(id: 2, ruleKey: "b:small", half: 2, label: nil)
        let winner = MapGeometry.zone(containing: point, in: [big, small])
        XCTAssertEqual(winner?.id, small.id)
    }

    func testZoneContainingReturnsNilWhenPointOutsideAll() {
        let zone = makeZone(id: 1, ruleKey: "b:a", half: 2, label: nil)
        let point = CLLocationCoordinate2D(latitude: 50, longitude: 50)
        XCTAssertNil(MapGeometry.zone(containing: point, in: [zone]))
    }

    // MARK: - Nearest point on a line, and its tolerance

    func testNearestPointOnPerpendicularOffset() {
        // A line running due north along longitude 0, from (0,0) to (0,1).
        let line = [CLLocationCoordinate2D(latitude: 0, longitude: 0), CLLocationCoordinate2D(latitude: 0.5, longitude: 0)]
        let target = CLLocationCoordinate2D(latitude: 0.25, longitude: 0.001)
        guard let hit = MapGeometry.nearestPoint(on: [line], to: target) else { return XCTFail("expected a hit") }
        XCTAssertEqual(hit.coordinate.latitude, 0.25, accuracy: 0.001)
        XCTAssertEqual(hit.coordinate.longitude, 0, accuracy: 0.001)
        XCTAssertGreaterThan(hit.distance, 0)
    }

    func testNearestStreetAcceptsWithinToleranceAndRejectsBeyondIt() {
        let line = [CLLocationCoordinate2D(latitude: 0, longitude: 0), CLLocationCoordinate2D(latitude: 0.01, longitude: 0)]
        let street = StreetFeature(id: "b:1", borough: "b", name: "Test St", zone: "A", ruleKey: "b:A",
                                    isRedRoute: false, roadClass: 1, lines: [line],
                                    box: GeoBox(west: -0.01, south: 0, east: 0.01, north: 0.01))
        let target = CLLocationCoordinate2D(latitude: 0.005, longitude: 0.0005)
        let exactDistance = MapGeometry.nearestPoint(on: [line], to: target)!.distance

        // Just inside the tolerance: picked up.
        let hit = MapGeometry.nearestStreet(in: [street], near: target, toleranceMapPoints: exactDistance + 1)
        XCTAssertEqual(hit?.0.id, street.id)

        // Just outside it: rejected, even though it's the only street around.
        let miss = MapGeometry.nearestStreet(in: [street], near: target, toleranceMapPoints: exactDistance - 1)
        XCTAssertNil(miss)
    }

    func testNearestStreetPicksTheCloserOfTwo() {
        let near = [CLLocationCoordinate2D(latitude: 0, longitude: 0), CLLocationCoordinate2D(latitude: 0.01, longitude: 0)]
        let far = [CLLocationCoordinate2D(latitude: 0, longitude: 0.01), CLLocationCoordinate2D(latitude: 0.01, longitude: 0.01)]
        let a = StreetFeature(id: "b:near", borough: "b", name: "Near St", zone: "A", ruleKey: "b:A",
                               isRedRoute: false, roadClass: 1, lines: [near],
                               box: GeoBox(west: -0.01, south: 0, east: 0.01, north: 0.01))
        let b = StreetFeature(id: "b:far", borough: "b", name: "Far St", zone: "A", ruleKey: "b:A",
                               isRedRoute: false, roadClass: 1, lines: [far],
                               box: GeoBox(west: 0, south: 0, east: 0.02, north: 0.01))
        let target = CLLocationCoordinate2D(latitude: 0.005, longitude: 0.0002)
        let hit = MapGeometry.nearestStreet(in: [a, b], near: target, toleranceMapPoints: 1_000_000)
        XCTAssertEqual(hit?.0.id, "b:near")
    }

    // MARK: - Helpers

    private func square(center: (Double, Double), half: Double) -> [CLLocationCoordinate2D] {
        [
            CLLocationCoordinate2D(latitude: center.0 - half, longitude: center.1 - half),
            CLLocationCoordinate2D(latitude: center.0 - half, longitude: center.1 + half),
            CLLocationCoordinate2D(latitude: center.0 + half, longitude: center.1 + half),
            CLLocationCoordinate2D(latitude: center.0 + half, longitude: center.1 - half),
        ]
    }

    func makeZone(id: Int, ruleKey: String, half: Double, label: CLLocationCoordinate2D?, isOutline: Bool = false) -> ZoneFeature {
        let ring = square(center: (0, 0), half: half)
        return ZoneFeature(id: id, borough: "b", zone: String(id), ruleKey: ruleKey, isOutline: isOutline,
                            label: label, polygons: [[ring]],
                            box: GeoBox(west: -half, south: -half, east: half, north: half))
    }
}

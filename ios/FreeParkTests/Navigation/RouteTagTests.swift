import CoreLocation
import MapKit
import XCTest

final class RouteTagTests: XCTestCase {
    private let start = CLLocationCoordinate2D(latitude: 51.5000, longitude: -0.1300)
    /// North to the same end, bulging `side` metres to the east.
    private func route(_ side: Double) -> RoutePlan {
        let a = start.moved(300, towards: 0), b = start.moved(2700, towards: 0), end = start.moved(3000, towards: 0)
        return RoutePlan(name: "\(side)", expectedTime: 600, coordinates: [start, a, a.moved(abs(side), towards: side < 0 ? 270 : 90),
                                                                           b.moved(abs(side), towards: side < 0 ? 270 : 90), b, end], legs: [])
    }
    private func check(_ routes: [RoutePlan], _ spots: [RouteTags.Spot], line: UInt = #line) {
        for s in spots {
            let own = routes.first { $0.id == s.id }!
            XCTAssertLessThan(own.position(of: s.at)?.offset ?? 99, 2, "on its own route", line: line)
        }
    }

    func testEachRouteHasItsTimeOnItsOwnPart() {
        let routes = [route(0.1), route(1200), route(-1200)]
        let spots = RouteTags.spots(for: routes, picked: routes[0].id)
        XCTAssertEqual(spots.count, 3)
        XCTAssertEqual(spots.last?.id, routes[0].id, "the picked one last, as it's on top")
        check(routes, spots)
        for (i, a) in spots.enumerated() { for b in spots[(i + 1)...] { XCTAssertGreaterThan(MKMapPoint(a.at).distance(to: MKMapPoint(b.at)), 300) } }
        for s in spots.dropLast() { XCTAssertGreaterThan(routes[0].position(of: s.at)?.offset ?? 0, 1000) }
    }

    func testARouteOnTheSameRoadsGetsNoneButThePickedOneAlwaysDoes() {
        let routes = [route(0.1), route(5)]
        let spots = RouteTags.spots(for: routes, picked: routes[1].id)
        XCTAssertEqual(spots.map(\.id), [routes[1].id])
        check(routes, spots)
    }

    /// 250 m off is a gap you can see at this size, but not room for a label.
    func testAGreyLabelNeverTouchesThePickedRoute() {
        let routes = [route(0.1), route(250)]
        XCTAssertEqual(RouteTags.spots(for: routes, picked: routes[0].id).map(\.id), [routes[0].id])
        XCTAssertEqual(RouteTags.spots(for: [routes[0], route(900)], picked: routes[0].id).count, 2)
    }

    func testOneRouteAndNone() {
        let one = route(800)
        XCTAssertEqual(RouteTags.spots(for: [one], picked: one.id).count, 1)
        XCTAssertTrue(RouteTags.spots(for: [], picked: nil).isEmpty)
    }

    func testAPointPartWayAlong() throws {
        let r = RoutePlan(name: "", expectedTime: 1, coordinates: [start, start.moved(1000, towards: 0)], legs: [])
        XCTAssertEqual(try XCTUnwrap(r.position(of: XCTUnwrap(r.coordinate(at: 400)))).along, 400, accuracy: 2)
    }
}

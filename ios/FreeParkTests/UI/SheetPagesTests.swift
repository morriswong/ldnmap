import CoreLocation
import SwiftUI
import XCTest

private let here = CLLocationCoordinate2D(latitude: 51.5136, longitude: -0.1340)
@MainActor private final class Finder: RouteFinding {
    var fails = false
    func routes(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D) async throws -> [RoutePlan] {
        if fails { throw URLError(.notConnectedToInternet) }
        return [RoutePlan(name: "A", expectedTime: 600, coordinates: [from, to], legs: [("Arrive at the destination", 1000)])]
    }
    func name(of c: CLLocationCoordinate2D) async -> (title: String, subtitle: String?)? { nil }
}
@MainActor private final class Location: DriveLocating {
    var onFix: ((DriveFix) -> Void)?
    func current() async throws -> CLLocationCoordinate2D { here.moved(1000, towards: 180) }
    func start() {}
    func stop() {}
}
@MainActor private final class Voice: DriveSpeaking { func say(_ text: String) {}; func stop() {} }

/// Where closing directions and drives leads: back to what they were asked from.
@MainActor final class SheetPagesTests: XCTestCase {
    private var model: AppModel!, finder: Finder!, location: Location!, nav: Navigator!, fuel: FuelModel!, pages: SheetPages!
    private let street = StreetFeature(id: "t:1", borough: "t", name: "Test Street", zone: "T", ruleKey: "t:T", isRedRoute: false,
                                       roadClass: 4, lines: [[here, here.moved(50, towards: 0)]], box: GeoBox(west: -0.14, south: 51.51, east: -0.13, north: 51.52))

    override func setUp() async throws {
        model = AppModel(rules: DevRules(), data: DevParkingData())
        finder = Finder(); location = Location()
        nav = Navigator(finder: finder, location: location, voice: Voice())
        fuel = FuelModel(data: StubFuelData([]))
        pages = SheetPages(model: model, navigator: nav, fuel: fuel)
    }
    private func streetDirections() async {
        model.selection = .street(street, at: here)
        XCTAssertEqual(pages.page, .bay)
        await nav.directions(to: here, title: "Test Street")
        XCTAssertEqual(pages.page, .place)
        XCTAssertTrue(nav.isGuiding)
    }

    func testClosingAStreetsRoutesGoesBackToTheStreet() async {
        await streetDirections()
        pages.close()
        XCTAssertEqual(pages.page, .bay)
        XCTAssertFalse(nav.isGuiding)
        XCTAssertEqual(model.cameraTarget?.latitude ?? 0, here.latitude, accuracy: 1e-6)
        pages.close()
        XCTAssertEqual(pages.page, .home)
    }

    func testEndingADriveEarlyGoesBackToTheStreet() async {
        await streetDirections()
        nav.start()
        XCTAssertEqual(pages.page, .drive)
        pages.close()
        XCTAssertEqual(pages.page, .bay)
    }

    func testClosingAFailedSearchForRoutesGoesBackToo() async {
        finder.fails = true
        await streetDirections()
        XCTAssertNotNil(nav.error)
        pages.close()
        XCTAssertEqual(pages.page, .bay)
        XCTAssertNil(nav.error)
    }

    func testDoneOnArrivalGoesHome() async {
        await streetDirections()
        nav.start()
        location.onFix?(DriveFix(coordinate: here, accuracy: 5, speed: 5, course: nil))
        XCTAssertEqual(nav.phase, .arrived)
        XCTAssertFalse(nav.isGuiding, "the parking is back on the map")
        pages.close()
        XCTAssertEqual(pages.page, .home)
    }

    func testAStationsRoutesGoBackToTheStation() async {
        fuel.selectedID = "one"
        await nav.directions(to: here, title: "Shell")
        pages.close()
        XCTAssertEqual(pages.page, .station)
    }

    func testAPlacesRoutesGoBackToThePlace() async {
        await nav.pick(here, title: "Liberty")
        await nav.findRoutes()
        XCTAssertTrue(nav.isGuiding)
        pages.close()
        XCTAssertEqual(pages.page, .place)
        XCTAssertFalse(nav.isGuiding)
        XCTAssertEqual(nav.place?.title, "Liberty")
        pages.close()
        XCTAssertEqual(pages.page, .home)
    }

    func testFuelPricesHaveAWayBackHome() async {
        await fuel.show(.fuel)
        XCTAssertEqual(pages.page, .fuel)
        fuel.selectedID = "one"
        pages.close()
        XCTAssertEqual(pages.page, .fuel, "a station closes to the prices")
        pages.open(.trends); pages.close()
        XCTAssertEqual(pages.page, .fuel, "and so do the trends")
        pages.close()
        XCTAssertEqual(pages.page, .home)
        XCTAssertFalse(fuel.isOn, "the parking is back on the map")
    }

    func testFuelPricesPickedFromTheMapsListOpenWhenItCloses() async {
        pages.open(.map)
        await fuel.show(.fuel)
        XCTAssertEqual(pages.page, .map)
        pages.close()
        XCTAssertEqual(pages.page, .fuel)
        pages.goHome()
        XCTAssertEqual(pages.page, .home)
    }

    func testFuelPricesLeaveRoomForTheMapAndHomeComesBackAsItWas() {
        var heights = SheetHeights()
        XCTAssertEqual(heights.change(from: .home, to: .fuel, at: .large), SheetHeight.half)
        XCTAssertEqual(heights.change(from: .fuel, to: .station, at: SheetHeight.peek), SheetHeight.half)
        XCTAssertEqual(heights.change(from: .station, to: .fuel, at: SheetHeight.half), SheetHeight.peek)
        XCTAssertEqual(heights.change(from: .fuel, to: .home, at: SheetHeight.half), .large)
    }

    func testHalfIsTallerOnAShortPhone() {
        XCTAssertEqual(SheetHeight.halfFraction(of: .init(width: 402, height: 874)), 0.5)       // iPhone 17
        XCTAssertEqual(SheetHeight.homePoints(360, screen: 874), 360); XCTAssertEqual(SheetHeight.homePoints(900, screen: 1000), 660, "there’s always some map")
        XCTAssertEqual(SheetHeight.homePoints(20, screen: 1000), 330)
        XCTAssertEqual(SheetHeight.halfFraction(of: .init(width: 440, height: 956)), 0.5)
        XCTAssertEqual(SheetHeight.halfFraction(of: .init(width: 375, height: 812)), 0.56, accuracy: 0.01)
        XCTAssertEqual(SheetHeight.halfFraction(of: .init(width: 375, height: 667)), 0.69, accuracy: 0.01)       // iPhone SE
    }

    func testTheRoutesSheetGrowsWithTheListAndLeavesAMap() {
        XCTAssertLessThan(SheetHeight.routePoints(1), SheetHeight.routePoints(3))
        XCTAssertEqual(SheetHeight.routePoints(0), SheetHeight.routePoints(1))
        XCTAssertLessThanOrEqual(SheetHeight.routePoints(9), 480)
    }
}

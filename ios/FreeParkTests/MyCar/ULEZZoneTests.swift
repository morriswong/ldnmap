import CoreLocation
import XCTest

/// Where the ULEZ is, on the boundary bundled with the app, and what a card says about it.
@MainActor final class ULEZZoneTests: XCTestCase {
    private let soho = CLLocationCoordinate2D(latitude: 51.5136, longitude: -0.1337), watford = CLLocationCoordinate2D(latitude: 51.6565, longitude: -0.3965)
    private let petrol = CarFacts(fuel: "Petrol", firstUsed: "2015-03-14"), oldDiesel = CarFacts(fuel: "HEAVY OIL", firstUsed: "2010-03")
    private func at(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 12) -> Date { ParkedText.london.date(from: DateComponents(year: y, month: mo, day: d, hour: h))! }
    private func loaded() async -> ULEZZone {
        let zone = ULEZZone()
        await zone.load()
        return zone
    }

    func testInsideAndOutside() async {
        let zone = await loaded()
        XCTAssertFalse(zone.polygons.isEmpty)
        for (name, lat, lng) in [("Soho", 51.5136, -0.1337), ("Heathrow Terminal 5", 51.472, -0.488), ("Kingston", 51.4123, -0.3007), ("Romford", 51.5768, 0.1827), ("Biggin Hill", 51.313, 0.0357)] {
            let c = CLLocationCoordinate2D(latitude: lat, longitude: lng)
            XCTAssertTrue(zone.contains(c), name); XCTAssertFalse(zone.isNearEdge(c), name)
        }
        for (name, lat, lng) in [("Watford", 51.6565, -0.3965), ("Epsom", 51.336, -0.2674), ("Dartford", 51.4467, 0.2166), ("Slough", 51.5105, -0.595)] {
            let c = CLLocationCoordinate2D(latitude: lat, longitude: lng)
            XCTAssertFalse(zone.contains(c), name); XCTAssertFalse(zone.isNearEdge(c), name)
        }
    }

    /// A square kilometre or so, whose west side is a line due north.
    func testNearTheEdge() {
        let west = -0.1, south = 51.5
        let corners = [(south, west), (south, west + 0.015), (south + 0.01, west + 0.015), (south + 0.01, west), (south, west)]
        let zone = ULEZZone(polygons: [[corners.map { CLLocationCoordinate2D(latitude: $0.0, longitude: $0.1) }]])
        let edge = CLLocationCoordinate2D(latitude: south + 0.005, longitude: west)
        for (metres, near) in [(40.0, true), (60.0, false)] {
            XCTAssertEqual(zone.isNearEdge(edge.moved(metres, towards: 90)), near); XCTAssertEqual(zone.isNearEdge(edge.moved(metres, towards: 270)), near)
        }
        XCTAssertTrue(zone.contains(edge.moved(40, towards: 90))); XCTAssertFalse(zone.contains(edge.moved(40, towards: 270)))
        XCTAssertEqual(note(edge.moved(40, towards: 90), zone), "At the edge of the ULEZ: check the signs")
        XCTAssertEqual(note(edge.moved(40, towards: 270), zone), "At the edge of the ULEZ: check the signs")
    }

    private lazy var model = AppModel(rules: DevRules(), data: DevParkingData())
    private func note(_ c: CLLocationCoordinate2D, _ zone: ULEZZone, car: CarFacts? = nil, today: Date? = nil) -> String? {
        model.car = car
        return model.ulezNote(at: c, zone: zone, today: today ?? at(2026, 12, 30))
    }

    func testWording() async {
        let zone = await loaded()
        let unsure = "In the ULEZ: £12.50 on any day you drive, unless your car meets the standard"
        XCTAssertEqual(note(watford, zone, car: oldDiesel), "Outside the ULEZ")
        XCTAssertEqual(note(soho, zone, car: petrol), "In the ULEZ: probably no charge for your car")
        XCTAssertEqual(note(soho, zone, car: oldDiesel), "In the ULEZ: probably £12.50 on any day you drive")
        XCTAssertEqual(note(soho, zone), unsure); XCTAssertEqual(note(soho, zone, car: CarFacts()), unsure)
        XCTAssertEqual(note(soho, zone, car: CarFacts(fuel: "Diesel", firstUsed: "2014-03")), unsure)
    }

    func testChristmasDayOnlyWhenTheMapShowsNow() async {
        let zone = await loaded(), christmas = "In the ULEZ: no charge on Christmas Day"
        XCTAssertEqual(note(soho, zone, car: oldDiesel, today: at(2026, 12, 25, 0)), christmas); XCTAssertEqual(note(soho, zone, today: at(2026, 12, 25, 23)), christmas)
        XCTAssertNotEqual(note(soho, zone, today: at(2026, 12, 26, 0)), christmas)
        XCTAssertEqual(note(watford, zone, today: at(2026, 12, 25)), "Outside the ULEZ")
        model.pick(ParkingMoment(day: 2, minutes: 600))
        XCTAssertEqual(note(soho, zone, car: oldDiesel, today: at(2026, 12, 25)), "In the ULEZ: probably £12.50 on any day you drive")
    }

    func testNothingUntilTheZoneHasLoaded() { XCTAssertNil(note(soho, ULEZZone())) }
}

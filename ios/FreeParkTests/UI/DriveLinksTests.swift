import CoreLocation
import XCTest

final class DriveLinksTests: XCTestCase {
    private let point = CLLocationCoordinate2D(latitude: 51.507351, longitude: -0.127758)

    func testAppleMapsAlwaysShows() {
        let rows = DriveLinks.rows(to: point) { _ in false }
        XCTAssertEqual(rows.map(\.id), ["apple"])
        XCTAssertEqual(rows[0].url.absoluteString,
                        "https://maps.apple.com/?daddr=51.507351,-0.127758&dirflg=d")
    }

    func testGoogleAndWazeOnlyWhenInstalled() {
        let rows = DriveLinks.rows(to: point) { scheme in
            scheme == "comgooglemaps://" || scheme == "waze://"
        }
        XCTAssertEqual(rows.map(\.id), ["apple", "google", "waze"])
    }

    func testOnlyWazeInstalled() {
        let rows = DriveLinks.rows(to: point) { $0 == "waze://" }
        XCTAssertEqual(rows.map(\.id), ["apple", "waze"])
    }

    func testGoogleMapsURL() {
        let rows = DriveLinks.rows(to: point) { $0 == "comgooglemaps://" }
        let google = rows.first { $0.id == "google" }
        XCTAssertEqual(google?.url.absoluteString,
                        "https://www.google.com/maps/dir/?api=1&destination=51.507351,-0.127758&travelmode=driving")
    }

    func testWazeURL() {
        let rows = DriveLinks.rows(to: point) { $0 == "waze://" }
        let waze = rows.first { $0.id == "waze" }
        XCTAssertEqual(waze?.url.absoluteString, "https://waze.com/ul?ll=51.507351,-0.127758&navigate=yes")
    }

    func testLabels() {
        XCTAssertEqual(DriveApp.apple.label, "Apple Maps")
        XCTAssertEqual(DriveApp.google.label, "Google Maps")
        XCTAssertEqual(DriveApp.waze.label, "Waze")
    }
}

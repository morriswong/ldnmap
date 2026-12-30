import CoreLocation
import XCTest

final class DriveLinksTests: XCTestCase {
    private let point = CLLocationCoordinate2D(latitude: 51.507351, longitude: -0.127758)

    func testAppleMapsAlwaysShows() {
        XCTAssertEqual(DriveApp.installed { _ in false }, [.apple])
        XCTAssertEqual(DriveApp.apple.url(to: point).absoluteString,
                        "https://maps.apple.com/?daddr=51.507351,-0.127758&dirflg=d")
    }

    func testGoogleAndWazeOnlyWhenInstalled() {
        XCTAssertEqual(DriveApp.installed { ["comgooglemaps://", "waze://"].contains($0) }, [.apple, .google, .waze])
    }

    /// Beside Directions: the ones someone chose to install come first.
    func testTheMenuBesideDirectionsHasOnlyWhatsInstalled() {
        XCTAssertEqual(DriveApp.offered([.apple, .google, .waze]), [.google, .waze, .apple])
        XCTAssertEqual(DriveApp.offered([.apple, .waze]), [.waze, .apple])
        XCTAssertEqual(DriveApp.offered([.apple]), [.apple])
    }

    func testOnlyWazeInstalled() {
        XCTAssertEqual(DriveApp.installed { $0 == "waze://" }, [.apple, .waze])
    }

    func testGoogleMapsURL() {
        XCTAssertEqual(DriveApp.google.url(to: point).absoluteString,
                        "https://www.google.com/maps/dir/?api=1&destination=51.507351,-0.127758&travelmode=driving")
    }

    /// Without navigate=yes, which would set off before a route is chosen.
    func testWazeURL() {
        XCTAssertEqual(DriveApp.waze.url(to: point).absoluteString, "https://waze.com/ul?ll=51.507351,-0.127758")
    }

    func testLabels() {
        XCTAssertEqual(DriveApp.apple.label, "Apple Maps")
        XCTAssertEqual(DriveApp.google.label, "Google Maps")
        XCTAssertEqual(DriveApp.waze.label, "Waze")
    }
}

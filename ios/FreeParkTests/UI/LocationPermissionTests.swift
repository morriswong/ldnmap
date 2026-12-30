import CoreLocation
import XCTest

final class LocationPermissionTests: XCTestCase {
    func testNotDeterminedAsksForPermission() {
        XCTAssertEqual(LocationPermissionState.notDetermined.tapAction, .requestPermission)
    }

    func testAuthorizedAsksForLocation() {
        XCTAssertEqual(LocationPermissionState.authorized.tapAction, .requestLocation)
    }

    func testDeniedShowsSettingsAlert() {
        XCTAssertEqual(LocationPermissionState.denied.tapAction, .showSettingsAlert)
    }

    func testOnlyARecentRoughlyRightPlaceIsWorthOpeningTheMapAt() {
        let now = Date()
        func place(minutesAgo: Double, accuracy: Double) -> CLLocation {
            CLLocation(coordinate: CLLocationCoordinate2D(latitude: 51.5, longitude: -0.1), altitude: 0, horizontalAccuracy: accuracy,
                       verticalAccuracy: -1, timestamp: now.addingTimeInterval(-minutesAgo * 60))
        }
        XCTAssertTrue(LocationPermission.isUseful(place(minutesAgo: 5, accuracy: 65), now: now))
        XCTAssertFalse(LocationPermission.isUseful(place(minutesAgo: 60, accuracy: 10), now: now))
        XCTAssertFalse(LocationPermission.isUseful(place(minutesAgo: 1, accuracy: 5000), now: now))
        XCTAssertFalse(LocationPermission.isUseful(place(minutesAgo: 1, accuracy: -1), now: now))
    }

    func testAuthorizationStatusMapping() {
        XCTAssertEqual(CLAuthorizationStatus.notDetermined.permissionState, .notDetermined)
        XCTAssertEqual(CLAuthorizationStatus.authorizedWhenInUse.permissionState, .authorized)
        XCTAssertEqual(CLAuthorizationStatus.authorizedAlways.permissionState, .authorized)
        XCTAssertEqual(CLAuthorizationStatus.denied.permissionState, .denied)
        XCTAssertEqual(CLAuthorizationStatus.restricted.permissionState, .denied)
    }
}

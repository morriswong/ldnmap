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

    func testAuthorizationStatusMapping() {
        XCTAssertEqual(CLAuthorizationStatus.notDetermined.permissionState, .notDetermined)
        XCTAssertEqual(CLAuthorizationStatus.authorizedWhenInUse.permissionState, .authorized)
        XCTAssertEqual(CLAuthorizationStatus.authorizedAlways.permissionState, .authorized)
        XCTAssertEqual(CLAuthorizationStatus.denied.permissionState, .denied)
        XCTAssertEqual(CLAuthorizationStatus.restricted.permissionState, .denied)
    }
}

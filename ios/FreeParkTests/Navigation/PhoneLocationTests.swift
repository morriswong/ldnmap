import CoreLocation
import XCTest

final class PhoneLocationTests: XCTestCase {
    private func place(accuracy: Double) -> CLLocation {
        CLLocation(coordinate: CLLocationCoordinate2D(latitude: 51.5, longitude: -0.13), altitude: 0, horizontalAccuracy: accuracy,
                   verticalAccuracy: -1, timestamp: Date())
    }
    private func problem(accuracy: Double, isExact: Bool = true) -> DriveError? {
        do { _ = try DriveLocation.usable(place(accuracy: accuracy), isExact: isExact).get(); return nil } catch { return error as? DriveError }
    }

    func testOnlyACloseEnoughPlaceStartsARouteOrASearch() {
        XCTAssertNil(problem(accuracy: 5))
        XCTAssertNil(problem(accuracy: 200))
        XCTAssertEqual(problem(accuracy: 1400), .noLocation)     // from a phone mast
        XCTAssertEqual(problem(accuracy: -1), .noLocation)       // no place at all
        XCTAssertEqual(problem(accuracy: 3000, isExact: false), .tooVague)
        XCTAssertEqual(problem(accuracy: 5, isExact: false), .tooVague)
    }

    func testTheMapOnlyGoesToThePhoneWhileThatIsStillWanted() {
        let asked = Date()
        func isWanted(touched: Date? = nil, hasNewPick: Bool = false, isDriving: Bool = false) -> Bool {
            LocationPermission.isStillWanted(asked: asked, touched: touched, hasNewPick: hasNewPick, isDriving: isDriving)
        }
        XCTAssertTrue(isWanted())
        XCTAssertTrue(isWanted(touched: asked - 1))
        XCTAssertFalse(isWanted(touched: asked + 1))
        XCTAssertFalse(isWanted(hasNewPick: true))
        XCTAssertFalse(isWanted(isDriving: true))
    }

    @MainActor func testOneRequestForThePhonesPlaceIsAnsweredOnce() async {
        let location = LocationPermission(), manager = CLLocationManager()
        var told = 0
        func settle() async { for _ in 0..<20 { await Task.yield() } }
        location.locate { _ in told += 1 }
        location.locationManager(manager, didUpdateLocations: [place(accuracy: 5)])
        await settle()
        location.locationManager(manager, didUpdateLocations: [place(accuracy: 5)])
        await settle()
        XCTAssertEqual(told, 1)

        location.locate { _ in told += 1 }
        location.locationManager(manager, didFailWithError: CLError(.locationUnknown))
        await settle()
        location.locationManager(manager, didUpdateLocations: [place(accuracy: 5)])
        await settle()
        XCTAssertEqual(told, 1, "a request that failed is over")
    }
}

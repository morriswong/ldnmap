import MapKit
import XCTest

@MainActor final class MapCameraTests: XCTestCase {
    private let size = CGSize(width: 400, height: 860)
    private let place = CLLocationCoordinate2D(latitude: 51.5556, longitude: -0.1746)

    func testAPlaceLandsAboveAHalfHeightSheetAtStreetLevel() {
        let far = MKCoordinateSpan(latitudeDelta: 0.5, longitudeDelta: 0.5)
        let r = ParkingMapView.Coordinator.rect(showing: place, from: .world, span: far, size: size)
        let p = MKMapPoint(place)
        XCTAssertEqual((p.y - r.minY) / r.height, 0.34, accuracy: 0.001)
        XCTAssertEqual((p.x - r.minX) / r.width, 0.5, accuracy: 0.001)
        XCTAssertLessThan(MKCoordinateRegion(r).span.longitudeDelta, AppModel.streetSpan)
    }

    func testAlreadyAtStreetLevelKeepsTheZoom() {
        let near = MKCoordinateRegion(center: .init(latitude: 51.5, longitude: -0.1), latitudinalMeters: 400, longitudinalMeters: 200)
        let visible = MKMapRect(x: 0, y: 0, width: 2000, height: 4300)
        let r = ParkingMapView.Coordinator.rect(showing: place, from: visible, span: near.span, size: size)
        XCTAssertEqual(r.width, 2000, accuracy: 0.001)
    }

    func testAWidthAskedForWins() {
        let near = MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.005)
        let r = ParkingMapView.Coordinator.rect(showing: place, from: .world, span: near, size: size, width: 0.0035)
        XCTAssertEqual(r.width / MKMapSize.world.width * 360, 0.0035, accuracy: 1e-9)
        XCTAssertEqual((MKMapPoint(place).y - r.minY) / r.height, 0.34, accuracy: 0.001)
    }

    func testAPlaceAlreadyThereDoesNotMoveTheMap() {
        XCTAssertTrue(ParkingMapView.Coordinator.isInPlace(CGPoint(x: 210, y: 860 * 0.34 + 15), size: size))
        XCTAssertFalse(ParkingMapView.Coordinator.isInPlace(CGPoint(x: 200, y: 430), size: size), "in the middle: behind the sheet's edge")
        XCTAssertFalse(ParkingMapView.Coordinator.isInPlace(CGPoint(x: 90, y: 860 * 0.34), size: size))
        XCTAssertFalse(ParkingMapView.Coordinator.isInPlace(.zero, size: .zero))

        let map = MKMapView(frame: CGRect(origin: .zero, size: size))
        let coordinator = ParkingMapView.Coordinator(model: AppModel(rules: DevRules(), data: DevParkingData()))
        coordinator.moveCamera(to: place, mapView: map)
        let before = map.centerCoordinate
        coordinator.moveCamera(to: place.moved(10, towards: 90), mapView: map)
        XCTAssertEqual(map.centerCoordinate.latitude, before.latitude, accuracy: 1e-9)
        XCTAssertEqual(map.centerCoordinate.longitude, before.longitude, accuracy: 1e-9)
    }

    func testTheMapsWidthIsTheSameHoweverItsTurned() {
        let map = MKMapView(frame: CGRect(origin: .zero, size: size))
        map.setRegion(MKCoordinateRegion(center: place, span: MKCoordinateSpan(latitudeDelta: 0.001, longitudeDelta: 0.005)), animated: false)
        let straight = MapGeometry.width(of: map)
        let turned = map.camera
        turned.heading = 90
        map.camera = turned
        XCTAssertEqual(MapGeometry.width(of: map), straight, accuracy: straight * 0.05)
    }
}

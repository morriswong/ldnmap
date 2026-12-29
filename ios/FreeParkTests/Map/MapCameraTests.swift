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
}

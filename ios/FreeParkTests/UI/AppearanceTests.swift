import MapKit
import XCTest
@testable import FreePark

@MainActor final class AppearanceTests: XCTestCase {
    func testEachChoiceSetsTheWindow() {
        let window = UIWindow()
        let probe = WindowAppearance.Probe()
        probe.style = Appearance.dark.style   // chosen before the view is on screen, as at launch
        window.addSubview(probe)
        XCTAssertEqual(window.overrideUserInterfaceStyle, .dark)
        probe.style = Appearance.light.style
        XCTAssertEqual(window.overrideUserInterfaceStyle, .light)
        probe.style = Appearance.automatic.style
        XCTAssertEqual(window.overrideUserInterfaceStyle, .unspecified)
    }
}

@MainActor final class MapColourTests: XCTestCase {
    /// The app can be dark while the iPhone is light, and the other way round.
    func testMapLinesFollowTheMapsOwnSetting() throws {
        let navigator = Navigator(finder: AppleRouteFinder(), location: DriveLocation(), voice: DriveVoice())
        let coordinator = ParkingMapView.Coordinator(model: AppModel(rules: RulesEngine(), data: ParkingStore()), navigator: navigator)
        for style in [UIUserInterfaceStyle.dark, .light] {
            // In a window, as in the app: a view on its own doesn't take on a new setting.
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
            let map = MKMapView()
            window.addSubview(map)
            window.isHidden = false
            window.overrideUserInterfaceStyle = style
            window.updateTraitsIfNeeded()
            map.updateTraitsIfNeeded()
            XCTAssertEqual(map.traitCollection.userInterfaceStyle, style)
            let r = try XCTUnwrap(coordinator.mapView(map, rendererFor: CongestionZoneOverlay([])) as? MKOverlayPathRenderer)
            let wanted = UIColor.congestion.resolvedColor(with: UITraitCollection(userInterfaceStyle: style)).withAlphaComponent(0.9)
            XCTAssertEqual(r.strokeColor, wanted)
        }
    }
}

import CoreLocation
import MapKit
import XCTest

/// Not pass/fail performance gates (device speed varies too much for that) — these print the
/// main-thread time to regroup and apply overlays for real data, which the task asks to report.
/// Run them directly (bypassing test.sh's grep, which filters out plain `print()` lines):
///   xcrun simctl spawn "iPhone Air" <xctest path> -XCTest MapPerformanceTests <bundle path>
final class MapPerformanceTests: XCTestCase {

    @MainActor
    func testRegroupAndApplyAllZones() async throws {
        let data = DevParkingData()
        let zones = try await data.loadZones()
        XCTAssertGreaterThan(zones.count, 1000, "expected the real zones.geojson (1,165 zones)")

        let ruleKeys = DevRules.allRuleKeys()
        let options: [ParkingStatus] = [.ctrl, .free, .permit, .unknown]
        var statuses = Dictionary(uniqueKeysWithValues: ruleKeys.map { ($0, options[abs($0.hashValue) % options.count]) })

        let model = AppModel(rules: DevRules(), data: data)
        let coordinator = ParkingMapView.Coordinator(model: model)
        let mapView = MKMapView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))

        let first = time {
            coordinator.apply(zones: zones, streets: [], statuses: statuses, congestionZone: [],
                               showsParking: true, showsCongestion: false, selection: nil, to: mapView)
        }
        print("PERF first-apply zones=\(zones.count) ms=\(format(first))")

        // Every rule's status shifts by one (as a real moment change would): regroup, same count.
        statuses = statuses.mapValues { options[(options.firstIndex(of: $0)! + 1) % options.count] }
        let momentChange = time {
            coordinator.apply(zones: zones, streets: [], statuses: statuses, congestionZone: [],
                               showsParking: true, showsCongestion: false, selection: nil, to: mapView)
        }
        print("PERF moment-change-apply zones=\(zones.count) ms=\(format(momentChange))")

        // No change at all: every group's signature matches, so nothing should be touched.
        let noChange = time {
            coordinator.apply(zones: zones, streets: [], statuses: statuses, congestionZone: [],
                               showsParking: true, showsCongestion: false, selection: nil, to: mapView)
        }
        print("PERF no-change-apply zones=\(zones.count) ms=\(format(noChange))")
    }

    @MainActor
    func testRegroupAndApplyDenseStreetView() async throws {
        let data = DevParkingData()
        // Roughly Soho, at street zoom (a dense tangle of short pieces with differing rules).
        let box = GeoBox(west: -0.145, south: 51.508, east: -0.125, north: 51.518)
        let streets = try await data.streets(in: box)
        XCTAssertGreaterThan(streets.count, 0, "expected real streets near Soho")

        let options: [ParkingStatus] = [.ctrl, .free, .permit, .unknown]
        let ruleKeys = Set(streets.map { $0.ruleKey })
        let statuses = Dictionary(uniqueKeysWithValues: ruleKeys.map { ($0, options[abs($0.hashValue) % options.count]) })

        let model = AppModel(rules: DevRules(), data: data)
        let coordinator = ParkingMapView.Coordinator(model: model)
        let mapView = MKMapView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))

        let elapsed = time {
            coordinator.apply(zones: [], streets: streets, statuses: statuses, congestionZone: [],
                               showsParking: true, showsCongestion: false, selection: nil, to: mapView)
        }
        print("PERF dense-street-apply streets=\(streets.count) ms=\(format(elapsed))")
    }

    private func time(_ body: () -> Void) -> Double {
        let start = CFAbsoluteTimeGetCurrent()
        body()
        return (CFAbsoluteTimeGetCurrent() - start) * 1000
    }

    private func format(_ ms: Double) -> String { String(format: "%.2f", ms) }
}

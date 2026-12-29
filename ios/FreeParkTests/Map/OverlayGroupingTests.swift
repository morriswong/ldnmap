import CoreLocation
import MapKit
import XCTest

final class OverlayGroupingTests: XCTestCase {

    // MARK: - Grouping by status

    func testZonesGroupByStatus() {
        let zones = [
            zone(id: 1, ruleKey: "b:a"),
            zone(id: 2, ruleKey: "b:b"),
            zone(id: 3, ruleKey: "b:c"),     // no entry in statuses -> unknown
        ]
        let statuses: [String: ParkingStatus] = ["b:a": .free, "b:b": .ctrl]
        let g = ParkingOverlayGrouping.groupZones(zones, statuses: statuses)
        XCTAssertEqual(Set(g.idsByStatus[.free] ?? []), [1])
        XCTAssertEqual(Set(g.idsByStatus[.ctrl] ?? []), [2])
        XCTAssertEqual(Set(g.idsByStatus[.unknown] ?? []), [3])
        XCTAssertNil(g.idsByStatus[.permit])
    }

    func testOutlineZonesAreKeptApartFromStatusGroups() {
        let zones = [zone(id: 1, ruleKey: "b:", isOutline: true), zone(id: 2, ruleKey: "b:a")]
        let g = ParkingOverlayGrouping.groupZones(zones, statuses: ["b:a": .free])
        XCTAssertEqual(g.outlineIds, [1])
        XCTAssertFalse((g.idsByStatus.values.flatMap { $0 }).contains(1))
    }

    // MARK: - Red route overrides

    func testRedRouteOverridesItsRuleStatus() {
        let streets = [
            street(id: "b:1", ruleKey: "b:a", isRedRoute: true),
            street(id: "b:2", ruleKey: "b:a", isRedRoute: false),
        ]
        let g = ParkingOverlayGrouping.groupStreets(streets, statuses: ["b:a": .free])
        XCTAssertEqual(g.redIds, ["b:1"])
        XCTAssertEqual(g.idsByStatus[.free], ["b:2"])
        XCTAssertFalse((g.idsByStatus.values.flatMap { $0 }).contains("b:1"))
    }

    // MARK: - Signature: order-independent, sensitive to real membership changes

    func testSignatureIgnoresOrder() {
        XCTAssertEqual(ParkingOverlayGrouping.signature(["a", "b", "c"]),
                        ParkingOverlayGrouping.signature(["c", "a", "b"]))
    }

    func testSignatureChangesWithMembership() {
        XCTAssertNotEqual(ParkingOverlayGrouping.signature(["a", "b"]), ParkingOverlayGrouping.signature(["a"]))
        XCTAssertNotEqual(ParkingOverlayGrouping.signature([1, 2]), ParkingOverlayGrouping.signature([1, 3]))
    }

    // MARK: - Only changed groups replaced (through the real Coordinator and a real MKMapView)

    @MainActor
    func testOnlyTheChangedStatusGroupIsReplaced() {
        let model = AppModel(rules: NullRules(), data: NullData())
        let coordinator = ParkingMapView.Coordinator(model: model)
        let mapView = MKMapView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))

        let zones = [zone(id: 1, ruleKey: "b:a"), zone(id: 2, ruleKey: "b:b"), zone(id: 3, ruleKey: "b:c")]
        let statuses1: [String: ParkingStatus] = ["b:a": .free, "b:b": .ctrl, "b:c": .permit]
        coordinator.apply(zones: zones, streets: [], statuses: statuses1, congestionZone: [],
                           showsParking: true, showsCongestion: false, selection: nil, to: mapView)

        let freeOverlay = mapView.overlays.first { ($0 as? ZoneStatusOverlay)?.status == .free }
        let ctrlOverlay = mapView.overlays.first { ($0 as? ZoneStatusOverlay)?.status == .ctrl }
        let permitOverlay = mapView.overlays.first { ($0 as? ZoneStatusOverlay)?.status == .permit }
        XCTAssertNotNil(freeOverlay); XCTAssertNotNil(ctrlOverlay); XCTAssertNotNil(permitOverlay)

        // Only zone 3 changes status (permit -> free); zones 1 and 2 keep theirs.
        let statuses2: [String: ParkingStatus] = ["b:a": .free, "b:b": .ctrl, "b:c": .free]
        coordinator.apply(zones: zones, streets: [], statuses: statuses2, congestionZone: [],
                           showsParking: true, showsCongestion: false, selection: nil, to: mapView)

        let ctrlOverlayAfter = mapView.overlays.first { ($0 as? ZoneStatusOverlay)?.status == .ctrl }
        let permitOverlayAfter = mapView.overlays.first { ($0 as? ZoneStatusOverlay)?.status == .permit }
        let freeOverlayAfter = mapView.overlays.first { ($0 as? ZoneStatusOverlay)?.status == .free }

        // Unaffected group: the exact same overlay instance is still on the map.
        XCTAssertTrue(ctrlOverlay === ctrlOverlayAfter, "an untouched status group's overlay should not be rebuilt")
        // The permit group lost its only member: gone.
        XCTAssertNil(permitOverlayAfter)
        XCTAssertNotNil(permitOverlay)
        // The free group's membership changed, so it's a new overlay (not the same instance).
        XCTAssertFalse(freeOverlay === freeOverlayAfter)
        XCTAssertNotNil(freeOverlayAfter)
    }

    @MainActor
    func testRepeatedApplyWithNoChangesTouchesNoOverlay() {
        let model = AppModel(rules: NullRules(), data: NullData())
        let coordinator = ParkingMapView.Coordinator(model: model)
        let mapView = MKMapView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let zones = [zone(id: 1, ruleKey: "b:a")]
        let statuses: [String: ParkingStatus] = ["b:a": .free]
        coordinator.apply(zones: zones, streets: [], statuses: statuses, congestionZone: [],
                           showsParking: true, showsCongestion: false, selection: nil, to: mapView)
        let before = mapView.overlays.first { $0 is ZoneStatusOverlay }
        coordinator.apply(zones: zones, streets: [], statuses: statuses, congestionZone: [],
                           showsParking: true, showsCongestion: false, selection: nil, to: mapView)
        let after = mapView.overlays.first { $0 is ZoneStatusOverlay }
        XCTAssertTrue(before === after)
        XCTAssertEqual(mapView.overlays.filter { $0 is ZoneStatusOverlay }.count, 1)
    }

    // MARK: - Helpers

    private func zone(id: Int, ruleKey: String, isOutline: Bool = false) -> ZoneFeature {
        let ring = [
            CLLocationCoordinate2D(latitude: Double(id) - 0.001, longitude: -0.001),
            CLLocationCoordinate2D(latitude: Double(id) - 0.001, longitude: 0.001),
            CLLocationCoordinate2D(latitude: Double(id) + 0.001, longitude: 0.001),
            CLLocationCoordinate2D(latitude: Double(id) + 0.001, longitude: -0.001),
        ]
        return ZoneFeature(id: id, borough: "b", zone: String(id), ruleKey: ruleKey, isOutline: isOutline,
                            label: nil, polygons: [[ring]],
                            box: GeoBox(west: -0.001, south: Double(id) - 0.001, east: 0.001, north: Double(id) + 0.001))
    }

    private func street(id: String, ruleKey: String, isRedRoute: Bool) -> StreetFeature {
        let line = [CLLocationCoordinate2D(latitude: 0, longitude: 0), CLLocationCoordinate2D(latitude: 0.001, longitude: 0)]
        return StreetFeature(id: id, borough: "b", name: "Test St \(id)", zone: "a", ruleKey: ruleKey,
                              isRedRoute: isRedRoute, roadClass: 1, lines: [line],
                              box: GeoBox(west: 0, south: 0, east: 0, north: 0.001))
    }
}

// MARK: - Minimal stubs: `apply()` never touches `model`'s rules or data, only its stored zones etc,
// which these tests pass in directly, so trivial providers are enough to build an AppModel.

@MainActor private final class NullRules: RulesProviding {
    func moment(for date: Date) -> ParkingMoment { ParkingMoment(day: 0, minutes: 0) }
    func statuses(at moment: ParkingMoment) -> [String: ParkingStatus] { [:] }
    func card(for selection: MapSelection, at moment: ParkingMoment) -> ParkingCard {
        ParkingCard(title: "", status: .unknown, statusText: "", rows: [])
    }
    func hasEventDays(ruleKey: String) -> Bool { false }
    func congestion(at date: Date) -> CongestionStatus { CongestionStatus(isCharging: false, text: "") }
    func isInCongestionZone(_ c: CLLocationCoordinate2D) -> Bool { false }
}

private final class NullData: ParkingDataProviding, @unchecked Sendable {
    func loadZones() async throws -> [ZoneFeature] { [] }
    func loadCongestionZone() async throws -> [[[CLLocationCoordinate2D]]] { [] }
    func streets(in box: GeoBox) async throws -> [StreetFeature] { [] }
}

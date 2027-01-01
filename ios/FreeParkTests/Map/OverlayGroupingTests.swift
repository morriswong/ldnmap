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
        XCTAssertEqual(Set((g.byStatus[.free] ?? []).map(\.id)), [1])
        XCTAssertEqual(Set((g.byStatus[.ctrl] ?? []).map(\.id)), [2])
        XCTAssertEqual(Set((g.byStatus[.unknown] ?? []).map(\.id)), [3])
        XCTAssertNil(g.byStatus[.permit])
    }

    func testOutlineZonesAreKeptApartFromStatusGroups() {
        let zones = [zone(id: 1, ruleKey: "b:", isOutline: true), zone(id: 2, ruleKey: "b:a")]
        let g = ParkingOverlayGrouping.groupZones(zones, statuses: ["b:a": .free])
        XCTAssertEqual(g.outlines.map(\.id), [1])
        XCTAssertFalse((g.byStatus.values.flatMap { $0 }).contains { $0.id == 1 })
    }

    // MARK: - Red route overrides

    func testRedRouteOverridesItsRuleStatus() {
        let streets = [
            street(id: "b:1", ruleKey: "b:a", isRedRoute: true),
            street(id: "b:2", ruleKey: "b:a", isRedRoute: false),
        ]
        let g = ParkingOverlayGrouping.groupStreets(streets, statuses: ["b:a": .free])
        XCTAssertEqual(g.red.map(\.id), ["b:1"])
        XCTAssertEqual(g.byStatus[.free]?.map(\.id), ["b:2"])
        XCTAssertFalse((g.byStatus.values.flatMap { $0 }).contains { $0.id == "b:1" })
    }

    // MARK: - Streets whose own bays are known

    func testAStreetsOwnBaysDecideItsColourAndTheBestOfThemWins() {
        let streets = ["alike", "mixed", "none", "zone"].map { street(id: $0, ruleKey: "b:a", isRedRoute: false) }
        let own: [String: Set<ParkingStatus>] = ["alike": [.permit], "mixed": [.permit, .ctrl, .unknown], "none": []]
        let g = ParkingOverlayGrouping.groupStreets(streets, statuses: ["b:a": .free], bayStatuses: { own[$0.id] })
        XCTAssertEqual(g.byStatus.mapValues { $0.map(\.id) }, [.permit: ["alike"], .ctrl: ["mixed"], .free: ["zone"]])
    }

    // MARK: - Selection and satellite edges

    @MainActor
    func testEachPieceOfASelectedStreetKeepsItsOwnColour() {
        let coordinator = ParkingMapView.Coordinator(model: AppModel(rules: NullRules(), data: NullData()))
        let mapView = MKMapView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        func piece(_ id: String, _ rule: String) -> StreetFeature {
            let s = street(id: id, ruleKey: rule, isRedRoute: false)
            return StreetFeature(id: id, borough: s.borough, name: "High Street", zone: "A", ruleKey: rule, isRedRoute: false, roadClass: 1, lines: s.lines, box: s.box)
        }
        let s = piece("b:1", "b:a")
        coordinator.apply(zones: [], streets: [s, piece("b:2", "b:b")], statuses: ["b:a": .free, "b:b": .permit], congestionZone: [], showsParking: true, showsCongestion: false,
                          selection: .street(s, at: s.lines[0][0]), to: mapView)
        let drawn = mapView.overlays(in: .aboveRoads).suffix(4).compactMap { $0 as? SelectionOverlay }
        XCTAssertEqual(drawn.map(\.part), [.ring, .gap, .colour, .colour], "over every street")
        XCTAssertEqual(drawn.suffix(2).map { o -> ParkingStatus? in if case let .street(_, status) = o.shape { status } else { nil } }, [.permit, .free])
    }

    /// It had gone white, as it's left off the map until it's picked.
    @MainActor
    func testAPickedStreetWithNoParkingIsRed() {
        let coordinator = ParkingMapView.Coordinator(model: AppModel(rules: NullRules(), data: NullData()))
        let mapView = MKMapView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        var s = street(id: "o:1", ruleKey: "", isRedRoute: false)
        s.noZone = .noParking
        coordinator.apply(zones: [], streets: [s], statuses: [:], congestionZone: [], showsParking: true, showsCongestion: false,
                          selection: .street(s, at: s.lines[0][0]), to: mapView)
        let last = mapView.overlays(in: .aboveRoads).last as? SelectionOverlay
        XCTAssertEqual(last?.part, .colour)
        guard case .street(_, .tfl)? = last?.shape else { return XCTFail("red") }
    }

    @MainActor
    func testASelectedBayKeepsItsColourAsTheTimeChanges() {
        let coordinator = ParkingMapView.Coordinator(model: AppModel(rules: NullRules(), data: NullData()))
        let mapView = MKMapView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let bay = self.bay(1, "b:a")
        for status in [ParkingStatus.ctrl, .free] {
            coordinator.apply(zones: [], streets: [], bays: [bay], statuses: ["b:a": status], congestionZone: [], showsParking: true,
                              showsCongestion: false, selection: .bay(bay), to: mapView)
            let outline = mapView.overlays(in: .aboveRoads).compactMap { $0 as? SelectionOverlay }
            XCTAssertEqual(outline.map(\.part), [.ring, .gap, .colour])
            guard case let .bay(_, shown)? = outline.last?.shape else { return XCTFail("expected a bay") }
            XCTAssertEqual(shown, status)
        }
    }

    @MainActor
    func testOnlySatelliteGetsEdgesAndOnlyUnderStreetsYouCanParkOn() {
        let coordinator = ParkingMapView.Coordinator(model: AppModel(rules: NullRules(), data: NullData()))
        let mapView = MKMapView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let streets = (1...5).map { street(id: "b:\($0)", ruleKey: "b:\($0 % 2)", isRedRoute: $0 == 5) }
        func edges(_ isSatellite: Bool) -> [EdgeOverlay] {
            coordinator.applyStyle(isSatellite: isSatellite, to: mapView)
            coordinator.apply(zones: [], streets: streets, statuses: ["b:0": .free, "b:1": .ctrl], congestionZone: [], showsParking: true,
                              showsCongestion: false, selection: nil, to: mapView)
            return mapView.overlays.compactMap { $0 as? EdgeOverlay }
        }
        XCTAssertEqual(edges(false).count, 0)
        XCTAssertEqual(edges(true).map(\.polylines.count), [4], "all but the red route")
        XCTAssertTrue(mapView.overlays(in: .aboveRoads).first is EdgeOverlay, "under every colour")
        XCTAssertEqual(edges(false).count, 0)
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

    func testSignatureOfNothingIsNil() {
        XCTAssertNil(ParkingOverlayGrouping.signature([String]()))
        XCTAssertNil(ParkingOverlayGrouping.signature(of: []))
    }

    func testAStreetThatMovedCountsAsChanged() {
        let old = street(id: "b:1", ruleKey: "b:a", isRedRoute: false)
        let new = StreetFeature(id: old.id, borough: old.borough, name: old.name, zone: old.zone, ruleKey: old.ruleKey, isRedRoute: false,
                                roadClass: 1, lines: old.lines, box: GeoBox(west: 0, south: 0, east: 0, north: 0.002))
        XCTAssertEqual(ParkingOverlayGrouping.signature(of: [old]), ParkingOverlayGrouping.signature(of: [old]))
        XCTAssertNotEqual(ParkingOverlayGrouping.signature(of: [old]), ParkingOverlayGrouping.signature(of: [new]))
    }

    // MARK: - Drawing order, and leaving alone what hasn't changed

    /// Where each kind of overlay belongs, from the bottom up.
    @MainActor private func level(_ overlay: MKOverlay, _ coordinator: ParkingMapView.Coordinator) -> Int {
        switch overlay {
        case is BoroughOutlineOverlay: return 0
        case is ZoneStatusOverlay: return 1
        case let o as EdgeOverlay: return o === coordinator.streetEdge ? 2 : 8
        case let o as SelectionOverlay: return (o.isStreet ? 5 : 12) + (o.part == .ring ? 0 : o.part == .gap ? 1 : 2)
        case let o as StreetStatusOverlay: return o.isRedRoute ? 3 : 4
        case is BayStatusOverlay: return 9
        case is ULEZOverlay: return 10
        case is CongestionZoneOverlay: return 11
        case is RouteLine: return 15
        default: return -1
        }
    }

    @MainActor
    func testEverythingStaysInOrderAndOnlyWhatChangedIsPutOnTheMap() {
        let coordinator = ParkingMapView.Coordinator(model: AppModel(rules: NullRules(), data: NullData()))
        let mapView = RecordingMap(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let square = [street(id: "x", ruleKey: "", isRedRoute: false).lines[0] + [CLLocationCoordinate2D(latitude: 0, longitude: 0.001)]]
        let zones = [zone(id: 1, ruleKey: "b:a"), zone(id: 2, ruleKey: "b:b"), zone(id: 3, ruleKey: "b:", isOutline: true)]
        let streets = [street(id: "b:1", ruleKey: "b:a", isRedRoute: false), street(id: "b:2", ruleKey: "b:b", isRedRoute: false),
                       street(id: "b:3", ruleKey: "b:a", isRedRoute: true)]
        var bays = [bay(1, "b:a"), bay(2, "b:b")]
        var statuses: [String: ParkingStatus] = ["b:a": .free, "b:b": .ctrl]
        var selection: MapSelection? = .street(streets[0], at: streets[0].lines[0][0])
        var ulez = [square]

        /// Applies it all, checks the order, and gives back what was newly put on the map.
        func apply(isSatellite: Bool = true, line: UInt = #line) -> [MKOverlay] {
            mapView.added = []
            coordinator.applyStyle(isSatellite: isSatellite, to: mapView)
            coordinator.apply(zones: zones, streets: streets, bays: bays, statuses: statuses, congestionZone: [square], ulez: ulez,
                              showsParking: true, showsCongestion: true, selection: selection, to: mapView)
            let levels = mapView.overlays(in: .aboveRoads).map { level($0, coordinator) }
            XCTAssertEqual(levels, levels.sorted(), line: line)
            XCTAssertFalse(levels.contains(-1), line: line)
            return mapView.added
        }

        coordinator.routeLines = [.make(square[0], .casing), .make(square[0], .line)]
        XCTAssertEqual(apply().count, mapView.overlays.count)
        XCTAssertEqual(Set(mapView.overlays.map { level($0, coordinator) }), [2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 15], "one of everything, but no zones under streets")
        XCTAssertEqual(apply().count, 0, "nothing changed")

        bays.append(bay(3, "b:b"))
        XCTAssertEqual(apply().map { level($0, coordinator) }, [8, 9], "the pay bays, and the edge under all the bays")

        selection = .bay(bays[0])
        XCTAssertEqual(apply().map { level($0, coordinator) }, [12, 13, 14])

        statuses["b:b"] = .permit
        XCTAssertEqual(Set(apply().map { level($0, coordinator) }), [2, 4, 8, 9], "not the red route, the outlines, the route or the selected bay")

        XCTAssertEqual(apply(isSatellite: false).count, 0)
        XCTAssertFalse(mapView.overlays.contains { $0 is EdgeOverlay })
        XCTAssertEqual(apply().map { level($0, coordinator) }, [2, 8])

        let outline = coordinator.ulezOverlay
        ulez = []
        XCTAssertEqual(apply().count, 0)
        XCTAssertFalse(mapView.overlays.contains { $0 is ULEZOverlay })
        ulez = [square]
        let back = apply()
        XCTAssertEqual(back.count, 1)
        XCTAssertTrue(back.first === outline, "built once")

        selection = nil; bays = []
        XCTAssertEqual(apply().count, 0)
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

    func testStreetsOutsideTheZonesAreDrawnApartWhateverTheTime() {
        var quiet = street(id: "o:1", ruleKey: "", isRedRoute: false), red = street(id: "o:2", ruleKey: "", isRedRoute: true)
        var yellow = street(id: "o:3", ruleKey: "", isRedRoute: false)
        quiet.noZone = .noneKnown; red.noZone = .notAllMapped; yellow.noZone = .noParking
        let g = ParkingOverlayGrouping.groupStreets([quiet, red, yellow, street(id: "b:1", ruleKey: "k", isRedRoute: false)], statuses: ["k": .free])
        XCTAssertEqual(g.outside.map(\.id), ["o:1"], "double yellow lines on both sides are left off")
        XCTAssertEqual(g.red.map(\.id), ["o:2"], "a red route is one wherever it is")
        XCTAssertEqual(g.byStatus.mapValues { $0.map(\.id) }, [.free: ["b:1"]])
    }

    private func bay(_ id: Int, _ ruleKey: String) -> BayFeature {
        let s = street(id: "x", ruleKey: ruleKey, isRedRoute: false)
        return BayFeature(id: id, borough: "b", kind: "paid", ruleKey: ruleKey, street: nil, zone: nil, hours: nil, maxStayMin: nil, noReturnMin: nil,
                          price: nil, payCode: nil, text: nil, asOf: nil, source: "", lines: s.lines, box: s.box)
    }

    private func street(id: String, ruleKey: String, isRedRoute: Bool) -> StreetFeature {
        let line = [CLLocationCoordinate2D(latitude: 0, longitude: 0), CLLocationCoordinate2D(latitude: 0.001, longitude: 0)]
        return StreetFeature(id: id, borough: "b", name: "Test St \(id)", zone: "a", ruleKey: ruleKey,
                              isRedRoute: isRedRoute, roadClass: 1, lines: [line],
                              box: GeoBox(west: 0, south: 0, east: 0, north: 0.001))
    }
}

/// Notes every overlay put on the map, or put back: MapKit draws each of those again from nothing.
private final class RecordingMap: MKMapView {
    var added: [MKOverlay] = []
    /// Once, though MapKit may do one of these by way of the other.
    private func note(_ overlay: MKOverlay) { if added.last !== overlay { added.append(overlay) } }
    override func insertOverlay(_ overlay: MKOverlay, above sibling: MKOverlay) {
        note(overlay)
        super.insertOverlay(overlay, above: sibling)
    }
    override func insertOverlay(_ overlay: MKOverlay, at index: Int, level: MKOverlayLevel) {
        note(overlay)
        super.insertOverlay(overlay, at: index, level: level)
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

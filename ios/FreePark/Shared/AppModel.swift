import CoreLocation
import Foundation
import MapKit
import Observation

/// The app's state. Views read it; only its methods change what's loaded.
@MainActor @Observable final class AppModel {
    /// Streets show when the visible map is narrower than this (about the website's zoom 14.5).
    static let streetSpan = 0.03

    let rules: RulesProviding
    let data: ParkingDataProviding

    private(set) var zones: [ZoneFeature] = []
    private(set) var congestionZone: [[[CLLocationCoordinate2D]]] = []
    private(set) var streets: [StreetFeature] = []
    private(set) var statuses: [String: ParkingStatus] = [:]
    private(set) var moment: ParkingMoment
    private(set) var isNow = true
    private(set) var loadError: String?
    private(set) var isLoadingStreets = false

    var selection: MapSelection?
    var showsParking = true
    var showsCongestion = true
    /// Set to move the map; the map clears it once it has moved.
    var cameraTarget: CLLocationCoordinate2D?

    private var streetSeq = 0      // the newest request wins
    private var lastBox: GeoBox?

    init(rules: RulesProviding, data: ParkingDataProviding) {
        self.rules = rules
        self.data = data
        moment = rules.moment(for: Date())
        statuses = rules.statuses(at: moment)
    }

    var card: ParkingCard? { selection.map { rules.card(for: $0, at: moment) } }

    /// The card for a place rather than a tap: the street within 30 m, if streets are loaded, or its zone.
    func card(near c: CLLocationCoordinate2D) -> ParkingCard? {
        let reach = 30 * MKMapPointsPerMeterAtLatitude(c.latitude)
        if let (street, at) = MapGeometry.nearestStreet(in: streets, near: c, toleranceMapPoints: reach) {
            return rules.card(for: .street(street, at: at), at: moment)
        }
        return MapGeometry.zone(containing: c, in: zones).map { rules.card(for: .zone($0), at: moment) }
    }

    func start() async {
        do {
            async let z = data.loadZones()
            async let c = data.loadCongestionZone()
            (zones, congestionZone) = try await (z, c)
            loadError = nil
        } catch { loadError = "Couldn't load the parking zones." }
    }

    /// Call every minute: "now" follows the clock.
    func tick(_ date: Date = Date()) {
        guard isNow else { return }
        set(rules.moment(for: date))
    }
    func useNow() { isNow = true; tick() }
    func pick(_ m: ParkingMoment) { isNow = false; set(m) }

    private func set(_ m: ParkingMoment) {
        guard m != moment else { return }
        moment = m
        statuses = rules.statuses(at: m)
    }

    func mapMoved(to box: GeoBox) async {
        streetSeq += 1
        let seq = streetSeq
        lastBox = box
        guard showsParking, box.east - box.west < Self.streetSpan else {
            streets = []; isLoadingStreets = false
            if !zones.isEmpty { loadError = nil }   // no streets are wanted here, so none are missing
            return
        }
        isLoadingStreets = true
        do {
            let found = try await data.streets(in: box)
            guard seq == streetSeq else { return }
            streets = found; loadError = nil
        } catch {
            guard seq == streetSeq, !(error is CancellationError) else { return }
            loadError = "Couldn't load street details. Check your connection."
        }
        isLoadingStreets = false
    }
    func reloadStreets() async { if let b = lastBox { await mapMoved(to: b) } }
}

import CoreLocation
import Foundation
import MapKit
import Observation

/// The app's state. Views read it; only its methods change what's loaded.
@MainActor @Observable final class AppModel {
    /// Streets show when the visible map is narrower than this (about the website's zoom 14.5).
    static let streetSpan = 0.03
    /// Single bays show closer in.
    static let baySpan = 0.014

    let rules: RulesProviding
    let data: ParkingDataProviding

    private(set) var zones: [ZoneFeature] = []
    private(set) var congestionZone: [[[CLLocationCoordinate2D]]] = []
    private(set) var streets: [StreetFeature] = []
    private(set) var bays: [BayFeature] = []
    private(set) var statuses: [String: ParkingStatus] = [:]
    private(set) var moment: ParkingMoment
    private(set) var isNow = true
    private(set) var loadError: String?
    private(set) var isLoadingStreets = false
    /// Too far out for streets and bays to show.
    private(set) var isZoomedOut = true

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

    var card: ParkingCard? { selection.map(card(for:)) }

    private func card(for selection: MapSelection) -> ParkingCard {
        let card = rules.card(for: selection, at: moment)
        guard case let .street(street, _) = selection else { return card }
        return StreetBays.add(bays, on: street, statuses: statuses, to: card)
    }

    /// The card for a place rather than a tap: the street within 30 m, if streets are loaded, or its zone.
    func card(near c: CLLocationCoordinate2D) -> ParkingCard? {
        let reach = 30 * MKMapPointsPerMeterAtLatitude(c.latitude)
        if let (street, at) = MapGeometry.nearestStreet(in: streets, near: c, toleranceMapPoints: reach) {
            return card(for: .street(street, at: at))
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
        isZoomedOut = box.east - box.west >= Self.streetSpan
        guard showsParking, box.east - box.west < Self.streetSpan else {
            streets = []; bays = []; isLoadingStreets = false
            if !zones.isEmpty { loadError = nil }   // no streets are wanted here, so none are missing
            return
        }
        isLoadingStreets = true
        // Bays are in the app, so they don't wait for the street lines, which come over the network.
        let nearby = box.east - box.west < Self.baySpan ? await data.bays(in: box) : []
        guard seq == streetSeq else { return }
        bays = nearby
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

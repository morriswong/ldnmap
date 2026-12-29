import CoreLocation
import MapKit

/// A street with somewhere to park right now, and the nearest point on it to drive to.
struct NearbySpot: Identifiable {
    let id: String
    let street: String
    let coordinate: CLLocationCoordinate2D
    let distance: Double        // metres, in a straight line
    let bays: Int               // 0 where the council's data has no single bays
    let status: ParkingStatus   // .free or .ctrl
    let stay: String            // "Free, move by 9am tomorrow"
    let hasEventDays: Bool
}

@MainActor enum NearbyParking {
    static let most = 12
    /// Not worth driving to if the car has to move again sooner than this.
    static let shortestStay: TimeInterval = 30 * 60

    /// Nearest first, one row a street. Only what's clearly allowed now: no yellow lines, special bays or unclear hours.
    static func near(_ c: CLLocationCoordinate2D, within reach: Double, bays: [BayFeature], streets: [StreetFeature],
                     rules: RulesProviding, now: Date) -> [NearbySpot] {
        let statuses = rules.statuses(at: rules.moment(for: now)), scale = MKMapPointsPerMeterAtLatitude(c.latitude)
        struct Stretch { let street, borough: String; let status: ParkingStatus; let hit: MapGeometry.NearestOnLine; let spot: () -> ParkedSpot; let isBay: Bool }
        func stretch(_ street: String?, _ borough: String, _ status: ParkingStatus, _ lines: [[CLLocationCoordinate2D]],
                     isBay: Bool, _ spot: @escaping () -> ParkedSpot) -> Stretch? {
            guard let street, !street.isEmpty, status == .free || status == .ctrl, let hit = MapGeometry.nearestPoint(on: lines, to: c),
                  hit.distance <= reach * scale else { return nil }
            return Stretch(street: street, borough: borough, status: status, hit: hit, spot: spot, isBay: isBay)
        }
        let all = bays.filter(\.takesCars).compactMap { bay in
            stretch(bay.street, bay.borough, bay.status(statuses), bay.lines, isBay: true) { ParkedSpots.spot(bay, rules: rules, now: now) }
        } + streets.filter { hasLikelyBays($0) && !BayStore.hidesZoneColour($0) }.compactMap { street in
            stretch(street.name, street.borough, statuses[street.ruleKey] ?? .unknown, street.lines, isBay: false) { ParkedSpots.spot(street, rules: rules, now: now) }
        }
        let grouped = Dictionary(grouping: all) { "\($0.borough)|\($0.street.lowercased())|\($0.status.rawValue)" }
            .mapValues { $0.sorted { $0.hit.distance < $1.hit.distance } }
            .sorted { ($0.value[0].hit.distance, $0.key) < ($1.value[0].hit.distance, $1.key) }
        var out: [NearbySpot] = []
        for (id, stretches) in grouped where out.count < most {
            // The nearest stretch that allows a useful stay.
            for s in stretches {
                let spot = s.spot()
                guard !spot.start.endsStay else { continue }
                if let end = spot.steps.first(where: { $0.kind.endsStay }), end.date.timeIntervalSince(now) < shortestStay { continue }
                out.append(NearbySpot(id: id, street: s.street, coordinate: s.hit.coordinate, distance: s.hit.distance / scale,
                                      bays: stretches.filter(\.isBay).count, status: s.status,
                                      stay: stay(spot, now: now), hasEventDays: spot.hasEventDays))
                break
            }
        }
        return out
    }

    /// Where only the zone's rules are known: ordinary streets, not main roads or service roads, which rarely have bays.
    private static func hasLikelyBays(_ s: StreetFeature) -> Bool { !s.isRedRoute && (2...4).contains(s.roadClass) }

    /// What it costs now and what happens next: "Pay until 6:30pm, then free".
    static func stay(_ spot: ParkedSpot, now: Date) -> String {
        let word = spot.start == .free ? "Free" : "Pay to park"
        guard let next = spot.steps.first else { return word }
        let when = ParkedText.when(next.date, from: now)
        if next.kind == .free { return "Pay until \(when), then free" }
        let then = next.kind.title(when)
        return "\(word), \(then.prefix(1).lowercased() + then.dropFirst())"
    }
}

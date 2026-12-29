import CoreLocation
import MapKit

/// Pounds an hour. It often depends on the car, so it's a range; `max` is nil when the council only says "from".
struct HourlyRate: Equatable, Sendable { let min: Double; let max: Double? }

/// A street where the car can stay for as long as asked, starting now, and the nearest point on it to drive to.
struct NearbySpot: Identifiable {
    let id: String
    let street: String
    let coordinate: CLLocationCoordinate2D
    let distance: Double        // metres, in a straight line
    let bays: Int               // 0 where the council's data has no single bays
    let paidMinutes: Int        // of the stay asked for; 0 is free
    let rate: HourlyRate?       // nil when it isn't in the data
    let stay: String            // "Move by 9am tomorrow"
    let hasEventDays: Bool

    var isFree: Bool { paidMinutes == 0 }
    /// What the paid part of the stay comes to.
    var cost: HourlyRate? {
        rate.map { r in HourlyRate(min: r.min * Double(paidMinutes) / 60, max: r.max.map { $0 * Double(paidMinutes) / 60 }) }
    }
}

@MainActor enum NearbyParking {
    static let most = 5     // of each

    /// One row a street: the free ones nearest first, and the paid ones cheapest first. Only what's clearly allowed for
    /// the whole stay: no yellow lines, special bays or unclear hours.
    static func near(_ c: CLLocationCoordinate2D, within reach: Double, minutes: Int, bays: [BayFeature], streets: [StreetFeature],
                     rules: RulesProviding, now: Date) -> (free: [NearbySpot], paid: [NearbySpot]) {
        let scale = MKMapPointsPerMeterAtLatitude(c.latitude)
        var known: [String: Int?] = [:]     // many bays share a rule, and working one out is slow
        func paidMinutes(_ key: String, max: Int?, isZone: Bool) -> Int? {
            let id = "\(key)|\(max ?? 0)|\(isZone)"
            if let found = known[id] { return found }
            let s = rules.stay(ruleKey: key, isLine: false, maxStayMin: max, usesRuleMaxStay: isZone, from: now)
            let paid = self.paidMinutes(start: s.start, steps: s.steps, from: now, minutes: minutes)
            known[id] = .some(paid)
            return paid
        }
        func nearest(_ lines: [[CLLocationCoordinate2D]]) -> MapGeometry.NearestOnLine? {
            MapGeometry.nearestPoint(on: lines, to: c).flatMap { $0.distance <= reach * scale ? $0 : nil }
        }

        struct Stretch { let id, street: String; let hit: MapGeometry.NearestOnLine; let paid: Int; let rate: HourlyRate?; let selection: MapSelection }
        var stretches: [Stretch] = []
        for bay in bays where bay.takesCars {
            guard let key = bay.ruleKey, let street = bay.street, let hit = nearest(bay.lines),
                  let paid = paidMinutes(key, max: bay.maxStayMin, isZone: false) else { continue }
            let rate = paid == 0 ? nil : bay.price.flatMap(BayText.hourlyRate) ?? bay.zone.flatMap { rules.rate(ruleKey: "\(bay.borough):\($0)") }
            stretches.append(Stretch(id: "\(bay.borough)|\(street.lowercased())", street: street, hit: hit, paid: paid, rate: rate, selection: .bay(bay)))
        }
        for s in streets where hasLikelyBays(s) && !BayStore.hidesZoneColour(s) {
            guard let name = s.name, !name.isEmpty, let hit = nearest(s.lines), let paid = paidMinutes(s.ruleKey, max: nil, isZone: true) else { continue }
            stretches.append(Stretch(id: "\(s.borough)|\(name.lowercased())", street: name, hit: hit, paid: paid,
                                     rate: paid == 0 ? nil : rules.rate(ruleKey: s.ruleKey), selection: .street(s, at: hit.coordinate)))
        }

        let rows = Dictionary(grouping: stretches) { $0.id + ($0.paid == 0 ? "|free" : "|paid") }.compactMap { id, all -> (NearbySpot)? in
            guard let s = all.min(by: { $0.hit.distance < $1.hit.distance }),
                  let spot = ParkedSpots.spot(for: s.selection, rules: rules, now: now)?.0 else { return nil }
            let bays = all.filter { if case .bay = $0.selection { true } else { false } }.count
            return NearbySpot(id: id, street: s.street, coordinate: s.hit.coordinate, distance: s.hit.distance / scale, bays: bays,
                              paidMinutes: s.paid, rate: s.rate, stay: stay(spot, now: now), hasEventDays: spot.hasEventDays)
        }.sorted { ($0.distance, $0.id) < ($1.distance, $1.id) }
        // The dearest it could be, so a low "from" for electric cars doesn't win; no price goes last.
        func price(_ s: NearbySpot) -> Double { s.cost.map { $0.max ?? $0.min } ?? .infinity }
        let paid = rows.filter { !$0.isFree }.sorted { (price($0), $0.distance) < (price($1), $1.distance) }
        return (Array(rows.filter(\.isFree).prefix(most)), Array(paid.prefix(most)))
    }

    /// How much of the stay is paid for, or nil when the car would have to move, or the hours stop being clear, before it's over.
    static func paidMinutes(start: ParkedKind, steps: [ParkedStep], from now: Date, minutes: Int) -> Int? {
        let end = now.addingTimeInterval(Double(minutes) * 60)
        guard !start.endsStay else { return nil }
        var paid = 0.0, kind = start, since = now
        for step in steps where step.date < end {
            if step.kind.endsStay { return nil }
            if kind == .pay { paid += step.date.timeIntervalSince(since) }
            (kind, since) = (step.kind, step.date)
        }
        if kind == .pay { paid += end.timeIntervalSince(since) }
        return Int((paid / 60).rounded(.up))
    }

    /// Where only the zone's rules are known: ordinary streets, not main roads or service roads, which rarely have bays.
    private static func hasLikelyBays(_ s: StreetFeature) -> Bool { !s.isRedRoute && (2...4).contains(s.roadClass) }

    /// What happens next: "Move by 9am tomorrow", "Pay until 6:30pm, then free". The price beside it says what it is now.
    static func stay(_ spot: ParkedSpot, now: Date) -> String {
        guard let next = spot.steps.first else { return spot.start == .free ? "Free" : "Pay to park" }
        let when = ParkedText.when(next.date, from: now)
        return next.kind == .free ? "Pay until \(when), then free" : next.kind.title(when)
    }

    /// "£8.10–£19", "from £4.25".
    static func text(_ cost: HourlyRate) -> String {
        func money(_ x: Double) -> String { x == x.rounded() ? "£\(Int(x))" : String(format: "£%.2f", x) }
        guard let max = cost.max else { return "from \(money(cost.min))" }
        return max == cost.min ? money(max) : "\(money(cost.min))–\(money(max))"
    }
}

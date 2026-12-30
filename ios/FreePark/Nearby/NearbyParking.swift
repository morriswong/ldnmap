import CoreLocation
import MapKit

/// Pounds an hour. It often depends on the car, so it's a range; `max` is nil when the council only says "from".
struct HourlyRate: Equatable, Sendable { let min: Double; let max: Double? }

/// A street where the car can stay for as long as asked, from when it gets there, and the nearest point on it to drive to.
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
    let selection: MapSelection     // to show it on the map instead of driving there
    var isForCar = false            // the rate is the driver's own car's, not the council's whole range

    var isFree: Bool { paidMinutes == 0 }
    /// What the paid part of the stay comes to.
    var cost: HourlyRate? {
        rate.map { r in HourlyRate(min: r.min * Double(paidMinutes) / 60, max: r.max.map { $0 * Double(paidMinutes) / 60 }) }
    }
}

/// What each rule means for one stay, worked out once however many streets share it and however far out the search goes.
/// A week's plan is slow, and it's done on the main thread, so only the rules that could matter get one.
@MainActor final class NearbyPlans {
    let start: Date, minutes: Int
    fileprivate let rules: RulesProviding
    private let car: CarFacts?
    private lazy var statuses = rules.statuses(at: rules.moment(for: start))     // every rule at once, quickly
    private var plans: [String: (start: ParkedKind, steps: [ParkedStep])] = [:]
    private var paid: [String: Int?] = [:]
    private var tariffs: [String: Tariff?] = [:]

    init(rules: RulesProviding, start: Date, minutes: Int, car: CarFacts? = nil) { self.rules = rules; self.start = start; self.minutes = minutes; self.car = car }

    /// What it is on arriving; no plan is needed to leave out the streets a car can't stop on.
    func status(_ key: String) -> ParkingStatus { statuses[key] ?? .unknown }

    fileprivate func plan(_ c: NearbyCandidate) -> (start: ParkedKind, steps: [ParkedStep]) {
        if let found = plans[c.planKey] { return found }
        let new: ParkedPlan.Stay
        if case let .bay(bay) = c.selection { new = ParkedSpots.stay(bay, rules: rules, from: start) }
        else { new = rules.stay(ruleKey: c.ruleKey, isLine: false, maxStayMin: c.maxStayMin, usesRuleMaxStay: true, from: start) }
        plans[c.planKey] = new
        return new
    }
    /// How much of the stay is paid for; nil when it isn't allowed all the way through.
    fileprivate func paidMinutes(_ c: NearbyCandidate) -> Int? {
        if let found = paid[c.planKey] { return found }
        let plan = plan(c), new = NearbyParking.paidMinutes(start: plan.start, steps: plan.steps, from: start, minutes: minutes)
        paid[c.planKey] = .some(new)
        return new
    }
    /// The same price as on the street's own page: for the driver's car, once it's known.
    fileprivate func tariff(_ key: String) -> Tariff? {
        if let found = tariffs[key] { return found }
        let new = rules.tariff(ruleKey: key, car: car)
        tariffs[key] = .some(new)
        return new
    }
}

/// A bay or a piece of a street within reach, before anything is known about the stay.
private struct NearbyCandidate {
    let street, name, ruleKey: String       // `street` is the borough and the name: one row
    let maxStayMin: Int?
    let distance: Double                    // map points
    let point: CLLocationCoordinate2D
    let selection: MapSelection
    let planKey: String

    var isBay: Bool { if case .bay = selection { return true } else { return false } }

    init(street: String, name: String, ruleKey: String, maxStayMin: Int?, hit: MapGeometry.NearestOnLine, selection: MapSelection) {
        self.street = street; self.name = name; self.ruleKey = ruleKey; self.maxStayMin = maxStayMin
        distance = hit.distance; point = hit.coordinate; self.selection = selection
        if case let .bay(bay) = selection { planKey = "\(ruleKey)|\(maxStayMin ?? 0)|\(bay.kind)" } else { planKey = "\(ruleKey)|zone" }
    }
}

@MainActor enum NearbyParking {
    static let most = 5     // of each

    /// One row a street: the free ones nearest first, and the paid ones cheapest first, or nearest too. Only what's clearly
    /// allowed for the whole stay: no yellow lines, special bays or unclear hours.
    /// `now` is when the stay starts; `asked` is the real time, for a stay that starts later. `plans` is shared by the
    /// passes of one search; `wantsPaid` is false when only free ones are still being looked for.
    static func near(_ c: CLLocationCoordinate2D, within reach: Double, minutes: Int, bays: [BayFeature], streets: [StreetFeature],
                     rules: RulesProviding, now: Date, asked: Date? = nil, cheapestFirst: Bool = true,
                     plans shared: NearbyPlans? = nil, wantsPaid: Bool = true) -> (free: [NearbySpot], paid: [NearbySpot]) {
        let plans = shared ?? NearbyPlans(rules: rules, start: now, minutes: minutes)
        let scale = MKMapPointsPerMeterAtLatitude(c.latitude)
        /// Free on arriving, or paid when that's wanted: nothing else can end up in the list.
        func isPossible(_ key: String) -> Bool {
            let status = plans.status(key)
            return status == .free || (status == .ctrl && wantsPaid)
        }
        func nearest(_ lines: [[CLLocationCoordinate2D]]) -> MapGeometry.NearestOnLine? {
            MapGeometry.nearestPoint(on: lines, to: c).flatMap { $0.distance <= reach * scale ? $0 : nil }
        }

        var candidates: [NearbyCandidate] = []
        for bay in bays where bay.takesCars {
            guard let key = bay.ruleKey, isPossible(key), let street = bay.street, let hit = nearest(bay.lines) else { continue }
            candidates.append(NearbyCandidate(street: "\(bay.borough)|\(street.lowercased())", name: street, ruleKey: key, maxStayMin: bay.maxStayMin,
                                              hit: hit, selection: .bay(bay)))
        }
        for s in streets where hasLikelyBays(s) && isPossible(s.ruleKey) && !BayStore.hidesZoneColour(s) {
            guard let name = s.name, !name.isEmpty, let hit = nearest(s.lines) else { continue }
            candidates.append(NearbyCandidate(street: "\(s.borough)|\(name.lowercased())", name: name, ruleKey: s.ruleKey, maxStayMin: nil,
                                              hit: hit, selection: .street(s, at: hit.coordinate)))
        }

        // Outwards from the middle, so the first of a street is its nearest, and it can stop once the list is full. Only the
        // cheapest paid ones need everything within reach looked at.
        var free: [NearbyCandidate] = [], paid: [NearbyCandidate] = [], seen = Set<String>()
        for c in candidates.sorted(by: { ($0.distance, $0.street) < ($1.distance, $1.street) }) {
            let needsFree = free.count < most, needsPaid = wantsPaid && (cheapestFirst || paid.count < most)
            if !needsFree, !needsPaid { break }
            // One that's paid from the start can't add to the free ones, nor a second piece of a street to either.
            if plans.status(c.ruleKey) == .ctrl, !needsPaid || seen.contains(c.street + "|paid") { continue }
            guard let minutes = plans.paidMinutes(c), seen.insert(c.street + (minutes == 0 ? "|free" : "|paid")).inserted else { continue }
            if minutes == 0 { if needsFree { free.append(c) } } else if needsPaid { paid.append(c) }
        }

        func price(_ c: NearbyCandidate) -> (rate: HourlyRate?, isForCar: Bool) {
            if case let .bay(bay) = c.selection, let own = bay.price.flatMap(BayText.hourlyRate) { return (own, false) }
            var key: String? = c.ruleKey
            if case let .bay(bay) = c.selection { key = bay.zone.map { "\(bay.borough):\($0)" } }
            let tariff = key.flatMap { plans.tariff($0) }
            return (tariff?.rate, tariff?.forCar ?? false)
        }
        if cheapestFirst {
            // The dearest it could be, so a low "from" for electric cars doesn't win; no price goes last.
            let priced = paid.map { c -> (candidate: NearbyCandidate, price: Double) in
                let hourly = price(c).rate.map { $0.max ?? $0.min } ?? .infinity
                return (c, hourly * Double(plans.paidMinutes(c) ?? 0) / 60)
            }
            paid = priced.sorted { ($0.price, $0.candidate.distance) < ($1.price, $1.candidate.distance) }.prefix(most).map { $0.candidate }
        }

        func row(_ c: NearbyCandidate) -> NearbySpot {
            let minutes = plans.paidMinutes(c) ?? 0, plan = plans.plan(c), cost = minutes == 0 ? (rate: nil, isForCar: false) : price(c)
            let bays = candidates.filter { $0.isBay && $0.street == c.street && plans.paidMinutes($0).map { ($0 == 0) == (minutes == 0) } ?? false }.count
            return NearbySpot(id: c.street + (minutes == 0 ? "|free" : "|paid"), street: c.name, coordinate: c.point, distance: c.distance / scale, bays: bays,
                              paidMinutes: minutes, rate: cost.rate,
                              stay: stay(plan.start, plan.steps) { ArrivalTime.change($0, arriving: now, now: asked ?? now) },
                              hasEventDays: ParkedSpots.hasEventDays(c.selection, rules: rules), selection: c.selection, isForCar: cost.isForCar)
        }
        return (free.map(row), paid.map(row))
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
    private static func stay(_ start: ParkedKind, _ steps: [ParkedStep], when words: (Date) -> String) -> String {
        guard let next = steps.first else { return start == .free ? "Free" : "Pay to park" }
        let when = words(next.date)
        return next.kind == .free ? "Pay until \(when), then free" : next.kind.title(when)
    }

    /// "£8.10–£19", "from £4.25".
    static func text(_ cost: HourlyRate) -> String {
        func money(_ x: Double) -> String { x == x.rounded() ? "£\(Int(x))" : String(format: "£%.2f", x) }
        guard let max = cost.max else { return "from \(money(cost.min))" }
        return max == cost.min ? money(max) : "\(money(cost.min))–\(money(max))"
    }
}

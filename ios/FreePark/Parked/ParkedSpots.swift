import CoreLocation
import MapKit

private extension BayFeature {
    /// Free, but only for so long. A paid bay's limit is about its paid hours.
    var limitsFreeTime: Bool { kind == "free" || kind == "limited" }
}

/// Which bays and streets a car at a point could be in, likeliest first.
@MainActor enum ParkedSpots {
    static let reach = 30.0     // metres: a phone's error among buildings

    static func near(_ c: CLLocationCoordinate2D, bays: [BayFeature], streets: [StreetFeature], zones: [ZoneFeature],
                     rules: RulesProviding, now: Date, permit: PermitZone? = nil) -> [ParkedSpot] {
        let scale = MKMapPointsPerMeterAtLatitude(c.latitude)
        let ranked = bays.compactMap { bay -> (BayFeature, Double)? in
            guard let hit = MapGeometry.nearestPoint(on: bay.lines, to: c), hit.distance <= reach * scale else { return nil }
            // A car is likelier in a bay it can use than on a line or in a special bay the same distance away.
            return (bay, hit.distance / scale + (bay.takesCars ? 0 : 10))
        }.sorted { $0.1 < $1.1 }
        var out: [ParkedSpot] = []
        for (bay, _) in ranked where out.count < 5 {
            let spot = self.spot(bay, rules: rules, now: now)
            if !out.contains(where: { $0.name == spot.name && $0.place == spot.place && $0.start == spot.start && $0.steps == spot.steps }) { out.append(spot) }
        }
        let open = streets.filter { !BayStore.hidesZoneColour($0) }
        if let (street, _) = MapGeometry.nearestStreet(in: open, near: c, toleranceMapPoints: reach * scale) {
            out.append(spot(street, rules: rules, now: now, permit: permit))
        } else if out.isEmpty, let (street, _) = MapGeometry.nearestStreet(in: streets, near: c, toleranceMapPoints: reach * scale) {
            out.append(spot(street, rules: rules, now: now, permit: permit))
        } else if out.isEmpty, let zone = MapGeometry.zone(containing: c, in: zones), !zone.isOutline, let key = zone.ruleKey {
            let s = stay(zone, key, rules: rules, from: now, permit: permit)
            out.append(ParkedSpot(id: "zone-\(zone.id)", name: "Zone \(zone.zone) hours", place: "Zone \(zone.zone)", area: nil,
                                  start: s.start, steps: s.steps, hasEventDays: rules.hasEventDays(ruleKey: key), key: self.key(zone)))
        }
        return out
    }

    static func spot(_ bay: BayFeature, rules: RulesProviding, now: Date) -> ParkedSpot {
        let s = stay(bay, rules: rules, from: now)
        return ParkedSpot(id: "bay-\(bay.id)", name: bay.name, place: bay.street ?? bay.name, area: bay.zone.map { "Zone \($0)" },
                          start: s.start, steps: s.steps, hasEventDays: hasEventDays(.bay(bay), rules: rules), key: key(bay))
    }

    static func stay(_ bay: BayFeature, rules: RulesProviding, from start: Date) -> ParkedPlan.Stay {
        let s = rules.stay(ruleKey: bay.ruleKey, isLine: bay.isLine, maxStayMin: bay.maxStayMin, usesRuleMaxStay: false, from: start)
        if bay.isCovered { return covered(s) }
        guard bay.limitsFreeTime, let most = bay.maxStayMin else { return s }
        return ParkedPlan.limitingFree(s, from: start, maxStayMin: most)
    }
    private static func stay(_ street: StreetFeature, rules: RulesProviding, from start: Date, permit: PermitZone?) -> ParkedPlan.Stay {
        if street.isRedRoute || street.noZone == .noParking { return (start: .noParking, steps: []) }
        if street.noZone != nil || BayStore.hidesZoneColour(street) { return unclear }
        let s = rules.stay(ruleKey: street.ruleKey, isLine: false, maxStayMin: nil, usesRuleMaxStay: true, from: start)
        return permit?.covers(rule: street.ruleKey) == true ? covered(s) : s
    }
    private static func stay(_ zone: ZoneFeature, _ ruleKey: String, rules: RulesProviding, from start: Date, permit: PermitZone?) -> ParkedPlan.Stay {
        if BayStore.knowsBays(in: zone.borough) { return unclear }
        let s = rules.stay(ruleKey: ruleKey, isLine: false, maxStayMin: nil, usesRuleMaxStay: true, from: start)
        return permit?.covers(rule: ruleKey) == true ? covered(s) : s
    }
    /// The driver's permit is good here, so neither paid nor permit hours are anything to act on. Hours nobody can read still are.
    private static func covered(_ stay: ParkedPlan.Stay) -> ParkedPlan.Stay { stay.start == .check ? stay : (start: .free, steps: []) }

    private static func key(_ bay: BayFeature) -> String {
        ["bay", bay.borough, bay.kind, bay.street, bay.zone, bay.hours, bay.maxStayMin.map(String.init)].map { $0 ?? "" }.joined(separator: "|")
    }
    private static func key(_ street: StreetFeature) -> String { ["street", street.ruleKey, street.name ?? ""].joined(separator: "|") }
    private static func key(_ zone: ZoneFeature) -> String { "zone|" + (zone.ruleKey ?? "") }

    /// How to work out the stay, from any moment, in the very place a car was saved in, never in a likelier one nearby.
    /// nil when it isn't there any more, or its streets couldn't be loaded.
    static func place(of car: ParkedCar, bays: [BayFeature], streets: [StreetFeature], zones: [ZoneFeature],
                      rules: RulesProviding, permit: PermitZone? = nil) -> (key: String, stay: (Date) -> ParkedPlan.Stay)? {
        let c = CLLocationCoordinate2D(latitude: car.latitude, longitude: car.longitude)
        // Saved by a build that didn't note the place: it's the one whose hours are just what was saved.
        guard let key = car.rulesFrom ?? near(c, bays: bays, streets: streets, zones: zones, rules: rules, now: car.parkedAt, permit: permit)
            .first(where: { $0.place == car.place && $0.start == car.start && $0.steps == car.rules })?.key else { return nil }
        if let bay = bays.first(where: { self.key($0) == key }) { return (key, { stay(bay, rules: rules, from: $0) }) }
        if let street = streets.first(where: { self.key($0) == key }) { return (key, { stay(street, rules: rules, from: $0, permit: permit) }) }
        if let zone = zones.first(where: { self.key($0) == key }), let ruleKey = zone.ruleKey { return (key, { stay(zone, ruleKey, rules: rules, from: $0, permit: permit) }) }
        return nil
    }

    /// Where the council's bays are known, only a bay's own hours will do: the zone's could promise paid parking in a permit
    /// or loading bay. So the driver is asked to go by the sign, and can set their own time.
    private static let unclear = (start: ParkedKind.check, steps: [ParkedStep]())

    static func spot(_ street: StreetFeature, rules: RulesProviding, now: Date, permit: PermitZone? = nil) -> ParkedSpot {
        let s = stay(street, rules: rules, from: now, permit: permit)
        let zone = street.noZone == nil ? "Zone \(street.zone)" : nil
        return ParkedSpot(id: "street-\(street.id)", name: street.isRedRoute ? "Red route" : street.noZone == .noParking ? "No parking" : zone.map { $0 + " hours" } ?? "No zone that we know of",
                          place: street.name ?? zone ?? "Unnamed street", area: zone, start: s.start, steps: s.steps,
                          hasEventDays: rules.hasEventDays(ruleKey: street.ruleKey), key: key(street))
    }

    static func hasEventDays(_ selection: MapSelection, rules: RulesProviding) -> Bool {
        switch selection {
        case let .bay(bay):
            guard bay.ruleKey != nil else { return false }
            // The bay's own wording often leaves out what its zone's says.
            let zoneHas = bay.zone.map { rules.hasEventDays(ruleKey: "\(bay.borough):\($0)") } ?? false
            return zoneHas || BayText.mentionsEventDays(bay.hours) || BayText.mentionsEventDays(bay.text)
        case let .street(street, _): return rules.hasEventDays(ruleKey: street.ruleKey)
        case let .zone(zone): return zone.ruleKey.map { rules.hasEventDays(ruleKey: $0) } ?? false
        }
    }

    static func spot(for selection: MapSelection, rules: RulesProviding, now: Date, permit: PermitZone? = nil) -> (ParkedSpot, CLLocationCoordinate2D)? {
        switch selection {
        case let .bay(bay):
            let middle = MapGeometry.nearestPoint(on: bay.lines, to: bay.centre)?.coordinate ?? bay.centre
            return (spot(bay, rules: rules, now: now), middle)
        case let .street(street, at): return (spot(street, rules: rules, now: now, permit: permit), at)
        case .zone: return nil
        }
    }
}

import CoreLocation
import MapKit

/// Which bays and streets a car at a point could be in, likeliest first.
@MainActor enum ParkedSpots {
    static let reach = 30.0     // metres: a phone's error among buildings

    static func near(_ c: CLLocationCoordinate2D, bays: [BayFeature], streets: [StreetFeature], zones: [ZoneFeature],
                     rules: RulesProviding, now: Date) -> [ParkedSpot] {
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
            out.append(spot(street, rules: rules, now: now))
        } else if out.isEmpty, let (street, _) = MapGeometry.nearestStreet(in: streets, near: c, toleranceMapPoints: reach * scale) {
            out.append(spot(street, rules: rules, now: now))
        } else if out.isEmpty, let zone = MapGeometry.zone(containing: c, in: zones), !zone.isOutline, let key = zone.ruleKey {
            let s = BayStore.knowsBays(in: zone.borough) ? unclear
                : rules.stay(ruleKey: key, isLine: false, maxStayMin: nil, usesRuleMaxStay: true, from: now)
            out.append(ParkedSpot(id: "zone-\(zone.id)", name: "Zone \(zone.zone) hours", place: "Zone \(zone.zone)", area: nil,
                                  start: s.start, steps: s.steps, hasEventDays: rules.hasEventDays(ruleKey: key)))
        }
        return out
    }

    static func spot(_ bay: BayFeature, rules: RulesProviding, now: Date) -> ParkedSpot {
        let s = rules.stay(ruleKey: bay.ruleKey, isLine: bay.isLine, maxStayMin: bay.maxStayMin, usesRuleMaxStay: false, from: now)
        return ParkedSpot(id: "bay-\(bay.id)", name: bay.name, place: bay.street ?? bay.name, area: bay.zone.map { "Zone \($0)" },
                          start: s.start, steps: s.steps, hasEventDays: hasEventDays(.bay(bay), rules: rules))
    }

    /// Where the council's bays are known, only a bay's own hours will do: the zone's could promise paid parking in a permit
    /// or loading bay. So the driver is asked to go by the sign, and can set their own time.
    private static let unclear = (start: ParkedKind.check, steps: [ParkedStep]())

    static func spot(_ street: StreetFeature, rules: RulesProviding, now: Date) -> ParkedSpot {
        let s = street.isRedRoute ? (start: ParkedKind.noParking, steps: []) : BayStore.hidesZoneColour(street) ? unclear
            : rules.stay(ruleKey: street.ruleKey, isLine: false, maxStayMin: nil, usesRuleMaxStay: true, from: now)
        return ParkedSpot(id: "street-\(street.id)", name: street.isRedRoute ? "Red route" : "Zone \(street.zone) hours",
                          place: street.name ?? "Zone \(street.zone)", area: "Zone \(street.zone)", start: s.start, steps: s.steps,
                          hasEventDays: rules.hasEventDays(ruleKey: street.ruleKey))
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

    static func spot(for selection: MapSelection, rules: RulesProviding, now: Date) -> (ParkedSpot, CLLocationCoordinate2D)? {
        switch selection {
        case let .bay(bay):
            let middle = MapGeometry.nearestPoint(on: bay.lines, to: bay.centre)?.coordinate ?? bay.centre
            return (spot(bay, rules: rules, now: now), middle)
        case let .street(street, at): return (spot(street, rules: rules, now: now), at)
        case .zone: return nil
        }
    }
}

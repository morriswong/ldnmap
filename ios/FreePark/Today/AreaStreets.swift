import CoreLocation
import Foundation

/// The streets around a place, as metres by what decides their parking.
struct AreaStreets: Equatable, Sendable {
    /// About six minutes' walk.
    static let reach = 500.0
    /// A street's bays are told apart by its name, and some of a long one's are further along it.
    static let bayReach = 900.0

    private(set) var metres = 0.0
    private(set) var noParking = 0.0
    private(set) var noZone = 0.0
    /// By the rules on a street: its zone's one, or those of its own bays where they're known.
    private(set) var byRules: [Set<String>: Double] = [:]
    /// By the zone's rule, for streets that go by it.
    private(set) var byZone: [String: Double] = [:]

    init(_ streets: [StreetFeature], ownRules: [String: Set<String>] = [:], around c: CLLocationCoordinate2D) {
        for street in streets where street.noZone != .noParking {     // those are left off the map
            let length = Self.length(of: street.lines, around: c)
            guard length > 0 else { continue }
            metres += length
            if street.isRedRoute { noParking += length }
            else if street.noZone != nil || street.ruleKey.isEmpty { noZone += length }
            else if let own = ownRules[street.id] {     // none: all its bays are known, and none is for ordinary cars
                if own.isEmpty { noParking += length } else { byRules[own, default: 0] += length }
            } else {
                byRules[[street.ruleKey], default: 0] += length
                byZone[street.ruleKey, default: 0] += length
            }
        }
    }

    static func box(around c: CLLocationCoordinate2D, metres: Double) -> GeoBox {
        let north = c.moved(metres, towards: 0), east = c.moved(metres, towards: 90)
        let up = north.latitude - c.latitude, across = east.longitude - c.longitude
        return GeoBox(west: c.longitude - across, south: c.latitude - up, east: c.longitude + across, north: c.latitude + up)
    }

    /// In pieces of up to 60 metres, each in or out by its middle.
    private static func length(of lines: [[CLLocationCoordinate2D]], around c: CLLocationCoordinate2D) -> Double {
        let up = 111_300.0, across = up * cos(c.latitude * .pi / 180)
        var total = 0.0
        for line in lines {
            for (a, b) in zip(line, line.dropFirst()) {
                let ax = (a.longitude - c.longitude) * across, ay = (a.latitude - c.latitude) * up
                let dx = (b.longitude - a.longitude) * across, dy = (b.latitude - a.latitude) * up
                let length = hypot(dx, dy), pieces = max(1, (length / 60).rounded(.up))
                for i in 0..<Int(pieces) {
                    let along = (Double(i) + 0.5) / pieces
                    if hypot(ax + dx * along, ay + dy * along) <= reach { total += length / pieces }
                }
            }
        }
        return total
    }
}

extension AreaDay {
    /// `eventDay`: the day, counted from today, that's a match or event day.
    /// `permitDays`: how many more days the driver's permit is good for, where that's known.
    @MainActor init(_ streets: AreaStreets, rules: RulesProviding, now: Date, eventDay: Int? = nil, permit: PermitZone? = nil, permitDays: Int? = nil) {
        let london = ParkedText.london, noon = london.date(bySettingHour: 12, minute: 0, second: 0, of: now) ?? now
        let keys = Array(Set(streets.byRules.keys.flatMap { $0 })), places = Dictionary(uniqueKeysWithValues: keys.enumerated().map { ($1, $0) })
        let groups = streets.byRules.map { (rules: $0.key.compactMap { places[$0] }, metres: $0.value) }
        let covered = keys.map { PermitCover.isMarked($0) || permit?.covers(rule: $0) == true }
        var answers: [AreaAnswer] = [], first = AreaShares(), weekday = 0, byPermit: Set<Int> = []
        for day in 0..<Self.days {
            var moment = rules.moment(for: london.date(byAdding: .day, value: day, to: noon) ?? noon)
            moment.isEventDay = day == eventDay
            if day == 0 { weekday = moment.day }
            let statuses = keys.map { key -> [ParkingStatus] in
                var quarters = [ParkingStatus](repeating: .unknown, count: Self.quarters)
                for span in rules.day(ruleKey: PermitCover.plain(key), on: moment) { for q in span.from / 15..<min(Self.quarters, span.to / 15) { quarters[q] = span.status } }
                return quarters
            }
            let isGood = permit != nil && day <= permitDays ?? .max
            func shares(_ q: Int, withPermit: Bool) -> AreaShares {
                var s = AreaShares(noParking: streets.noParking, noZone: streets.noZone)
                for group in groups {
                    func has(_ status: ParkingStatus) -> Bool {
                        group.rules.contains { (withPermit && covered[$0] ? PermitCover.status(statuses[$0][q]) : statuses[$0][q]) == status }
                    }
                    if has(.free) { s.free += group.metres }
                    else if has(.ctrl) { s.pay += group.metres }
                    else if has(.unknown) { s.unknown += group.metres }
                    else { s.permit += group.metres }
                }
                let all = max(1, streets.metres)
                return AreaShares(pay: s.pay / all, free: s.free / all, permit: s.permit / all, noParking: s.noParking / all,
                                  unknown: s.unknown / all, noZone: s.noZone / all)
            }
            for q in 0..<Self.quarters {
                let s = shares(q, withPermit: isGood)
                if isGood, AreaAnswer(s) == .free, covered.contains(true), AreaAnswer(shares(q, withPermit: false)) != .free { byPermit.insert(answers.count) }
                if answers.isEmpty { first = s }
                answers.append(AreaAnswer(s))
            }
        }
        let events = streets.byZone.reduce(0) { rules.hasEventDays(ruleKey: $1.key) ? $0 + $1.value : $0 }
        self.init(answers: answers, weekday: weekday, isOutsideZones: first.noZone >= first.unknown, hasEventDays: events >= 0.1 * max(1, streets.metres), byPermit: byPermit)
    }
}

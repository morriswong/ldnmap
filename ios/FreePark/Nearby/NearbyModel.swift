import CoreLocation
import Observation

/// "Find parking near me": where the phone is, then the closest places to park from now on. Or the same list around a
/// place that's been picked, for when the car would get there.
@MainActor @Observable final class NearbyModel {
    struct Destination { let coordinate: CLLocationCoordinate2D; let title: String }

    private(set) var free: [NearbySpot] = []
    private(set) var paid: [NearbySpot] = []
    private(set) var isDenied = false
    private(set) var error: String?
    /// Some or all of the streets didn't load, so there may be more than the list has. The bays are on the phone.
    private(set) var isMissingStreets = false
    /// The Congestion Charge for the time and place of the list, when any of it is in the zone.
    private(set) var congestion: String?
    /// The rows of the list that are in the zone, when others aren't.
    private(set) var inCharge: Set<String> = []
    /// The rows have just changed places while the list was up, so a tap now was meant for the old ones.
    private(set) var isSettling = false
    /// Streets already driven to on this hunt: they go last, so the next one is always at the top.
    private(set) var tried: Set<String> = []
    /// Where the list is around; nil is near the phone.
    private(set) var destination: Destination?
    /// When the car would get there; nil is now.
    private(set) var arrival: Date?
    /// Counts the hunts, so asking again from the list itself starts it again.
    private(set) var hunt = 0

    /// A list that comes back this soon, with the phone this close to where it was, stays up while it's checked.
    private static let keeps = 120.0, closeBy = 75.0
    private struct Search { let centre: CLLocationCoordinate2D; let minutes: Int; let arrival: Date?; let at: Date }
    private var last: Search?
    private var shown: CLLocationCoordinate2D?      // where the map was last put for this hunt

    private let rules: RulesProviding
    private let data: ParkingDataProviding
    private let location: DriveLocating
    private let now: () -> Date
    private var seq = 0      // the newest request wins

    init(rules: RulesProviding, data: ParkingDataProviding, location: DriveLocating, now: @escaping () -> Date = Date.init) {
        self.rules = rules; self.data = data; self.location = location; self.now = now
    }

    /// Answers with the middle of the list, for the map. A list around a place never asks where the phone is.
    @discardableResult func find(minutes: Int, car: CarFacts? = nil) async -> CLLocationCoordinate2D? {
        seq += 1
        let mine = seq
        let asked = now()
        if let time = arrival, time <= asked { arrival = nil }     // it has come
        let later = arrival, start = later ?? asked
        var keepsList = last.map { $0.minutes == minutes && $0.arrival == later && (0..<Self.keeps).contains(asked.timeIntervalSince($0.at)) } ?? false
        if !keepsList { empty() }     // no rows moving under a finger
        do {
            let c: CLLocationCoordinate2D
            if let destination { c = destination.coordinate } else { c = try await location.current() }
            guard mine == seq, !Task.isCancelled else { return nil }
            if keepsList, let last, Self.metres(last.centre, c) > Self.closeBy { keepsList = false; empty() }

            var free: [NearbySpot] = [], paid: [NearbySpot] = [], hasData = false
            var streets: [StreetFeature] = [], isMissing = false, isOffline = false
            let plans = NearbyPlans(rules: rules, start: start, minutes: minutes, car: car)
            // Further out when nothing free is close by: a free space is worth the drive, a paid one is wanted close.
            for reach in [500.0, 1500] where free.isEmpty || free.count + paid.count < 5 {
                let north = c.moved(reach, towards: 0), east = c.moved(reach, towards: 90)
                let up = north.latitude - c.latitude, across = east.longitude - c.longitude
                let box = GeoBox(west: c.longitude - across, south: c.latitude - up, east: c.longitude + across, north: c.latitude + up)
                async let bays = data.bays(in: box)
                if !isOffline {     // these need a connection; the bays don't. One wait for it to fail is enough.
                    do {
                        streets = try await data.streets(in: box)
                        isMissing = false
                    } catch let some as StreetsIncomplete {
                        streets = some.streets; isMissing = true
                    } catch {
                        isMissing = true; isOffline = true     // what loaded closer in still counts
                    }
                }
                let known = await bays
                guard mine == seq, !Task.isCancelled else { return nil }
                hasData = hasData || !known.isEmpty || !streets.isEmpty
                let wantsPaid = paid.count < 3
                let found = NearbyParking.near(c, within: reach, minutes: minutes, bays: known, streets: streets, rules: rules,
                                               now: start, asked: asked, cheapestFirst: destination == nil, plans: plans, wantsPaid: wantsPaid)
                free = found.free
                if wantsPaid { paid = found.paid }
            }
            if keepsList, isMissing, !isMissingStreets { return c }     // what's up is the fuller list
            show(free: triedLast(free), paid: triedLast(paid), isMissing: isMissing, wasUp: keepsList)
            noteCongestion(from: start, minutes: minutes, at: c)
            last = free.isEmpty && paid.isEmpty ? nil : Search(centre: c, minutes: minutes, arrival: later, at: asked)
            error = last != nil ? nil : nothingFound(minutes: minutes, isMissing: isMissing, hasStreets: !streets.isEmpty, hasData: hasData, isLater: later != nil)
            return c
        } catch {
            guard mine == seq else { return nil }
            let problem = error as? DriveError
            if keepsList, problem != .denied { return nil }     // a list two minutes old beats none
            if keepsList { empty() }
            isDenied = problem == .denied || problem == .tooVague
            self.error = problem == .tooVague ? "Finding parking needs your exact location. Turn on Precise Location in Settings."
                : isDenied ? "Finding parking needs your location. Turn it on in Settings."
                : "Couldn’t find where you are. Try again outside or near a window."
            return nil
        }
    }

    private func empty() {
        free = []; paid = []; error = nil; isDenied = false; isMissingStreets = false; congestion = nil; inCharge = []; last = nil
    }

    private func show(free: [NearbySpot], paid: [NearbySpot], isMissing: Bool, wasUp: Bool) {
        // The warning about missing streets is above the rows, so they move when it comes or goes.
        let isSame = isMissing == isMissingStreets && free.map(\.id) == self.free.map(\.id) && paid.map(\.id) == self.paid.map(\.id)
        self.free = free; self.paid = paid; isMissingStreets = isMissing
        guard wasUp, !isSame else { return }
        isSettling = true
        Task { try? await Task.sleep(for: .milliseconds(600)); isSettling = false }
    }

    private func nothingFound(minutes: Int, isMissing: Bool, hasStreets: Bool, hasData: Bool, isLater: Bool) -> String {
        if isMissing, hasStreets {
            return "Some streets \(destination == nil ? "around you" : "there") couldn’t load, and there’s nothing we can be sure of in the rest. Check your connection."
        }
        if isMissing { return destination == nil ? "Couldn’t load the streets around you. Check your connection." : "Couldn’t load the streets there. Check your connection." }
        if !hasData {
            return "CanPark has no parking data around \(destination == nil ? "you" : "there"). It covers most of London’s controlled parking zones, and nowhere outside London. Go by the signs."
        }
        return "Nothing we can be sure of within a mile for \(BayText.duration(minutes)). Try \(isLater ? "another time or " : "")a shorter stay."
    }

    /// Driving in or out in charging hours is what's charged for, so both ends of the stay count. These are real dates:
    /// the days it doesn't run, such as the Christmas break, are known.
    private func noteCongestion(from start: Date, minutes: Int, at centre: CLLocationCoordinate2D) {
        let all = free + paid
        let inside = Set(all.filter { rules.isInCongestionZone($0.coordinate) }.map(\.id))
        inCharge = inside.count == all.count ? [] : inside
        guard !inside.isEmpty else { congestion = nil; return }
        let end = start.addingTimeInterval(Double(minutes) * 60)
        congestion = charge(at: start) ?? charge(at: end).map { $0 + " if you leave at \(ParkedText.clock(end))" } ?? "No Congestion Charge for these times"
    }

    private func charge(at date: Date) -> String? {
        guard rules.congestion(at: date).isCharging else { return nil }
        // The price's words go by the day of the week, so before Christmas they can be about a day when it doesn't run.
        guard let words = rules.congestionStatus(for: rules.moment(for: date)), words.isCharging else { return "Congestion Charge applies" }
        return words.text
    }

    private func triedLast(_ spots: [NearbySpot]) -> [NearbySpot] {
        spots.filter { !tried.contains($0.id) } + spots.filter { tried.contains($0.id) }
    }

    private static func metres(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        CLLocation(latitude: a.latitude, longitude: a.longitude).distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }

    /// The map goes to a hunt's first list, and again only when a drive has taken the hunt somewhere else.
    func shouldShow(_ c: CLLocationCoordinate2D) -> Bool {
        if let shown, Self.metres(shown, c) < 500 { return false }
        shown = c
        return true
    }

    /// For when the car would get there; nil is now. The rows were for another time, so they go.
    func arrive(at date: Date?) {
        guard date != arrival else { return }
        seq += 1
        arrival = date
        empty()
    }
    /// Now, and the furthest ahead a list can look.
    var arrivals: ClosedRange<Date> { let from = now(); return from...ArrivalTime.latest(from: from) }

    func driving(to spot: NearbySpot) { tried.insert(spot.id); last = nil }

    /// A new hunt, near the phone or around a place. The map is already at the place.
    func startAfresh(near destination: Destination? = nil) {
        // The same question again a moment later can have the same list.
        if destination != nil || self.destination != nil || arrival != nil || !tried.isEmpty { empty() }
        seq += 1; hunt += 1
        tried = []; arrival = nil
        self.destination = destination; shown = destination?.coordinate
    }

    /// Asked for on the road, so it's the streets around the car now, whatever list was up before. The hunt goes on.
    func lookAroundPhone() {
        guard destination != nil || arrival != nil else { return }
        let before = tried
        startAfresh()
        tried = before
    }
}

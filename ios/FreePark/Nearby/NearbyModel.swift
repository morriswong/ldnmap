import CoreLocation
import Observation

/// "Find parking near me": where the phone is, then the closest places to park from now on.
@MainActor @Observable final class NearbyModel {
    private(set) var free: [NearbySpot] = []
    private(set) var paid: [NearbySpot] = []
    private(set) var isDenied = false
    private(set) var error: String?
    /// Streets already driven to on this hunt: they go last, so the next one is always at the top.
    private(set) var tried: Set<String> = []

    private let rules: RulesProviding
    private let data: ParkingDataProviding
    private let location: DriveLocating
    private let now: () -> Date
    private var seq = 0      // the newest request wins

    init(rules: RulesProviding, data: ParkingDataProviding, location: DriveLocating, now: @escaping () -> Date = Date.init) {
        self.rules = rules; self.data = data; self.location = location; self.now = now
    }

    /// Answers with where the phone is, for the map.
    @discardableResult func find(minutes: Int) async -> CLLocationCoordinate2D? {
        seq += 1
        let mine = seq
        free = []; paid = []; error = nil; isDenied = false     // no rows moving under a finger
        do {
            let c = try await location.current()
            var free: [NearbySpot] = [], paid: [NearbySpot] = [], isMissingStreets = false
            // Further out when nothing free is close by: a free space is worth the drive, a paid one is wanted close.
            for reach in [500.0, 1500] where free.isEmpty || free.count + paid.count < 5 {
                let north = c.moved(reach, towards: 0), east = c.moved(reach, towards: 90)
                let up = north.latitude - c.latitude, across = east.longitude - c.longitude
                let box = GeoBox(west: c.longitude - across, south: c.latitude - up, east: c.longitude + across, north: c.latitude + up)
                async let bays = data.bays(in: box)
                let streets = try? await data.streets(in: box)     // these need a connection; the bays don't
                isMissingStreets = streets == nil
                let found = NearbyParking.near(c, within: reach, minutes: minutes, bays: await bays, streets: streets ?? [], rules: rules, now: now())
                guard mine == seq else { return nil }
                free = found.free
                if paid.count < 3 { paid = found.paid }
            }
            self.free = triedLast(free); self.paid = triedLast(paid)
            if free.isEmpty, paid.isEmpty {
                error = isMissingStreets ? "Couldn’t load the streets around you. Check your connection."
                    : "Nothing we can be sure of within a mile for \(BayText.duration(minutes)). Try a shorter stay."
            }
            return c
        } catch {
            guard mine == seq else { return nil }
            isDenied = (error as? DriveError) == .denied
            self.error = isDenied ? "Finding parking needs your location. Turn it on in Settings."
                : "Couldn’t find where you are. Try again outside or near a window."
            return nil
        }
    }

    private func triedLast(_ spots: [NearbySpot]) -> [NearbySpot] {
        spots.filter { !tried.contains($0.id) } + spots.filter { tried.contains($0.id) }
    }

    func driving(to spot: NearbySpot) { tried.insert(spot.id) }
    /// A new hunt.
    func startAfresh() { tried = [] }
}

import CoreLocation
import Observation

/// "Find parking near me": where the phone is, then the closest places to park right now.
@MainActor @Observable final class NearbyModel {
    private(set) var spots: [NearbySpot] = []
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
    @discardableResult func find() async -> CLLocationCoordinate2D? {
        seq += 1
        let mine = seq
        spots = []; error = nil; isDenied = false     // no rows moving under a finger
        do {
            let c = try await location.current()
            var found: [NearbySpot] = [], isMissingStreets = false
            for reach in [500.0, 1500] where found.count < 5 {     // further out only when there's little close by
                let north = c.moved(reach, towards: 0), east = c.moved(reach, towards: 90)
                let up = north.latitude - c.latitude, across = east.longitude - c.longitude
                let box = GeoBox(west: c.longitude - across, south: c.latitude - up, east: c.longitude + across, north: c.latitude + up)
                async let bays = data.bays(in: box)
                let streets = try? await data.streets(in: box)     // these need a connection; the bays don't
                isMissingStreets = streets == nil
                found = NearbyParking.near(c, within: reach, bays: await bays, streets: streets ?? [], rules: rules, now: now())
                guard mine == seq else { return nil }
            }
            spots = found.filter { !tried.contains($0.id) } + found.filter { tried.contains($0.id) }
            if found.isEmpty {
                error = isMissingStreets ? "Couldn’t load the streets around you. Check your connection."
                    : "No parking we can be sure of within a mile. Check the signs around you."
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

    func driving(to spot: NearbySpot) { tried.insert(spot.id) }
    /// A new hunt.
    func startAfresh() { tried = [] }
}

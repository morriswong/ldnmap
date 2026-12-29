import CoreLocation
import Foundation
import Observation

/// The parked car: saving it, changing it, and keeping the alerts, countdown and widgets in line.
@MainActor @Observable final class ParkedModel {
    private(set) var car: ParkedCar?
    /// The bays it could be in, just after "I parked here".
    private(set) var spots: [ParkedSpot] = []
    private(set) var spotID: String?
    private(set) var isSaving = false
    private(set) var error: String?
    private(set) var needsSettings = false
    private(set) var alertsDenied = false
    private(set) var now: Date
    var showsSheet = false

    private let rules: RulesProviding
    private let data: ParkingDataProviding
    private let store: ParkedCarStoring
    private let location: ParkedLocating
    private let alerts: ParkedAlerting
    private let display: ParkedShowing
    private let clock: () -> Date
    private var seq = 0      // the newest request wins

    init(rules: RulesProviding, data: ParkingDataProviding, store: ParkedCarStoring, location: ParkedLocating,
         alerts: ParkedAlerting, display: ParkedShowing, clock: @escaping () -> Date = Date.init) {
        self.rules = rules; self.data = data; self.store = store; self.location = location
        self.alerts = alerts; self.display = display; self.clock = clock
        now = clock()
        car = store.load()
    }

    var coordinate: CLLocationCoordinate2D? { car.map { .init(latitude: $0.latitude, longitude: $0.longitude) } }

    /// On opening the app and every minute. A countdown can only be started while the app is open.
    func refresh() async {
        now = clock()
        alertsDenied = await alerts.isDenied()
        await display.show(car)
    }
    func tick() { now = clock() }

    /// "I parked here", from the button, Siri or a widget: where the phone is.
    func parkHere() async {
        guard !isSaving else { return }
        seq += 1
        let mine = seq
        isSaving = true; error = nil; needsSettings = false; showsSheet = true
        defer { if mine == seq { isSaving = false } }
        do {
            let c = try await location.current()
            let pad = 0.0006
            let box = GeoBox(west: c.longitude - pad, south: c.latitude - pad, east: c.longitude + pad, north: c.latitude + pad)
            async let bays = data.bays(in: box)
            async let zones = try? data.loadZones()
            // Street lines come over the network; without them, the zone's own hours still answer.
            let streets = (try? await data.streets(in: box)) ?? []
            let found = ParkedSpots.near(c, bays: await bays, streets: streets, zones: await zones ?? [], rules: rules, now: clock())
            guard mine == seq else { return }
            spots = found
            await save(found.first, at: c)
        } catch ParkedLocationError.denied {
            guard mine == seq else { return }
            needsSettings = true
            error = "Turn on location for CanPark in Settings, or tap your bay on the map and choose “I parked here”."
        } catch ParkedLocationError.tooVague {
            guard mine == seq else { return }
            error = "Your iPhone can’t tell exactly where you are. Tap your bay on the map and choose “I parked here”."
        } catch {
            guard mine == seq else { return }
            self.error = "Couldn’t find where you are. Try again outside, or tap your bay on the map."
        }
    }

    /// "I parked here" on a bay or street picked on the map.
    func park(in selection: MapSelection) async {
        guard let (spot, c) = ParkedSpots.spot(for: selection, rules: rules, now: clock()) else { return }
        seq += 1; isSaving = false; error = nil; needsSettings = false
        spots = [spot]; showsSheet = true
        await save(spot, at: c)
    }

    private func save(_ spot: ParkedSpot?, at c: CLLocationCoordinate2D) async {
        now = clock()
        spotID = spot?.id
        let new = ParkedCar(latitude: c.latitude, longitude: c.longitude, place: spot?.place ?? "Your car", area: spot?.area,
                            parkedAt: now, start: spot?.start ?? .check, rules: spot?.steps ?? [], hasEventDays: spot?.hasEventDays ?? false)
        guard await keep(new) else { return }
        isSaving = false     // it's saved: the question about alerts mustn't look like more waiting
        // Only now, when it's clear what the alerts are for.
        if new.alertsOn { alertsDenied = !(await alerts.allow()); await alerts.set(car.map { ParkedAlertPlan.alerts(for: $0, now: clock()) } ?? []) }
    }

    /// The nearest bay was the wrong one.
    func choose(_ spot: ParkedSpot) async {
        guard var new = car, spots.contains(spot) else { return }
        spotID = spot.id
        new.place = spot.place; new.area = spot.area; new.start = spot.start; new.rules = spot.steps; new.hasEventDays = spot.hasEventDays
        _ = await keep(new)
    }

    func setTicket(_ date: Date?) async { guard var new = car else { return }; new.ticketEnds = date; _ = await keep(new) }
    func setAlerts(_ on: Bool) async {
        guard var new = car else { return }
        new.alertsOn = on
        if on { alertsDenied = !(await alerts.allow()) }
        _ = await keep(new)
    }

    func moved() async {
        seq += 1; isSaving = false
        guard store.save(nil) else { error = "Couldn’t clear your parking spot. Try again."; return }
        car = nil; spots = []; spotID = nil; error = nil; showsSheet = false
        await alerts.set([])
        await display.show(nil)
    }

    /// Closing the sheet drops a look-up still under way, so it can't save a spot unseen.
    func closeSheet() {
        showsSheet = false; error = nil; needsSettings = false
        if isSaving { seq += 1; isSaving = false }
    }

    private func keep(_ new: ParkedCar) async -> Bool {
        guard store.save(new) else { error = "Couldn’t save your parking spot. Try again."; return false }
        car = new
        await alerts.set(ParkedAlertPlan.alerts(for: new, now: clock()))
        await display.show(new)
        return true
    }
}

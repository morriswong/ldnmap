import CoreLocation
import Foundation
import Observation

/// The parked car: saving it, changing it, and keeping the alerts, countdown and widgets in line.
@MainActor @Observable final class ParkedModel {
    private(set) var car: ParkedCar?
    private(set) var home: HomeSpot?
    /// The bays it could be in, just after "I parked here".
    private(set) var spots: [ParkedSpot] = []
    private(set) var spotID: String?
    /// Finding where the phone is. Nothing is saved yet.
    private(set) var isSaving = false
    /// The spot is saved, and what the rules are there is on its way.
    private(set) var isLookingUp = false
    private(set) var error: String?
    private(set) var needsSettings = false
    private(set) var alertsDenied = false
    private(set) var now: Date

    private let rules: RulesProviding
    private let data: ParkingDataProviding
    private let store: ParkedCarStoring
    private let homeStore: HomeStoring
    private let location: ParkedLocating
    private let alerts: ParkedAlerting
    private let display: ParkedShowing
    private let clock: () -> Date
    private var seq = 0      // the newest request wins
    private var isUpdating = false      // this and the next two: see update()
    private var alertsAreStale = false
    private var displayIsStale = false

    init(rules: RulesProviding, data: ParkingDataProviding, store: ParkedCarStoring, homeStore: HomeStoring, location: ParkedLocating,
         alerts: ParkedAlerting, display: ParkedShowing, clock: @escaping () -> Date = Date.init) {
        self.rules = rules; self.data = data; self.store = store; self.homeStore = homeStore; self.location = location
        self.alerts = alerts; self.display = display; self.clock = clock
        now = clock()
        car = store.load()
        home = homeStore.load()
    }

    var coordinate: CLLocationCoordinate2D? { car.map { .init(latitude: $0.latitude, longitude: $0.longitude) } }

    /// On opening the app and every minute. A countdown can only be started while the app is open.
    func refresh() async {
        now = clock()
        // The app was closed, or had no connection, before the rules came for a spot it had saved.
        if let car, car.needsRules, !isSaving, !isLookingUp {
            seq += 1; isLookingUp = true
            let mine = seq
            Task { await lookUp(car, mine) }
        }
        let wereDenied = alertsDenied
        alertsDenied = await alerts.isDenied()
        await update(alerts: wereDenied && !alertsDenied)
    }
    func tick() { now = clock() }

    /// "I parked here", from the button, Siri or a widget: where the phone is. The spot is saved as soon as that's known;
    /// its rules come after, and can take a while on a poor connection.
    func parkHere() async {
        guard !isSaving else { return }
        seq += 1
        let mine = seq
        isSaving = true; isLookingUp = false; error = nil; needsSettings = false
        defer { if mine == seq { isSaving = false } }
        do {
            let c = try await location.current()
            guard mine == seq else { return }
            now = clock()
            spots = []; spotID = nil
            let new = ParkedCar(latitude: c.latitude, longitude: c.longitude, place: "Your car", parkedAt: now, start: .check, rules: [], needsRules: true)
            guard keep(new) else { return }
            isSaving = false; isLookingUp = true
            await update()     // the last car's alerts and countdown go
            await lookUp(new, mine)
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

    /// Fills in what the rules are where the car was left, from when it was left.
    private func lookUp(_ parked: ParkedCar, _ mine: Int) async {
        defer { if mine == seq { isLookingUp = false } }
        let c = CLLocationCoordinate2D(latitude: parked.latitude, longitude: parked.longitude)
        let pad = 0.0006
        let box = GeoBox(west: c.longitude - pad, south: c.latitude - pad, east: c.longitude + pad, north: c.latitude + pad)
        async let bays = data.bays(in: box)
        async let zones = try? data.loadZones()
        // Street lines come over the network; without them, the zone's own hours still answer.
        let streets = try? await data.streets(in: box)
        let found = ParkedSpots.near(c, bays: await bays, streets: streets ?? [], zones: await zones ?? [], rules: rules, now: parked.parkedAt)
        // Moved, or parked again, while this was loading: that's the newer answer.
        guard mine == seq, let car, car.parkedAt == parked.parkedAt else { return }
        spots = found
        await finish(car, with: found.first, needsRules: found.isEmpty && streets == nil)
    }

    /// "I parked here" on a bay or street picked on the map.
    func park(in selection: MapSelection) async {
        now = clock()
        guard let (spot, c) = ParkedSpots.spot(for: selection, rules: rules, now: now) else { return }
        seq += 1; isSaving = false; isLookingUp = false; error = nil; needsSettings = false
        spots = [spot]
        await finish(ParkedCar(latitude: c.latitude, longitude: c.longitude, place: spot.place, parkedAt: now, start: spot.start, rules: spot.steps), with: spot)
    }

    /// Saves the car with what's known about where it is, then sets its alerts, once.
    private func finish(_ parked: ParkedCar, with spot: ParkedSpot?, needsRules: Bool = false) async {
        now = clock()
        var new = parked
        if let spot { new.fill(from: spot) }
        new.needsRules = needsRules
        if let home, home.covers(new, spot: spot) { new.isHome = true }
        guard keep(new) else { return }
        spotID = spot?.id
        isLookingUp = false     // it's done: the question about alerts mustn't look like more waiting
        await update(alerts: false)
        // Only now, when it's clear what the alerts are for.
        if new.reminder != .off, !new.isHome { alertsDenied = !(await alerts.allow()) }
        await update(display: false)
    }

    /// The nearest bay was the wrong one.
    func choose(_ spot: ParkedSpot) async {
        guard var new = car, spots.contains(spot) else { return }
        spotID = spot.id
        new.fill(from: spot)
        if keep(new) { await update() }
    }

    /// Automatic, the driver's own time, or off: the one way the Reminder group changes what's tracked.
    func setReminder(_ reminder: ParkedReminder) async {
        guard var new = car else { return }
        new.reminder = reminder
        guard keep(new) else { return }     // before asking about alerts, so rules that come meanwhile aren't undone
        if reminder != .off { alertsDenied = !(await alerts.allow()) }
        await update()
    }

    /// "This is home": this car can stay, and so can one left here again.
    func setHome() async {
        guard var new = car else { return }
        let spot = HomeSpot(latitude: new.latitude, longitude: new.longitude)
        guard homeStore.save(spot) else { error = "Couldn’t save your home spot. Try again."; return }
        home = spot; error = nil
        new.isHome = true
        new.reminder = .automatic     // a time of their own that has passed would still ask them to move
        if keep(new) { await update() }
    }

    func forgetHome() async {
        guard homeStore.save(nil) else { error = "Couldn’t remove your home spot. Try again."; return }
        home = nil; error = nil
        guard var new = car, new.isHome else { return }
        new.isHome = false
        if keep(new) { await update() }
    }

    func moved() async {
        seq += 1; isSaving = false; isLookingUp = false
        guard store.save(nil) else { error = "Couldn’t clear your parking spot. Try again."; return }
        car = nil; spots = []; spotID = nil; error = nil
        await update()
    }

    /// Closing the car's page drops a look-up of where it is, so it can't save a spot unseen. One that's saved still gets
    /// its rules.
    func stopLooking() {
        error = nil; needsSettings = false
        if isSaving { seq += 1; isSaving = false }
    }

    private func keep(_ new: ParkedCar) -> Bool {
        guard store.save(new) else { error = "Couldn’t save your parking spot. Try again."; return false }
        car = new
        return true
    }

    /// Brings the alerts, and the countdown and widgets, in line with the car as it is now. One at a time, and again if
    /// the car changed meanwhile, so a slow one can't finish last and leave an old car's behind.
    private func update(alerts setsAlerts: Bool = true, display setsDisplay: Bool = true) async {
        alertsAreStale = alertsAreStale || setsAlerts
        displayIsStale = displayIsStale || setsDisplay
        guard !isUpdating else { return }
        isUpdating = true
        defer { isUpdating = false }
        while alertsAreStale || displayIsStale {
            if alertsAreStale {
                alertsAreStale = false
                await alerts.set(car.map { ParkedAlertPlan.alerts(for: $0, now: clock()) } ?? [])
            }
            if displayIsStale {
                displayIsStale = false
                await display.show(car)
            }
        }
    }
}

private extension ParkedCar {
    mutating func fill(from spot: ParkedSpot) {
        place = spot.place; area = spot.area; start = spot.start; rules = spot.steps; hasEventDays = spot.hasEventDays; needsRules = false
    }
}

import CoreLocation
import Foundation
import Observation

/// The parked car: saving it, changing it, and keeping the alerts, countdown and widgets in line.
@MainActor @Observable final class ParkedModel {
    private(set) var car: ParkedCar?
    private(set) var home: HomeSpot?
    /// Whether a newly parked car is one to be reminded about: off until the driver asks, then as they last chose.
    private(set) var remindsToMove: Bool
    private static let remindsKey = "remindsToMove"
    /// The bays it could be in, just after "I parked here".
    private(set) var spots: [ParkedSpot] = []
    private(set) var spotID: String?
    /// Finding where the phone is. Nothing is saved yet.
    private(set) var isSaving = false
    /// The spot is saved, and what the rules are there is on its way.
    private(set) var isLookingUp = false
    private(set) var error: String? { didSet { couldntFind = false } }
    /// The error is about finding where the phone is, so that can be tried again, even with an older spot still saved.
    private(set) var couldntFind = false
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
    private let defaults: UserDefaults
    private let clock: () -> Date
    private var seq = 0      // the newest request wins
    private var isUpdating = false      // this and the next two: see update()
    /// True from the start: the last run may have ended before it had set them, or while notifications were off.
    private var alertsAreStale = true
    private var displayIsStale = false

    init(rules: RulesProviding, data: ParkingDataProviding, store: ParkedCarStoring, homeStore: HomeStoring, location: ParkedLocating,
         alerts: ParkedAlerting, display: ParkedShowing, defaults: UserDefaults = .standard, clock: @escaping () -> Date = Date.init) {
        self.rules = rules; self.data = data; self.store = store; self.homeStore = homeStore; self.location = location
        self.alerts = alerts; self.display = display; self.defaults = defaults; self.clock = clock
        remindsToMove = defaults.bool(forKey: Self.remindsKey)
        now = clock()
        car = store.load()
        home = homeStore.load()
        // Builds before there was a choice reminded everyone. A car saved by one goes quiet, once.
        if defaults.object(forKey: Self.remindsKey) == nil {
            defaults.set(false, forKey: Self.remindsKey)
            if var old = car, old.reminder == .automatic {
                old.reminder = .off
                if store.save(old) { car = old }
            }
        }
    }

    /// The driver's own permit, while it's good: where it covers, there's nothing to move the car for.
    private(set) var permit: PermitZone?
    func set(permit new: PermitZone?) async {
        guard new != permit else { return }
        permit = new
        guard let parked = car, !parked.isHome, !parked.needsRules, !isSaving, !isLookingUp else { return }
        let mine = seq, box = Self.box(around: parked)
        let bays = await data.bays(in: box).map { $0.covered(by: new) }, zones = (try? await data.loadZones()) ?? []
        let streets = parked.rulesFrom?.hasPrefix("bay") == true ? [] : (try? await data.streets(in: box)) ?? []
        // The same place as before, by the new permit. Only one whose place is known: never a guess at another bay.
        guard mine == seq, permit == new, var now = car, now.parkedAt == parked.parkedAt, now.rulesFrom != nil,
              let place = ParkedSpots.place(of: now, bays: bays, streets: streets, zones: zones, rules: rules, permit: new) else { return }
        let stay = place.stay(now.parkedAt)
        guard stay.start != now.start || (stay.start == .free && stay.steps.isEmpty != now.rules.isEmpty) else { return }
        now.start = stay.start; now.rules = stay.steps; now.rulesUntil = nil
        guard store.save(now) else { return }
        car = now
        await update()
        catchUp()
    }

    var coordinate: CLLocationCoordinate2D? { car.map { .init(latitude: $0.latitude, longitude: $0.longitude) } }

    /// On opening the app and every minute. A countdown can only be started while the app is open.
    func refresh() async {
        now = clock()
        catchUp()
        let wereDenied = alertsDenied
        alertsDenied = await alerts.isDenied()
        await update(alerts: wereDenied && !alertsDenied)
    }
    func tick() { now = clock() }

    /// Looks up what's missing: rules that never came, as the app was closed or had no connection, or the days after the
    /// ones worked out so far. A week from today is always known, as the app may not be opened again before then.
    private func catchUp() {
        let london = ParkedText.london
        guard let car, !isSaving, !isLookingUp, let week = london.date(byAdding: .day, value: ParkedCar.daysKnown, to: london.startOfDay(for: now)),
              car.needsRules || (car.goesOn && car.rulesEnd < week) else { return }
        seq += 1; isLookingUp = true
        let mine = seq
        Task {
            let done = location.stayAwake()
            defer { done() }
            guard car.needsRules else { return await carryOn(car, to: week, mine) }
            await lookUp(car, mine)
            if self.car?.needsRules == false { catchUp() }     // parked days ago, so that week may be nearly over
        }
    }

    /// The same bay's or street's hours for the days ahead. It's still the driver's choice of bay, and still parked since then.
    private func carryOn(_ parked: ParkedCar, to week: Date, _ mine: Int) async {
        defer { if mine == seq { isLookingUp = false } }
        let box = Self.box(around: parked)
        let permit = permit
        let bays = await data.bays(in: box).map { $0.covered(by: permit) }, zones = (try? await data.loadZones()) ?? []
        // A bay's own hours are on the phone; a street's may have to come over the network.
        let streets = parked.rulesFrom?.hasPrefix("bay") == true ? [] : (try? await data.streets(in: box)) ?? []
        // Another bay chosen, or the car moved, meanwhile. A new reminder is kept.
        guard mine == seq, var new = car, new.parkedAt == parked.parkedAt, new.rules == parked.rules, new.rulesFrom == parked.rulesFrom,
              let place = ParkedSpots.place(of: new, bays: bays, streets: streets, zones: zones, rules: rules, permit: permit),
              let more = ParkedPlan.carryOn(new, to: week, now: now, stay: place.stay) else { return }
        new.rules = more.rules; new.rulesUntil = more.until; new.rulesFrom = place.key
        guard store.save(new) else { return }     // nobody asked for this, so there's nothing to say: it's tried again next time
        car = new
        await update()
    }

    /// "I parked here", from the button, Siri or a widget: where the phone is. The spot is saved as soon as that's known;
    /// its rules come after, and can take a while on a poor connection. `atHome`: this is where the driver lives, too.
    func parkHere(atHome: Bool = false) async {
        guard !isSaving else { return }
        seq += 1
        let mine = seq
        isSaving = true; isLookingUp = false; error = nil; needsSettings = false
        defer { if mine == seq { isSaving = false } }
        func say(_ problem: String) { error = problem; couldntFind = true }
        // The phone often goes in a pocket right after the tap, and the alerts are only set at the end of this.
        let done = location.stayAwake()
        defer { done() }
        do {
            let c = try await location.current()
            guard mine == seq else { return }
            now = clock()
            spots = []; spotID = nil
            let new = ParkedCar(latitude: c.latitude, longitude: c.longitude, place: "Your car", parkedAt: now, start: .check, rules: [],
                                reminder: usualReminder, needsRules: true, isHome: atHome)
            guard keep(new), !atHome || keepHome(new) else { return }
            isSaving = false; isLookingUp = true
            await update()     // the last car's alerts and countdown go
            await lookUp(new, mine)
        } catch ParkedLocationError.denied {
            guard mine == seq else { return }
            needsSettings = true
            say("Turn on location for CanPark in Settings.")
        } catch ParkedLocationError.imprecise {
            guard mine == seq else { return }
            needsSettings = true
            say("Turn on Precise Location for CanPark in Settings.")
        } catch ParkedLocationError.tooVague {
            guard mine == seq else { return }
            say("Your iPhone can’t tell exactly where you are. Try again outside.")
        } catch {
            guard mine == seq else { return }
            say("Couldn’t find where you are. Try again outside.")
        }
    }

    /// Fills in what the rules are where the car was left, from when it was left.
    private func lookUp(_ parked: ParkedCar, _ mine: Int) async {
        defer { if mine == seq { isLookingUp = false } }
        let c = CLLocationCoordinate2D(latitude: parked.latitude, longitude: parked.longitude)
        let box = Self.box(around: parked)
        async let bays = data.bays(in: box)
        async let zones = try? data.loadZones()
        // Street lines come over the network; without them, the zone's own hours still answer.
        let streets = try? await data.streets(in: box)
        let found = ParkedSpots.near(c, bays: await bays.map { $0.covered(by: permit) }, streets: streets ?? [], zones: await zones ?? [], rules: rules, now: parked.parkedAt, permit: permit)
        // Moved, or parked again, while this was loading: that's the newer answer.
        guard mine == seq, let car, car.parkedAt == parked.parkedAt else { return }
        spots = found
        await finish(car, with: found.first, needsRules: found.isEmpty && streets == nil)
    }

    private static func box(around car: ParkedCar) -> GeoBox {
        let pad = 0.0006
        return GeoBox(west: car.longitude - pad, south: car.latitude - pad, east: car.longitude + pad, north: car.latitude + pad)
    }

    /// "I parked here" on a bay or street picked on the map.
    func park(in selection: MapSelection) async {
        now = clock()
        guard let (spot, c) = ParkedSpots.spot(for: selection, rules: rules, now: now, permit: permit) else { return }
        seq += 1; isSaving = false; isLookingUp = false; error = nil; needsSettings = false
        spots = [spot]
        await finish(ParkedCar(latitude: c.latitude, longitude: c.longitude, place: spot.place, parkedAt: now, start: spot.start, rules: spot.steps, reminder: usualReminder), with: spot)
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
        if let home, home.covers(new, spot: spot) { new.isHome = true }     // the wrong one may have been a yellow line
        if keep(new) { await update() }
    }

    /// Automatic, the driver's own time, or off: the one way the Reminder group changes what's tracked.
    func setReminder(_ reminder: ParkedReminder) async {
        guard var new = car else { return }
        new.reminder = reminder
        guard keep(new) else { return }     // before asking about alerts, so rules that come meanwhile aren't undone
        switch reminder {     // the next car starts the same way
        case .automatic: remember(true)
        case .off: remember(false)
        case .own: break
        }
        if reminder != .off { alertsDenied = !(await alerts.allow()) }
        await update()
    }

    /// The choice on its own, with or without a car parked now. A time of their own for this one stays.
    func setRemindsToMove(_ on: Bool) async {
        remember(on)
        if let car, car.reminder == .automatic || car.reminder == .off { return await setReminder(on ? .automatic : .off) }
        if on { alertsDenied = !(await alerts.allow()) }
    }
    private func remember(_ on: Bool) { remindsToMove = on; defaults.set(on, forKey: Self.remindsKey) }
    private var usualReminder: ParkedReminder { remindsToMove ? .automatic : .off }

    /// "This is home": this car can stay, and so can one left here again.
    func setHome() async {
        guard var new = car else { return }
        guard keepHome(new) else { return }
        new.isHome = true
        new.reminder = usualReminder     // a time of their own that has passed would still ask them to move
        if keep(new) { await update() }
    }

    private(set) var isFindingHome = false
    /// Home is where the phone is now, with or without a car parked there. false when it couldn't be found or saved.
    func setHomeHere() async -> Bool {
        guard !isFindingHome else { return false }
        isFindingHome = true; error = nil; needsSettings = false
        defer { isFindingHome = false }
        do { return await setHome(at: try await location.current()) }
        catch ParkedLocationError.denied { needsSettings = true; error = "Turn on location for CanPark in Settings, or type your address." }
        catch ParkedLocationError.imprecise { needsSettings = true; error = "Turn on Precise Location for CanPark in Settings, or type your address." }
        catch { self.error = "Couldn’t find where you are. Try again, or type your address." }
        return false
    }

    func setHome(at c: CLLocationCoordinate2D) async -> Bool {
        let spot = HomeSpot(latitude: c.latitude, longitude: c.longitude)
        guard homeStore.save(spot) else { error = "Couldn’t save your home spot. Try again."; return false }
        home = spot; error = nil
        // A car that's already parked may be at home now, or not any more.
        guard var new = car, new.isHome != spot.covers(new, spot: nil) else { return true }
        new.isHome.toggle()
        if new.isHome { new.reminder = usualReminder }
        if keep(new) { await update() }
        return true
    }

    private func keepHome(_ car: ParkedCar) -> Bool {
        let spot = HomeSpot(latitude: car.latitude, longitude: car.longitude)
        guard homeStore.save(spot) else { error = "Couldn’t save your home spot. Try again."; return false }
        home = spot; error = nil
        return true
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

    /// Everything kept about where the car is and lives, and the choice about reminders. false when it couldn't be cleared.
    func reset() async -> Bool {
        await moved()
        await forgetHome()
        remindsToMove = false
        defaults.removeObject(forKey: Self.remindsKey)
        return car == nil && home == nil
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
        rulesFrom = spot.key; rulesUntil = nil
    }
}

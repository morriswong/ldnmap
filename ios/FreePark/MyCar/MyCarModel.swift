import Foundation
import Observation

/// The driver's own car: what the lookup says about it, their dates and what they still have to pay.
@MainActor @Observable final class MyCarModel {
    private(set) var car: MyCar
    private(set) var isLooking = false
    private(set) var error: String?
    private(set) var alertsDenied = false
    private(set) var now: Date
    /// The last date moved on a year, so it can be undone while the page is open.
    struct Renewal: Equatable { let which: CarDate; let from: Date; let to: Date }
    private(set) var renewal: Renewal?

    enum AddStep: Int, CaseIterable { case plate = 1, check, dates }
    /// Where adding a car has got to, and the car so far. Nothing is saved until the last step.
    private(set) var step = AddStep.plate
    private(set) var draft: MyCar?
    private var datesBefore: [String: Date] = [:]      // the driver's own dates when the draft began

    private let lookup: PlateLooking
    private let alerts: ParkedAlerting
    private let store: (MyCar?) -> Bool
    private let clock: () -> Date
    private var seq = 0      // the newest request wins
    private var isRefreshing = false

    init(saved: MyCar?, store: @escaping (MyCar?) -> Bool, lookup: PlateLooking, alerts: ParkedAlerting, clock: @escaping () -> Date = Date.init) {
        car = saved ?? MyCar()
        self.store = store; self.lookup = lookup; self.alerts = alerts; self.clock = clock
        now = clock()
    }

    var needsAttention: Bool { car.needsAttention(now: now) }

    func find(_ text: String) async {
        guard let plate = Plate.tidy(text) else { error = "That doesn’t look like a UK number plate."; return }
        isLooking = true; error = nil
        await look(up: plate) { found in
            draft = MyCar(record: found.keeping(car.record), checked: clock(), ownDates: car.ownDates, hasAskedForDetails: true, permitZone: car.permitZone)
            datesBefore = car.ownDates
            step = .check
        } failed: { error = $0 }
    }
    func editDraft(_ edit: (inout MyCar) -> Void) { if var new = draft { edit(&new); draft = new } }
    func confirm() { step = .dates }
    func saveDraft() async -> Bool {
        guard let draft else { return false }
        // Only the dates added, moved or removed here: any other could have been changed on My car since.
        var dates = car.ownDates
        for which in CarDate.allCases.map(\.rawValue) where draft.ownDates[which] != datesBefore[which] { dates[which] = draft.ownDates[which] }
        guard await change({ $0 = MyCar(record: draft.record, shape: draft.shape, checked: draft.checked, ownDates: dates, bills: $0.bills, hasAskedForDetails: true, putOff: $0.putOff, permitZone: $0.permitZone) }) else { return false }
        stopAdding()
        return true
    }
    func stopAdding() {
        seq += 1
        isLooking = false; error = nil; draft = nil; step = .plate
    }

    /// MOT and tax change when they're renewed, so the lookup is asked again, at most once a day. A car saved before
    /// the lookup knew about recalls and the last MOT is asked about once more straight away.
    func refresh() async {
        now = clock()
        alertsDenied = await alerts.isDenied()
        guard let record = car.record, !isLooking, !isRefreshing,
              car.hasAskedForDetails != true || now.timeIntervalSince(car.checked ?? .distantPast) > 20 * 3600 else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        await look(up: record.registration) { found in
            await change { $0.record = found.keeping($0.record); $0.checked = clock(); $0.hasAskedForDetails = true }
        } failed: { _ in }      // what's saved still stands
    }
    func tick() { now = clock() }

    private func look(up plate: String, found: (PlateRecord) async -> Void, failed: (String) -> Void) async {
        seq += 1
        let mine = seq
        do {
            let record = try await lookup.find(plate)
            guard mine == seq else { return }
            await found(record)
        } catch {
            guard mine == seq else { return }
            failed((error as? PlateLookupError ?? .offline).message)
        }
        if mine == seq { isLooking = false }
    }

    func pick(shape: String?) async { await change { $0.shape = shape } }
    func set(_ which: CarDate, to date: Date?) async { renewal = nil; await change { $0.set(which, to: date) } }

    /// "I’ve renewed it", on the page or on a reminder. A reminder can be old, so it only counts when the date is due.
    func renew(_ which: CarDate) async {
        now = clock()
        guard let from = car.date(which), let to = car.renewal(of: which, now: now) else { return }
        renewal = nil
        if await change({ $0.set(which, to: to) }) { renewal = Renewal(which: which, from: from, to: to) }
    }
    func undoRenewal() async {
        guard let undo = renewal else { return }
        renewal = nil
        await change { $0.set(undo.which, to: undo.from) }
    }
    func forgetRenewal() { renewal = nil }
    /// One more reminder, at 9am tomorrow.
    func remindTomorrow(_ which: CarDate) async {
        now = clock()
        guard car.isUrgent(which, now: now), car.date(which) != nil else { return }
        let tomorrow = ParkedText.london.date(byAdding: .day, value: 1, to: ParkedText.london.startOfDay(for: now))!
        await change { $0.putOff = ($0.putOff ?? [:]).merging([which.rawValue: tomorrow]) { $1 } }
    }
    func add(_ kind: Bill.Kind) async { await change { $0.bills.insert(Bill(kind: kind, day: clock()), at: 0) } }
    func move(_ bill: Bill, to day: Date) async {
        await change { car in car.bills.firstIndex { $0.id == bill.id }.map { car.bills[$0].day = day } }
    }
    func done(_ bill: Bill) async { await change { car in car.bills.removeAll { $0.id == bill.id } } }

    func set(permit zone: PermitZone?) async { await change { $0.permitZone = zone } }
    func removePermit() async { renewal = nil; await change { $0.permitZone = nil; $0.set(.permit, to: nil) } }

    /// Everything, bills included. false when it couldn't be cleared.
    func reset() async -> Bool {
        stopAdding()
        renewal = nil
        guard store(nil) else { error = "Couldn’t clear your car. Try again."; return false }
        car = MyCar()
        await alerts.set([])
        return true
    }

    /// Takes the plate and its dates away. What's still to pay stays.
    func removeCar() async {
        seq += 1
        isLooking = false; error = nil; renewal = nil
        await change { $0 = MyCar(bills: $0.bills) }
    }

    @discardableResult private func change(_ edit: (inout MyCar) -> Void) async -> Bool {
        var new = car
        edit(&new)
        guard store(new == MyCar() ? nil : new) else { error = "Couldn’t save that on your iPhone. Try again."; return false }
        car = new; now = clock()
        let planned = new.alerts(now: now)
        if !planned.isEmpty { alertsDenied = !(await alerts.allow()) }
        if car == new { await alerts.set(planned) }      // otherwise changed again while iOS was asking
        return true
    }
}

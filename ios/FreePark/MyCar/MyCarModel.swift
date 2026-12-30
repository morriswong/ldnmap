import Foundation
import Observation

/// The driver's own car: what the lookup says about it, their dates and what they still have to pay.
@MainActor @Observable final class MyCarModel {
    private(set) var car: MyCar
    private(set) var isLooking = false
    private(set) var error: String?
    private(set) var alertsDenied = false
    private(set) var now: Date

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
        await look(up: plate) { self.error = $0 }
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
        await look(up: record.registration) { _ in }      // what's saved still stands
    }
    func tick() { now = clock() }

    private func look(up plate: String, failed: (String) -> Void) async {
        seq += 1
        let mine = seq
        do {
            let found = try await lookup.find(plate)
            guard mine == seq else { return }
            await change { $0.record = found.keeping($0.record); $0.checked = clock(); $0.hasAskedForDetails = true }
        } catch {
            guard mine == seq else { return }
            failed((error as? PlateLookupError ?? .offline).message)
        }
        if mine == seq { isLooking = false }
    }

    func set(_ which: CarDate, to date: Date?) async { await change { $0.ownDates[which.rawValue] = date } }
    func add(_ kind: Bill.Kind) async { await change { $0.bills.insert(Bill(kind: kind, day: clock()), at: 0) } }
    func move(_ bill: Bill, to day: Date) async {
        await change { car in car.bills.firstIndex { $0.id == bill.id }.map { car.bills[$0].day = day } }
    }
    func done(_ bill: Bill) async { await change { car in car.bills.removeAll { $0.id == bill.id } } }

    /// Takes the plate and its dates away. What's still to pay stays.
    func removeCar() async {
        seq += 1
        isLooking = false; error = nil
        await change { $0 = MyCar(bills: $0.bills) }
    }

    private func change(_ edit: (inout MyCar) -> Void) async {
        var new = car
        edit(&new)
        guard store(new == MyCar() ? nil : new) else { error = "Couldn’t save that on your iPhone. Try again."; return }
        car = new; now = clock()
        let planned = new.alerts(now: now)
        if !planned.isEmpty { alertsDenied = !(await alerts.allow()) }
        guard car == new else { return }      // changed again while iOS was asking
        await alerts.set(planned)
    }
}

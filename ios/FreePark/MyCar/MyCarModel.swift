import Foundation
import Observation
import UIKit

/// The driver's own car: what the lookup says about it, its photo, their dates and what they still have to pay.
@MainActor @Observable final class MyCarModel {
    private(set) var car: MyCar
    private(set) var photo: CarPhoto? { didSet { image = photo.flatMap { UIImage(data: $0.jpeg) } } }
    private(set) var image: UIImage?
    private(set) var isLooking = false
    private(set) var error: String?
    private(set) var alertsDenied = false
    private(set) var now: Date

    private let lookup: PlateLooking
    private let photos: CarPhotoFinding
    private let alerts: ParkedAlerting
    private let store: (MyCar?) -> Bool
    private let storePhoto: (CarPhoto?) -> Void
    private let clock: () -> Date
    private var seq = 0      // the newest request wins
    private var hasNoPhoto = false

    init(saved: MyCar?, store: @escaping (MyCar?) -> Bool, photo: CarPhoto? = nil, storePhoto: @escaping (CarPhoto?) -> Void = { _ in },
         lookup: PlateLooking, photos: CarPhotoFinding, alerts: ParkedAlerting, clock: @escaping () -> Date = Date.init) {
        car = saved ?? MyCar()
        self.store = store; self.lookup = lookup; self.alerts = alerts; self.clock = clock
        self.photos = photos; self.storePhoto = storePhoto
        now = clock()
        self.photo = photo; image = photo.flatMap { UIImage(data: $0.jpeg) }     // didSet doesn't run in an init
    }

    var needsAttention: Bool { car.needsAttention(now: now) }

    func find(_ text: String) async {
        guard let plate = Plate.tidy(text) else { error = "That doesn’t look like a UK number plate."; return }
        isLooking = true; error = nil
        await look(up: plate) { self.error = $0 }
        await findPhoto()
    }

    /// One of the same model, until the driver picks their own.
    private func findPhoto() async {
        guard let record = car.record, photo == nil, !hasNoPhoto else { return }
        do {
            let found = try await photos.photo(of: record)
            guard car.record?.registration == record.registration, photo == nil else { return }
            if found == nil { hasNoPhoto = true } else { use(found) }
        } catch {}      // busy or offline: the next time the app opens
    }
    func use(_ photo: CarPhoto?) { self.photo = photo; storePhoto(photo) }

    /// MOT and tax change when they're renewed, so the lookup is asked again, at most once a day.
    func refresh() async {
        now = clock()
        alertsDenied = await alerts.isDenied()
        guard let record = car.record, !isLooking else { return }
        // A car saved without its model came from an older version, so it's asked about again straight away.
        if record.model == nil || now.timeIntervalSince(car.checked ?? .distantPast) > 20 * 3600 {
            await look(up: record.registration) { _ in }      // what's saved still stands
        }
        await findPhoto()
    }
    func tick() { now = clock() }

    private func look(up plate: String, failed: (String) -> Void) async {
        seq += 1
        let mine = seq
        do {
            let found = try await lookup.find(plate)
            guard mine == seq else { return }
            await change { $0.record = found; $0.checked = clock() }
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
        isLooking = false; error = nil; hasNoPhoto = false
        use(nil)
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

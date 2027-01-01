import XCTest

@MainActor final class MyCarTests: XCTestCase {
    private final class Lookup: PlateLooking, @unchecked Sendable {
        var result: Result<PlateRecord, Error> = .success(MyCarTests.golf), asked: [String] = []
        func find(_ plate: String) async throws -> PlateRecord { asked.append(plate); return try result.get() }
    }
    private final class Alerts: ParkedAlerting {
        var allowed = true, set: [ParkedAlert] = []
        func allow() async -> Bool { allowed }
        func isDenied() async -> Bool { !allowed }
        func set(_ a: [ParkedAlert]) async { set = a }
    }
    nonisolated private static let golf = record()
    nonisolated private static func record(tax: String? = "Taxed", due: String? = "2027-08-01", mot: String? = "Valid", expiry: String? = "2027-02-14") -> PlateRecord {
        PlateRecord(registration: "AB12CDE", make: "VOLKSWAGEN", model: "GOLF", colour: "BLUE", year: 2019, taxStatus: tax, taxDue: due, motStatus: mot, motExpiry: expiry)
    }
    private func at(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 12) -> Date { ParkedText.london.date(from: DateComponents(year: y, month: mo, day: d, hour: h))! }

    private let lookup = Lookup(), alerts = Alerts()
    private var saved: MyCar?, saves = true
    private lazy var clock = at(2026, 12, 29)
    private lazy var model = MyCarModel(saved: nil, store: { [unowned self] in if saves { saved = $0 }; return saves }, lookup: lookup, alerts: alerts, clock: { [unowned self] in clock })

    private func add(_ plate: String) async { await model.find(plate); model.confirm(); _ = await model.saveDraft() }

    func testPlates() {
        XCTAssertEqual(Plate.tidy(" ab12 cde"), "AB12CDE"); XCTAssertEqual(Plate.tidy("A1"), "A1")
        for bad in ["", "HELLO", "12345", "AB12 CDEF", "AB12<E"] { XCTAssertNil(Plate.tidy(bad), bad) }
        XCTAssertEqual(Plate.spaced("AB12CDE"), "AB12 CDE"); XCTAssertEqual(Plate.spaced("A1"), "A1")
    }

    func testAddingACar() async {
        await add("ab12 cde")
        XCTAssertEqual(lookup.asked, ["AB12CDE"]); XCTAssertEqual(saved?.record, Self.golf); XCTAssertFalse(model.isLooking)
        XCTAssertEqual(model.car.line(.mot, now: clock), "Runs out 14 Feb 2027"); XCTAssertEqual(model.car.line(.tax, now: clock), "Due 1 Aug 2027")
        XCTAssertFalse(model.needsAttention)
        XCTAssertEqual(alerts.set.map(\.date), [at(2027, 1, 15, 9), at(2027, 2, 7, 9), at(2027, 2, 13, 9), at(2027, 7, 2, 9), at(2027, 7, 25, 9), at(2027, 7, 31, 9)])
        XCTAssertEqual(alerts.set[2].title, "MOT: 1 day left"); XCTAssertEqual(alerts.set[2].body, "Runs out tomorrow. Book a test to avoid a fine.")
    }

    func testThePermitsZoneOutlivesALookUpAndGoesInAReset() async {
        let zone = PermitZone(borough: "hf", zone: "B", ruleKey: "hf:B")
        await model.set(permit: zone); await model.set(.permit, to: at(2027, 6, 1))
        await add("ab12 cde")
        XCTAssertEqual(saved?.permitZone, zone); XCTAssertFalse(alerts.set.isEmpty)
        await model.removePermit()
        XCTAssertNil(saved?.permitZone); XCTAssertNil(saved?.date(.permit)); XCTAssertNotNil(saved?.record, "only the permit goes")
        await model.set(permit: zone)
        let done = await model.reset()
        XCTAssertTrue(done); XCTAssertNil(saved); XCTAssertEqual(model.car, MyCar()); XCTAssertEqual(alerts.set, [])
    }

    func testNothingIsSavedUntilTheLastStep() async {
        await model.set(.insurance, to: at(2027, 3, 1)); await model.add(.dartford)
        let before = saved
        await model.find("ab12 cde")
        XCTAssertEqual(model.step, .check); XCTAssertEqual(model.draft?.record, Self.golf); XCTAssertEqual(saved, before); XCTAssertNil(model.car.record)
        model.stopAdding()      // not my car, or closed
        XCTAssertEqual(model.step, .plate); XCTAssertNil(model.draft); XCTAssertEqual(saved, before)
        await model.find("ab12 cde"); model.confirm(); model.editDraft { $0.ownDates["permit"] = at(2027, 4, 1) }
        XCTAssertEqual(model.step, .dates); XCTAssertEqual(saved, before)
        saves = false
        let failed = await model.saveDraft()
        XCTAssertFalse(failed); XCTAssertEqual(model.step, .dates, "stays there to try again"); XCTAssertNotNil(model.error)
        saves = true
        let worked = await model.saveDraft()
        XCTAssertTrue(worked); XCTAssertEqual(model.step, .plate); XCTAssertNil(model.draft)
        XCTAssertEqual(saved?.record, Self.golf); XCTAssertEqual(saved?.date(.insurance), at(2027, 3, 1), "dates added before the car stay")
        XCTAssertEqual(saved?.date(.permit), at(2027, 4, 1)); XCTAssertEqual(saved?.bills.map(\.kind), [.dartford])
    }

    func testDatesChangedWhileAddingACarAreKept() async {
        await model.set(.insurance, to: at(2027, 3, 1)); await model.set(.permit, to: at(2027, 4, 1))
        await model.find("ab12 cde"); model.confirm()
        model.editDraft { $0.ownDates["insurance"] = nil }
        await model.set(.permit, to: at(2027, 5, 1)); await model.set(.mot, to: at(2027, 6, 1))      // on My car, meanwhile
        let isSaved = await model.saveDraft()
        XCTAssertTrue(isSaved); XCTAssertEqual(saved?.ownDates, ["permit": at(2027, 5, 1), "mot": at(2027, 6, 1)], "and the one taken away stays away")
    }

    func testFailuresKeepNothingAndSayWhy() async {
        await model.find("nonsense")
        XCTAssertEqual(lookup.asked, []); XCTAssertNotNil(model.error)
        for e in [PlateLookupError.off, .offline, PlateLookupError(message: "DVLA has no vehicle with that number plate.")] {
            lookup.result = .failure(e)
            await model.find("AB12CDE")
            XCTAssertEqual(model.error, e.message); XCTAssertNil(model.car.record); XCTAssertFalse(model.isLooking)
        }
        lookup.result = .success(Self.golf); saves = false
        await add("AB12CDE")
        XCTAssertNil(model.car.record); XCTAssertNotNil(model.error); XCTAssertFalse(model.isLooking)
    }

    func testAsksDVLAAgainOnceADayAndARenewalMovesTheReminders() async {
        await add("AB12CDE"); await model.refresh()
        XCTAssertEqual(lookup.asked.count, 1)
        clock = at(2027, 2, 10)
        lookup.result = .failure(PlateLookupError.offline)
        await model.refresh()
        XCTAssertNotNil(model.car.record); XCTAssertNil(model.error); XCTAssertTrue(model.needsAttention)
        lookup.result = .success(Self.record(expiry: "2028-02-14"))
        await model.refresh()
        XCTAssertFalse(model.needsAttention)
        XCTAssertFalse(alerts.set.contains { $0.date < at(2027, 3, 1) })
    }

    func testStatusesThatMatterMoreThanTheDate() {
        let now = clock
        func car(_ r: PlateRecord) -> MyCar { MyCar(record: r) }
        XCTAssertEqual(car(Self.record(tax: "Untaxed")).line(.tax, now: now), "Not taxed"); XCTAssertTrue(car(Self.record(tax: "Untaxed")).isUrgent(.tax, now: now))
        XCTAssertEqual(car(Self.record(tax: "SORN", due: nil)).line(.tax, now: now), "Off the road (SORN)"); XCTAssertFalse(car(Self.record(tax: "SORN", due: nil)).isUrgent(.tax, now: now))
        XCTAssertEqual(car(Self.record(mot: "Not valid", expiry: "2026-12-01")).line(.mot, now: now), "No valid MOT")
        XCTAssertEqual(car(Self.record(mot: "No details held by DVLA", expiry: nil)).line(.mot, now: now), "No date on record")
    }

    func testACarOver40MayNotNeedAnMOT() {
        func car(_ year: Int?, _ firstUsed: String? = nil, mot: String? = "Not valid", expiry: String? = "2020-05-01") -> MyCar {
            var r = Self.record(mot: mot, expiry: expiry)
            r.year = year; r.firstUsed = firstUsed
            return MyCar(record: r)
        }
        for old in [car(1985), car(1986, "1986-12-28"), car(nil, "1986-11"), car(1970, "2010-06-01"), car(1985, mot: "Valid")] {
            XCTAssertEqual(old.line(.mot, now: clock), "May not need one: it’s over 40 years old"); XCTAssertFalse(old.isUrgent(.mot, now: clock)); XCTAssertFalse(old.needsAttention(now: clock))
        }
        // Not surely over 40 yet.
        for newer in [car(1986), car(1986, "1986-12-30"), car(nil, "1986-12"), car(nil)] {
            XCTAssertEqual(newer.line(.mot, now: clock), "No valid MOT"); XCTAssertTrue(newer.isUrgent(.mot, now: clock))
        }
        let tested = car(1985, mot: "Valid", expiry: "2027-01-10")      // its owner has it tested anyway
        XCTAssertEqual(tested.line(.mot, now: clock), "Runs out Sun 10 Jan"); XCTAssertTrue(tested.isUrgent(.mot, now: clock))
    }

    /// Driven on Tuesday 29 December. The deadlines are the official ones.
    func testLastDaysToPay() {
        func last(_ kind: Bill.Kind) -> [Date] { Bill(kind: kind, day: clock).lastDays }
        for kind in [Bill.Kind.congestion, .ulez, .tunnels] { XCTAssertEqual(last(kind), [at(2027, 1, 1, 0)]) }
        for kind in [Bill.Kind.dartford, .heathrow, .gatwick] { XCTAssertEqual(last(kind), [at(2026, 12, 30, 0)]) }
        XCTAssertEqual(last(.ticket), [at(2027, 1, 11, 0), at(2027, 1, 25, 0)])     // days 14 and 28, counting the first
        let ticket = Bill(kind: .ticket, day: clock), charge = Bill(kind: .congestion, day: clock)
        XCTAssertEqual(ticket.line(now: at(2027, 1, 11, 23)), "Half price until today")
        XCTAssertEqual(ticket.line(now: at(2027, 1, 12, 0)), "Full price until Mon 25 Jan")
        XCTAssertEqual(ticket.line(now: at(2027, 1, 26)), "Past 28 days, so it may go up by half")
        XCTAssertEqual(charge.line(now: clock), "Pay by midnight Fri 1 Jan")
        XCTAssertNil(charge.nextDay(now: at(2027, 1, 2)))
    }

    func testChargeRemindersUntilPaid() async {
        await model.add(.congestion)
        XCTAssertTrue(model.needsAttention)
        XCTAssertEqual(alerts.set.map(\.date), [at(2026, 12, 31, 18), at(2027, 1, 1, 18)])
        XCTAssertEqual(alerts.set[1].title, "Congestion Charge: pay by midnight today")
        await model.move(model.car.bills[0], to: at(2026, 12, 28))
        XCTAssertEqual(alerts.set.last?.date, at(2026, 12, 31, 18))
        await model.done(model.car.bills[0])
        XCTAssertEqual(alerts.set, []); XCTAssertNil(saved); XCTAssertFalse(model.needsAttention)
    }

    func testRemovingTheCarKeepsWhatIsOwed() async {
        await add("AB12CDE"); await model.add(.dartford); await model.set(.insurance, to: at(2027, 3, 1))
        await model.removeCar()
        XCTAssertNil(model.car.record); XCTAssertNil(model.car.date(.insurance)); XCTAssertEqual(model.car.bills.map(\.kind), [.dartford])
    }

    func testOwnDatesWithoutAPlateAndRefusedAlerts() async {
        alerts.allowed = false
        await model.set(.mot, to: at(2027, 3, 1))
        XCTAssertEqual(model.car.date(.mot), at(2027, 3, 1)); XCTAssertTrue(model.alertsDenied)
        for kind in Bill.Kind.allCases { await model.add(kind); await model.add(kind) }
        XCTAssertLessThanOrEqual(alerts.set.count, 24)
    }

    func testWithoutTheTaxServiceTheTaxDateIsTheDrivers() async {
        lookup.result = .success(Self.record(tax: nil, due: nil))
        await add("AB12CDE")
        XCTAssertTrue(model.car.isEditable(.tax)); XCTAssertFalse(model.car.isEditable(.mot))
        await model.set(.tax, to: at(2027, 5, 1))
        XCTAssertEqual(model.car.line(.tax, now: clock), "Due 1 May 2027")
        clock = at(2026, 12, 31)
        lookup.result = .success(Self.golf)
        await model.refresh()
        XCTAssertEqual(model.car.line(.tax, now: clock), "Due 1 Aug 2027"); XCTAssertFalse(model.car.isEditable(.tax))
    }

    func testNamesAndColours() {
        func name(_ make: String?, _ model: String?) -> String? {
            PlateRecord(registration: "A1", make: make, model: model, colour: nil, year: nil, taxStatus: nil, taxDue: nil, motStatus: nil, motExpiry: nil).name
        }
        XCTAssertEqual(name("BMW", "320D SPORT"), "BMW 320D Sport"); XCTAssertEqual(name("FORD", nil), "Ford"); XCTAssertNil(name(nil, nil))
        XCTAssertEqual(CarPaint.colour("BLUE"), CarPaint.colour("Blue")); XCTAssertNotEqual(CarPaint.colour("Blue"), CarPaint.colour(nil))
    }

    func testBodies() {
        for (make, model, body) in [("KIA", "SPORTAGE 2 CRDI ISG", CarBody.suv), ("FORD", "FIESTA ZETEC", .hatchback), ("BMW", "320D M SPORT", .saloon), ("BMW", "320D TOURING", .estate), ("BMW", "118I", .hatchback),
                                    ("MERCEDES-BENZ", "C 220 AMG LINE", .saloon), ("MERCEDES-BENZ", "A 180", .hatchback), ("FORD", "TRANSIT CUSTOM", .van), ("FIAT", "500 LOUNGE", .small), ("MINI", "COUNTRYMAN", .suv),
                                    ("MAZDA", "MX-5", .sports), ("TESLA", "MODEL Y", .suv), ("TESLA", "MODEL 3", .saloon), ("LAND ROVER", "RANGE ROVER EVOQUE", .suv), ("PEUGEOT", "SOMETHING NEW", .hatchback)] {
            XCTAssertEqual(CarBody(PlateRecord(registration: "A1", make: make, model: model, colour: nil, year: nil, taxStatus: nil, taxDue: nil, motStatus: nil, motExpiry: nil)), body, model)
        }
    }

    func testPhotos() {
        func photo(_ make: String, _ model: String, _ year: Int?, _ colour: String?) -> String? {
            CarPhoto.of(PlateRecord(registration: "A1", make: make, model: model, colour: colour, year: year, taxStatus: nil, taxDue: nil, motStatus: nil, motExpiry: nil))?.file
        }
        XCTAssertEqual(photo("MAZDA", "3", 2020, "Red"), "mazda-3-2019-red")
        XCTAssertEqual(photo("MAZDA", "MAZDA3 SPORT NAV", 2015, "WHITE"), "mazda-3-2014-white")
        XCTAssertEqual(photo("MAZDA", "3 SE-L", 2020, "MAROON"), "mazda-3-2019-red", "the nearest colour")
        XCTAssertEqual(photo("MAZDA", "3", 2017, "Red"), "mazda-3-2014-red"); XCTAssertEqual(photo("MAZDA", "3", 2017, nil), "mazda-3-2014-silver")
        XCTAssertNil(photo("MAZDA", "323", 2003, "RED")); XCTAssertNil(photo("TESLA", "MODEL 3", 2020, "RED")); XCTAssertNil(photo("MAZDA", "3", nil, "RED")); XCTAssertNil(photo("MAZDA", "3", 1999, "RED"))
        for photo in CarPhoto.all { XCTAssertNotNil(photo.image, photo.file) }
    }

    func testPickingTheShape() async throws {
        func mazda(_ plate: String, _ year: Int) -> PlateRecord { PlateRecord(registration: plate, make: "MAZDA", model: "3", colour: "Red", year: year, taxStatus: nil, taxDue: nil, motStatus: nil, motExpiry: nil) }
        XCTAssertEqual(CarPhoto.choices(for: mazda("A1", 2017)).map(\.file), ["mazda-3-2014-red", "mazda-3-2014-saloon-red"])
        XCTAssertEqual(CarPhoto.choices(for: mazda("A1", 2020)).count, 1, "nothing to ask")
        XCTAssertEqual(CarPhoto.of(mazda("A1", 2017), body: "Saloon")?.file, "mazda-3-2014-saloon-red")
        await add("ab12 cde"); await model.pick(shape: "Saloon")
        XCTAssertEqual(saved?.shape, "Saloon")
        clock = at(2026, 12, 31); await model.refresh(); XCTAssertEqual(model.car.shape, "Saloon", "the same car, looked up again")
        lookup.result = .success(mazda("CD34EFG", 2017)); await add("cd34 efg"); XCTAssertNil(model.car.shape, "another car, so it's asked again")
        XCTAssertNil(try JSONDecoder().decode(MyCar.self, from: Data(#"{"ownDates":{},"bills":[]}"#.utf8)).shape, "a car saved by an older build")
    }

    func testServerAnswers() async throws {
        func ask(_ status: Int, _ body: String) async -> Result<PlateRecord, Error> {
            let look = PlateLookup(send: { request in
                XCTAssertFalse(request.url!.absoluteString.contains("AB12CDE")); XCTAssertEqual(request.httpMethod, "POST")
                return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
            })
            do { return .success(try await look.find("AB12CDE")) } catch { return .failure(error) }
        }
        func problem(_ r: Result<PlateRecord, Error>) -> PlateLookupError? { if case .failure(let e) = r { e as? PlateLookupError } else { nil } }
        let found = try await ask(200, #"{"registration":"AB12CDE","make":"VOLKSWAGEN","model":"GOLF","colour":"BLUE","year":2019,"taxStatus":"Taxed","taxDue":"2027-08-01","motStatus":"Valid","motExpiry":"2027-02-14"}"#).get()
        XCTAssertEqual(found, Self.golf)
        let bare = try await ask(200, #"{"registration":"AB12CDE"}"#).get()
        XCTAssertNil(bare.make)
        let off = await ask(404, #"{"error":"Not found","off":true}"#), page = await ask(200, "<!doctype html>"), none = await ask(404, #"{"error":"No such car"}"#)
        XCTAssertEqual(problem(off), .off); XCTAssertEqual(problem(page), .off); XCTAssertEqual(problem(none)?.message, "No such car")
        // Cloudflare's own error page isn't the lookup being off, and our server's words are kept.
        let down = await ask(503, "<!doctype html>"), said = await ask(502, #"{"error":"DVLA is down"}"#)
        XCTAssertEqual(problem(down), .down); XCTAssertEqual(problem(said)?.message, "DVLA is down")
    }
}

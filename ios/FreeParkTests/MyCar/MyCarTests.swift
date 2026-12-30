import XCTest

@MainActor final class MyCarTests: XCTestCase {
    private final class Lookup: PlateLooking, @unchecked Sendable {
        var result: Result<PlateRecord, Error> = .success(MyCarTests.golf), asked: [String] = []
        func find(_ plate: String) async throws -> PlateRecord { asked.append(plate); return try result.get() }
    }
    private final class Photos: CarPhotoFinding, @unchecked Sendable {
        var result: Result<CarPhoto?, Error> = .success(CarPhoto(jpeg: Data([1]), credit: .init(text: "Photo: Someone", page: URL(string: "https://commons.wikimedia.org")!))), asked = 0
        func photo(of car: PlateRecord) async throws -> CarPhoto? { asked += 1; return try result.get() }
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

    private let lookup = Lookup(), photos = Photos(), alerts = Alerts()
    private var saved: MyCar?, savedPhoto: CarPhoto?, saves = true
    private lazy var clock = at(2026, 12, 29)
    private lazy var model = MyCarModel(saved: nil, store: { [unowned self] in if saves { saved = $0 }; return saves }, storePhoto: { [unowned self] in savedPhoto = $0 },
                                              lookup: lookup, photos: photos, alerts: alerts, clock: { [unowned self] in clock })

    func testPlates() {
        XCTAssertEqual(Plate.tidy(" ab12 cde"), "AB12CDE"); XCTAssertEqual(Plate.tidy("A1"), "A1")
        for bad in ["", "HELLO", "12345", "AB12 CDEF", "AB12<E"] { XCTAssertNil(Plate.tidy(bad), bad) }
        XCTAssertEqual(Plate.spaced("AB12CDE"), "AB12 CDE"); XCTAssertEqual(Plate.spaced("A1"), "A1")
    }

    func testAddingACar() async {
        await model.find("ab12 cde")
        XCTAssertEqual(lookup.asked, ["AB12CDE"]); XCTAssertEqual(saved?.record, Self.golf); XCTAssertFalse(model.isLooking)
        XCTAssertEqual(model.car.line(.mot, now: clock), "Runs out 14 Feb 2027"); XCTAssertEqual(model.car.line(.tax, now: clock), "Due 1 Aug 2027")
        XCTAssertFalse(model.needsAttention)
        XCTAssertEqual(alerts.set.map(\.date), [at(2027, 1, 15, 9), at(2027, 2, 7, 9), at(2027, 2, 13, 9), at(2027, 7, 2, 9), at(2027, 7, 25, 9), at(2027, 7, 31, 9)])
        XCTAssertEqual(alerts.set[2].title, "MOT: runs out tomorrow")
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
        await model.find("AB12CDE")
        XCTAssertNil(model.car.record); XCTAssertNotNil(model.error); XCTAssertFalse(model.isLooking)
    }

    func testAsksDVLAAgainOnceADayAndARenewalMovesTheReminders() async {
        await model.find("AB12CDE"); await model.refresh()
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
        await model.find("AB12CDE"); await model.add(.dartford); await model.set(.insurance, to: at(2027, 3, 1))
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
        await model.find("AB12CDE")
        XCTAssertTrue(model.car.isEditable(.tax)); XCTAssertFalse(model.car.isEditable(.mot))
        await model.set(.tax, to: at(2027, 5, 1))
        XCTAssertEqual(model.car.line(.tax, now: clock), "Due 1 May 2027")
        clock = at(2026, 12, 31)
        lookup.result = .success(Self.golf)
        await model.refresh()
        XCTAssertEqual(model.car.line(.tax, now: clock), "Due 1 Aug 2027"); XCTAssertFalse(model.car.isEditable(.tax))
    }

    func testPhoto() async {
        photos.result = .failure(URLError(.timedOut))
        await model.find("AB12CDE")
        XCTAssertNil(model.photo); XCTAssertNil(model.error)
        photos.result = .success(CarPhoto(jpeg: Data([1]), credit: .init(text: "Photo: Someone", page: URL(string: "https://commons.wikimedia.org")!)))
        await model.refresh()
        XCTAssertNotNil(savedPhoto?.credit)
        let own = CarPhoto(own: UIGraphicsImageRenderer(size: CGSize(width: 2000, height: 1000)).jpegData(withCompressionQuality: 0.5) { $0.fill(CGRect(x: 0, y: 0, width: 2000, height: 1000)) })
        model.use(own); await model.refresh()
        XCTAssertNil(savedPhoto!.credit); XCTAssertEqual(photos.asked, 2); XCTAssertLessThanOrEqual(model.image!.size.width * model.image!.scale, 1200)
        await model.removeCar()
        XCTAssertNil(savedPhoto); XCTAssertNil(model.image)
        photos.result = .success(nil)
        await model.find("AB12CDE"); await model.refresh()
        XCTAssertEqual(photos.asked, 3)      // none to be had: not asked again and again
    }

    func testChoosingAPhoto() {
        for (model, name) in ["GOLF GTD TDI S-A": "GOLF", "A 180 AMG LINE": "A 180", "MODEL 3 LONG RANGE": "MODEL 3", "3 SERIES": "3 SERIES", "320D M SPORT": "320D", "500 LOUNGE": "500", "KA": "KA"] {
            XCTAssertEqual(CommonsPhotos.modelName(model), name)
        }
        XCTAssertNil(CommonsPhotos.modelName(nil))
        func best(_ titles: [String]) -> String? { CommonsPhotos.best(titles, make: "FORD", model: "FIESTA", year: 2015) }
        XCTAssertEqual(best(["File:Ford Fiesta.jpg", "File:2016 Ford Fiesta Front.jpg", "File:2015 Ford Fiesta Zetec Rear.jpg", "File:2015 Ford Fiesta Zetec 1.2 Front.jpg"]), "File:2015 Ford Fiesta Zetec 1.2 Front.jpg")
        XCTAssertEqual(best(["File:1998 Ford Fiesta front.jpg", "File:Ford Fiesta front.jpg"]), "File:Ford Fiesta front.jpg")
        XCTAssertNil(best(["File:1998 Ford Fiesta front.jpg", "File:2015 Ford Focus Front.jpg", "File:Opel Corsa.jpg"]))
        XCTAssertEqual(PlateRecord(registration: "A1", make: "BMW", model: "320D SPORT", colour: nil, year: nil, taxStatus: nil, taxDue: nil, motStatus: nil, motExpiry: nil).name, "BMW 320D Sport")
    }

    func testWikimediaNeverSeesThePlate() async throws {
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).jpegData(withCompressionQuality: 0.5) { $0.fill(CGRect(x: 0, y: 0, width: 4, height: 4)) }
        func finder(_ body: String) -> CommonsPhotos {
            CommonsPhotos(send: { request in
                XCTAssertFalse(request.url!.absoluteString.contains("AB12"))
                let isSearch = request.url!.path().contains("api.php")
                return (isSearch ? Data(body.utf8) : picture, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            })
        }
        let found = try await finder(#"{"query":{"pages":{"7":{"title":"File:2019 Volkswagen Golf Front.jpg","index":1,"imageinfo":[{"thumburl":"https://upload.wikimedia.org/g.jpg","descriptionurl":"https://commons.wikimedia.org/wiki/g","extmetadata":{"Artist":{"value":"<a href=\"x\">Jo &amp; Co</a>"},"LicenseShortName":{"value":"CC BY-SA 4.0"}}}]}}}}"#).photo(of: Self.golf)
        XCTAssertEqual(found?.credit?.text, "Photo: Jo & Co, CC BY-SA 4.0"); XCTAssertEqual(found?.jpeg, picture)
        let none = try await finder(#"{"batchcomplete":""}"#).photo(of: Self.golf)
        XCTAssertNil(none)
        do { _ = try await finder(#"{"error":{"code":"cirrussearch-too-busy-error"}}"#).photo(of: Self.golf); XCTFail("should try again later") } catch {}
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
    }
}

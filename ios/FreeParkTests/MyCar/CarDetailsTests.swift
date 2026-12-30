import XCTest

/// Recalls, the last MOT and the ULEZ estimate, and what happens when the server doesn't send them.
@MainActor final class CarDetailsTests: XCTestCase {
    private final class Lookup: PlateLooking, @unchecked Sendable {
        var result: Result<PlateRecord, Error>, asked = 0
        init(_ record: PlateRecord) { result = .success(record) }
        func find(_ plate: String) async throws -> PlateRecord { asked += 1; return try result.get() }
    }
    private final class Alerts: ParkedAlerting {
        func allow() async -> Bool { true }
        func isDenied() async -> Bool { false }
        func set(_ a: [ParkedAlert]) async {}
    }
    private static let old = #"{"registration":"AB12CDE","make":"FORD","model":"FIESTA","colour":"BLUE","year":2015,"motStatus":"Valid","motExpiry":"2027-12-14"}"#
    private static let new = #"""
        {"registration":"AB12CDE","make":"FORD","year":2015,"motStatus":"Valid","motExpiry":"2027-12-14","fuel":"Petrol","engineSize":1242,"firstUsed":"2015-03-14",
         "co2":120,"euro":"EURO 6 AD","recall":true,"lastTest":{"date":"2026-02-14","passed":true,"mileage":48211,"mileageUnit":"mi","advisories":["Tyre worn close to legal limit (5.2.3 (e))"]}}
        """#
    private func record(_ json: String) throws -> PlateRecord { try JSONDecoder().decode(PlateRecord.self, from: Data(json.utf8)) }
    private func at(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 12) -> Date { ParkedText.london.date(from: DateComponents(year: y, month: mo, day: d, hour: h))! }

    // MARK: Reading answers

    func testNewAnswer() throws {
        let r = try record(Self.new)
        XCTAssertEqual(r.facts, CarFacts(fuel: "Petrol", engineSize: 1242, firstUsed: "2015-03-14", co2: 120, euro: "EURO 6 AD", made: 2015))
        XCTAssertEqual(r.recall, true)
        XCTAssertEqual(r.lastTest, MOTTest(date: "2026-02-14", passed: true, mileage: 48211, mileageUnit: "mi", advisories: ["Tyre worn close to legal limit (5.2.3 (e))"]))
        XCTAssertEqual(r.lastTest?.day, "14 Feb 2026"); XCTAssertEqual(r.lastTest?.mileageText, "48,211 miles")
        XCTAssertEqual(try JSONDecoder().decode(PlateRecord.self, from: JSONEncoder().encode(r)), r)
    }

    func testTodaysAnswerHasNoDetails() throws {
        let r = try record(Self.old)
        XCTAssertEqual(r.name, "Ford Fiesta"); XCTAssertEqual(r.year, 2015); XCTAssertEqual(r.motExpiry, "2027-12-14")
        XCTAssertEqual(r.facts, CarFacts(made: 2015)); XCTAssertNil(r.recall); XCTAssertNil(r.lastTest)
        XCTAssertNil(ULEZ(r.facts, now: at(2026, 12, 30)))
    }

    func testOddFieldsAreLeftOutNotFatal() throws {
        let r = try record(#"{"registration":"AB12CDE","make":"FORD","fuel":7,"engineSize":"1.2","firstUsed":null,"co2":120,"euro":[],"recall":"Unknown","lastTest":{"date":"2026-02-14"}}"#)
        XCTAssertEqual(r.make, "FORD"); XCTAssertEqual(r.facts, CarFacts(co2: 120)); XCTAssertNil(r.recall); XCTAssertNil(r.lastTest)
        let test = try record(#"{"registration":"AB12CDE","lastTest":{"date":"2026-02-14","passed":false,"mileage":"lots","advisories":"none"}}"#).lastTest
        XCTAssertEqual(test, MOTTest(date: "2026-02-14", passed: false)); XCTAssertNil(test?.mileageText)
        XCTAssertEqual(MOTTest(date: "2026-02-14", passed: true, mileage: 90000, mileageUnit: "km").mileageText, "90,000 km")
        XCTAssertNil(MOTTest(date: "2026-02-14", passed: true, mileage: 90000).mileageText)
        XCTAssertThrowsError(try record(#"{"make":"FORD"}"#))
    }

    func testCarSavedBeforeTheUpdate() throws {
        let car = try JSONDecoder().decode(MyCar.self, from: Data(#"{"record":\#(Self.old),"checked":820000000,"ownDates":{"insurance":830000000},"bills":[]}"#.utf8))
        XCTAssertEqual(car.record, try record(Self.old)); XCTAssertNotNil(car.date(.insurance)); XCTAssertNil(car.hasAskedForDetails)
    }

    // MARK: Recalls

    func testOnlyARecallThatIsYesNeedsAttention() throws {
        let now = at(2026, 12, 30)
        var r = try record(Self.old)
        for (recall, needs) in [(nil, false), (false, false), (true, true)] as [(Bool?, Bool)] {
            r.recall = recall
            XCTAssertEqual(MyCar(record: r).needsAttention(now: now), needs)
        }
    }

    func testARecallStandsUntilDVSASaysOtherwise() throws {
        let known = try record(Self.new), silent = try record(Self.old)
        XCTAssertEqual(silent.keeping(known).recall, true); XCTAssertEqual(silent.keeping(known).lastTest, known.lastTest)
        XCTAssertEqual(silent.keeping(nil), silent)
        var partly = silent      // DVSA has a newer test, but its recall service was down
        partly.lastTest = MOTTest(date: "2026-12-01", passed: true)
        XCTAssertEqual(partly.keeping(known).recall, true); XCTAssertEqual(partly.keeping(known).lastTest?.date, "2026-12-01")
        var fixed = known
        fixed.recall = false
        XCTAssertEqual(fixed.keeping(known).recall, false)
        XCTAssertNil(silent.keeping(fixed).recall)      // an old "none" isn't repeated as today's
        let other = try record(#"{"registration":"CD34EFG"}"#)
        XCTAssertNil(other.keeping(known).recall)
    }

    func testWhatAServiceThatIsDownKnewStands() throws {
        var known = try record(Self.new)
        known.model = "FIESTA"; known.taxStatus = "Taxed"; known.taxDue = "2027-08-01"
        var dvsa = try record(Self.new)      // DVLA is down, and DVSA's recall service isn't
        dvsa.model = "FIESTA"; dvsa.co2 = nil; dvsa.euro = nil; dvsa.recall = false; dvsa.motExpiry = "2028-02-14"
        let withoutDVLA = dvsa.keeping(known)
        XCTAssertEqual(withoutDVLA.taxStatus, "Taxed"); XCTAssertEqual(withoutDVLA.taxDue, "2027-08-01"); XCTAssertEqual(withoutDVLA.co2, 120); XCTAssertEqual(withoutDVLA.euro, "EURO 6 AD")
        XCTAssertEqual(withoutDVLA.recall, false); XCTAssertEqual(withoutDVLA.motExpiry, "2028-02-14")

        // DVSA is down, and DVLA hasn't heard of the last MOT.
        let dvla = try record(#"{"registration":"AB12CDE","make":"FORD","year":2015,"taxStatus":"SORN","motStatus":"Not valid","motExpiry":"2026-12-14","firstUsed":"2015-03"}"#)
        let withoutDVSA = dvla.keeping(known)
        XCTAssertEqual(withoutDVSA.model, "FIESTA"); XCTAssertEqual(withoutDVSA.fuel, "Petrol"); XCTAssertEqual(withoutDVSA.engineSize, 1242); XCTAssertEqual(withoutDVSA.firstUsed, "2015-03-14")
        XCTAssertEqual(withoutDVSA.motStatus, "Valid"); XCTAssertEqual(withoutDVSA.motExpiry, "2027-12-14")
        XCTAssertEqual(withoutDVSA.taxStatus, "SORN"); XCTAssertNil(withoutDVSA.taxDue, "DVLA answered, so the old date is gone")
        var renewed = dvla
        renewed.motStatus = "Valid"; renewed.motExpiry = "2028-12-14"
        XCTAssertEqual(renewed.keeping(known).motExpiry, "2028-12-14")

        let other = try record(#"{"registration":"CD34EFG"}"#)
        XCTAssertEqual(other.keeping(known), other)
    }

    // MARK: Asking again

    func testASavedCarIsAskedAboutOnceMore() async throws {
        var clock = at(2026, 12, 30), saved: MyCar?
        let lookup = Lookup(try record(Self.old)), before = MyCar(record: try record(Self.old), checked: at(2026, 12, 30, 11))
        let model = MyCarModel(saved: before, store: { saved = $0; return true }, lookup: lookup, alerts: Alerts(), clock: { clock })
        lookup.result = .failure(PlateLookupError.offline)
        await model.refresh()
        XCTAssertEqual(lookup.asked, 1); XCTAssertNotNil(model.car.record); XCTAssertNil(model.error)
        lookup.result = .success(try record(Self.old))      // back online, but the server still has no details
        await model.refresh(); await model.refresh(); await model.refresh()
        XCTAssertEqual(lookup.asked, 2)
        // Nor after the app is opened again.
        let reopened = MyCarModel(saved: saved, store: { saved = $0; return true }, lookup: lookup, alerts: Alerts(), clock: { clock })
        await reopened.refresh()
        XCTAssertEqual(lookup.asked, 2)
        clock = at(2026, 12, 31)
        lookup.result = .success(try record(Self.new))
        await reopened.refresh(); await reopened.refresh()
        XCTAssertEqual(lookup.asked, 3); XCTAssertTrue(reopened.needsAttention)
    }

    func testANewCarIsNotAskedAboutTwice() async throws {
        let lookup = Lookup(try record(Self.old)), now = at(2026, 12, 30)
        let model = MyCarModel(saved: nil, store: { _ in true }, lookup: lookup, alerts: Alerts(), clock: { now })
        await model.find("AB12CDE"); model.confirm()
        let isSaved = await model.saveDraft()
        XCTAssertTrue(isSaved); XCTAssertNotNil(model.car.record)
        await model.refresh()
        XCTAssertEqual(lookup.asked, 1)
    }

    /// Typing the same plate in again, on a day DVSA's recall service is down.
    func testAddingTheSameCarAgainKeepsItsRecall() async throws {
        let now = at(2026, 12, 30), known = try record(Self.new)
        let model = MyCarModel(saved: MyCar(record: known, checked: now, hasAskedForDetails: true), store: { _ in true },
                               lookup: Lookup(try record(Self.old)), alerts: Alerts(), clock: { now })
        await model.find(known.registration)
        XCTAssertEqual(model.draft?.record?.recall, true); XCTAssertEqual(model.draft?.record?.lastTest, known.lastTest)
        model.confirm()
        let isSaved = await model.saveDraft()
        XCTAssertTrue(isSaved); XCTAssertEqual(model.car.record?.recall, true); XCTAssertTrue(model.needsAttention)
    }

    // MARK: ULEZ

    private func ulez(_ fuel: String?, _ firstUsed: String? = nil, euro: String? = nil, made: Int? = nil) -> ULEZ.Answer? {
        ULEZ(CarFacts(fuel: fuel, firstUsed: firstUsed, euro: euro, made: made), now: at(2026, 12, 30))?.answer
    }

    func testULEZByFirstUse() {
        XCTAssertEqual(ulez("Petrol", "2000-12-31"), .charge); XCTAssertEqual(ulez("Petrol", "2001-01-01"), .check)
        XCTAssertEqual(ulez("PETROL", "2005-12"), .check); XCTAssertEqual(ulez("PETROL", "2006-01"), .noCharge)
        for diesel in ["Diesel", "DIESEL", "HEAVY OIL", "Electric Diesel"] {
            XCTAssertEqual(ulez(diesel, "2012-12-31"), .charge, diesel); XCTAssertEqual(ulez(diesel, "2013-01-01"), .check, diesel)
            XCTAssertEqual(ulez(diesel, "2015-10-01"), .check, diesel)      // fine for a car, but it could be a van
            XCTAssertEqual(ulez(diesel, "2016-09-30"), .check, diesel); XCTAssertEqual(ulez(diesel, "2016-10-01"), .noCharge, diesel)
        }
    }

    func testULEZPrefersTheEuroStandard() {
        XCTAssertEqual(ulez("Diesel", "2014-06-01", euro: "EURO 6 AD"), .noCharge); XCTAssertEqual(ulez("HEAVY OIL", "2017-01-01", euro: "Euro 5"), .charge)
        XCTAssertEqual(ulez("Petrol", "2003-01-01", euro: "Euro 4"), .noCharge); XCTAssertEqual(ulez("Petrol", "2007-01-01", euro: "EURO 2"), .charge)
        XCTAssertEqual(ulez("Petrol", "2003-01-01", euro: "Euro 3"), .check)      // some are clean enough
        XCTAssertEqual(ulez("Petrol", "2010-01-01", euro: "Not known"), .noCharge)      // unreadable, so the date
        XCTAssertEqual(ulez(nil, euro: "Euro 6"), .noCharge); XCTAssertEqual(ulez(nil, euro: "Euro 5"), .check)
    }

    func testULEZFuelsThatCouldBeEither() {
        for fuel in ["Hybrid Electric (Clean)", "HYBRID ELECTRIC", "Gas", "GAS BI-FUEL", "Gas Diesel", "LPG", "CNG", "LNG"] {
            XCTAssertEqual(ulez(fuel, "2010-01-01"), .check, fuel); XCTAssertEqual(ulez(fuel, "2020-01-01"), .noCharge, fuel)
            XCTAssertEqual(ulez(fuel, euro: "Euro 5"), .check, fuel); XCTAssertEqual(ulez(fuel, euro: "Euro 6"), .noCharge, fuel)
        }
        for fuel in ["Electric", "ELECTRICITY", "Fuel cells"] { XCTAssertEqual(ulez(fuel), .noCharge, fuel) }
        for fuel in ["Steam", "Other", "MOONLIGHT", ""] { XCTAssertEqual(ulez(fuel, "2020-01-01"), .check, fuel) }
    }

    func testULEZAgeAndImports() {
        XCTAssertEqual(ulez("Petrol", "1972-12-31"), .noCharge); XCTAssertEqual(ulez("Petrol", "1973-01-01"), .check)      // may be taxed as historic
        XCTAssertEqual(ulez("Petrol", "1986-06-01"), .check); XCTAssertEqual(ulez("Petrol", "1987-06-01"), .charge)
        XCTAssertEqual(ulez("Diesel", "2018-01-01", made: 2010), .check); XCTAssertEqual(ulez("Diesel", "2018-01-01", made: 2017), .noCharge)
        XCTAssertEqual(ulez("Petrol", "sometime"), .check); XCTAssertNil(ulez(nil))
    }

    func testULEZWording() {
        let now = at(2026, 12, 30)
        func headline(_ fuel: String, _ first: String) -> String? { ULEZ(CarFacts(fuel: fuel, firstUsed: first), now: now)?.headline }
        XCTAssertEqual(headline("Petrol", "2015-01-01"), "Probably no charge")
        XCTAssertEqual(headline("Diesel", "2010-01-01"), "Probably £12.50 a day")
        XCTAssertEqual(headline("Diesel", "2014-01-01"), "Check with TfL")
    }
}

import CoreLocation
import XCTest

@MainActor final class TodayModelTests: XCTestCase {
    private final class Data: ParkingDataProviding, @unchecked Sendable {
        var fails = false, isEmpty = false, delay: Duration = .zero, asked = 0
        func loadZones() async throws -> [ZoneFeature] { [] }
        func loadCongestionZone() async throws -> [[[CLLocationCoordinate2D]]] { [] }
        func streets(in box: GeoBox) async throws -> [StreetFeature] {
            asked += 1
            try? await Task.sleep(for: delay)
            if fails { throw URLError(.notConnectedToInternet) }
            if isEmpty { return [] }
            let a = CLLocationCoordinate2D(latitude: (box.south + box.north) / 2, longitude: (box.west + box.east) / 2)
            // hf:E is paid every day from 8:30am to 11pm.
            return [StreetFeature(id: "hf:1", borough: "hf", name: "A", zone: "E", ruleKey: "hf:E", isRedRoute: false, roadClass: 4, lines: [[a, a.moved(50, towards: 90)]], box: box)]
        }
    }
    private let hampstead = CLLocationCoordinate2D(latitude: 51.5553, longitude: -0.1748), soho = CLLocationCoordinate2D(latitude: 51.5152, longitude: -0.1322)
    private let data = Data()
    private lazy var app = AppModel(rules: RulesEngine(), data: data)
    /// Friday 1 January 2027, 2:42pm: a bank holiday.
    private var clock = TodayModelTests.at(1, 14, 42)
    private lazy var today = TodayModel(app: app, clock: { [unowned self] in clock }, isLondon: { $0.longitude > -0.39 })
    private static func at(_ d: Int, _ h: Int, _ m: Int) -> Date { ParkedText.london.date(from: DateComponents(year: 2027, month: 1, day: d, hour: h, minute: m))! }

    override func setUp() async throws { app.tick(clock) }

    private var title: String? { if case let .day(day) = today.area { day.words(at: today.pick.all).title } else { nil } }

    func testItSaysWhatItsLikeWhereTheMapStopped() async {
        clock = Self.at(4, 14, 42); app.tick(clock)     // an ordinary Monday
        await today.look(at: hampstead, width: 0.01)
        XCTAssertEqual(today.place, "Hampstead")
        XCTAssertEqual(title, "Pay to park")
        XCTAssertFalse(today.isInCharge)
        await today.look(at: soho, width: 0.01)
        XCTAssertEqual(today.place, "Soho")
        XCTAssertTrue(today.isInCharge)
        await today.look(at: soho.moved(60, towards: 0), width: 0.01)
        XCTAssertEqual(data.asked, 2, "a nudge asks for nothing")
        await today.look(at: soho, width: 0.3)
        XCTAssertEqual(today.area, .tooWide)
    }

    func testTheNewestPlaceWins() async {
        data.delay = .milliseconds(300)
        async let slow: () = today.look(at: hampstead, width: 0.01)
        try? await Task.sleep(for: .milliseconds(50))
        data.delay = .zero
        await today.look(at: soho, width: 0.01)
        await slow
        XCTAssertEqual(today.place, "Soho")
    }

    func testASlowNetworkIsSaidAndNeverTheLastPlacesAnswer() async {
        await today.look(at: hampstead, width: 0.01)
        data.delay = .milliseconds(1000)
        async let look: () = today.look(at: soho, width: 0.01)
        try? await Task.sleep(for: .milliseconds(850))
        XCTAssertEqual(today.area, .looking)
        XCTAssertEqual(today.place, "Soho")
        await look
        XCTAssertNotNil(title)
    }

    func testPlacesHaveTheNamesPeopleUse() {
        func name(_ lat: Double, _ lng: Double) -> String? { PlaceNames.near(.init(latitude: lat, longitude: lng)) }
        XCTAssertEqual(name(51.5090, -0.1963), "Notting Hill")
        XCTAssertEqual(name(51.5549, -0.1084), "Holloway")
        XCTAssertEqual(name(51.5750, 0.1830), "Romford")
        XCTAssertNil(name(51.4430, -0.2740), "the middle of Richmond Park")
    }

    /// Streets that didn't load aren't "no street parking".
    func testWhatIsntKnownIsSaid() async {
        data.fails = true
        await today.look(at: soho, width: 0.01)
        XCTAssertEqual(today.area, .failed)
        data.fails = false; data.isEmpty = true
        await today.look(at: soho, width: 0.01)
        XCTAssertEqual(today.area, .noStreets(isLondon: true), "asked again at the same place, as it failed")
        await today.look(at: CLLocationCoordinate2D(latitude: 51.656, longitude: -0.396), width: 0.01)
        XCTAssertEqual(today.area, .noStreets(isLondon: false))
    }

    func testDraggingSetsTheMapsTimeAndItsStartIsNow() async {
        await today.look(at: soho, width: 0.01)
        XCTAssertEqual(today.start, 14 * 4 + 2)
        today.slide(to: 34)     // 2:30pm and eight and a half hours
        XCTAssertFalse(app.isNow)
        XCTAssertEqual(app.moment, ParkingMoment(day: 5, minutes: 23 * 60, bankHoliday: "01-01"))
        XCTAssertEqual(title, "Mostly free")
        XCTAssertEqual(today.position, 34)
        today.slide(to: 50)     // past midnight: Saturday, and no bank holiday
        XCTAssertEqual(app.moment, ParkingMoment(day: 6, minutes: 3 * 60))
        XCTAssertEqual(today.day, 0, "still on today’s bar")
        XCTAssertEqual(today.position, 50)
        today.slide(to: 400)
        XCTAssertEqual(today.position, 95)
        today.slide(to: 0)
        XCTAssertTrue(app.isNow)
    }

    /// The old picker's bank holiday tick went with a date and not a weekday. Now it's always the date's.
    func testADayKeepsTheTimeAndHasItsOwnBankHoliday() async {
        XCTAssertEqual(today.days, ["Today", "Sat", "Sun", "Mon", "Tue", "Wed", "Thu"])
        XCTAssertTrue(today.isBankHoliday)
        today.choose(day: 3)
        XCTAssertEqual(app.moment, ParkingMoment(day: 1, minutes: 14 * 60 + 30))
        XCTAssertFalse(today.isBankHoliday)
        XCTAssertEqual(today.start, 3 * 96, "from midnight")
        XCTAssertEqual(today.position, 58)
        today.slide(to: 0)
        XCTAssertEqual(app.moment, ParkingMoment(day: 1, minutes: 0))
        XCTAssertFalse(app.isNow)
        today.choose(day: 0)
        XCTAssertTrue(app.isNow)
        clock = Self.at(30, 12, 0)
        today.tick()
        XCTAssertEqual(today.days[1], "Sun")
    }

    func testThePickIsLetGoOnceItHasPassed() async {
        today.slide(to: 2)
        clock = Self.at(1, 15, 20); today.tick()
        XCTAssertTrue(app.isNow, "3pm has gone")
        today.choose(day: 1)
        clock = Self.at(2, 0, 1); today.tick()
        XCTAssertTrue(app.isNow, "a new day, counted from now")
    }

    func testAnEventDayIsOneDayOnly() async {
        await today.look(at: soho, width: 0.01)
        today.setEventDay(true)
        XCTAssertTrue(today.isEventDay)
        XCTAssertTrue(app.moment.isEventDay)
        today.slide(to: 8)
        XCTAssertTrue(today.isEventDay, "later the same day")
        today.slide(to: 60)
        XCTAssertFalse(today.isEventDay, "the morning after")
        today.setEventDay(true); today.choose(day: 2)
        XCTAssertFalse(today.isEventDay)
    }

    /// From a list for later, or a launch for a picture.
    func testATimeSetElsewhereIsTheNextOne() {
        app.pick(ParkingMoment(day: 1, minutes: 600))
        XCTAssertEqual(today.pick, .init(day: 3, quarter: 40))
        XCTAssertEqual(today.day, 3)
        XCTAssertEqual(today.position, 40)
    }
}

@MainActor final class TileWordsTests: XCTestCase {
    private let now = ParkedText.london.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 14))!
    private func record(mot: String? = nil, recall: Bool? = nil) -> PlateRecord {
        PlateRecord(registration: "AB12CDE", make: "FORD", model: "FIESTA", colour: "BLUE", year: 2015, taxStatus: nil, taxDue: nil, motStatus: "Valid", motExpiry: mot, recall: recall)
    }

    func testMyCarSaysTheNextThing() {
        XCTAssertEqual(TileWords.car(MyCar(), now: now).title, "Add my car")
        func car(_ mot: String) -> TileWords { .car(MyCar(record: record(mot: mot)), now: now) }
        XCTAssertEqual([car("2027-01-14").title, car("2027-01-14").detail], ["14 days", "to your MOT"])
        XCTAssertTrue(car("2027-01-14").isUrgent)
        XCTAssertEqual(car("2027-01-01").title, "1 day")
        XCTAssertEqual([car("2026-12-31").title, car("2026-12-31").detail], ["Today", "MOT ends"])
        XCTAssertEqual(car("2026-12-20").title, "Overdue")
        XCTAssertEqual([car("2027-06-14").title, car("2027-06-14").detail], ["14 Jun", "MOT due"])
        XCTAssertFalse(car("2027-06-14").isUrgent)
        XCTAssertEqual(TileWords.car(MyCar(record: record(recall: true)), now: now).title, "Recall")
        // There can be something to pay before there's a car.
        let bill = TileWords.car(MyCar(bills: [Bill(kind: .congestion, day: now)]), now: now)
        XCTAssertEqual([bill.title, bill.detail], ["To pay", "Congestion Charge"])
        XCTAssertTrue(bill.isUrgent)
    }

    func testPetrolIsTheCheapestCloseByAndNeverAnOldPrice() {
        func station(_ id: String, _ lat: Double, _ pence: Double) -> FuelStation {
            FuelStation(id: id, name: id, brand: nil, address: nil, postcode: nil, borough: nil, latitude: lat, longitude: -0.17, pence: pence, updated: nil)
        }
        let all = [station("near", 51.56, 147.9), station("nearer", 51.556, 149.9), station("far", 51.70, 139.9)]
        func prices(_ isStale: Bool) -> FuelPrices { FuelPrices(kind: .e10, stations: all, typical: 150, fetched: now, isStale: isStale) }
        let c = CLLocationCoordinate2D(latitude: 51.555, longitude: -0.17)
        XCTAssertEqual(TileWords.petrol(prices(false), kind: .e10, near: c).title, "147.9p")
        XCTAssertEqual(TileWords.petrol(prices(true), kind: .e10, near: c).title, "Petrol")
        XCTAssertEqual(TileWords.petrol(prices(false), kind: .diesel, near: c).title, "Diesel")
        XCTAssertEqual(TileWords.petrol(prices(false), kind: .e10, near: .init(latitude: 51.3, longitude: 0.03)).title, "Petrol")
    }

    func testTheChargeIsForTheTimePicked() {
        let rules = RulesEngine()
        let tuesday = TileWords.charge(rules.congestionStatus(for: ParkingMoment(day: 2, minutes: 600)), isHere: false)
        XCTAssertTrue(tuesday.title.hasPrefix("£"), tuesday.title)
        XCTAssertEqual(tuesday.detail, "central London")
        let night = TileWords.charge(rules.congestionStatus(for: ParkingMoment(day: 2, minutes: 1380)), isHere: true)
        XCTAssertEqual(night.title, "No charge")
        XCTAssertTrue(night.detail.hasPrefix("until 7am"), night.detail)
    }
}

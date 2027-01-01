import CoreLocation
import XCTest

/// The same answers as tools/design-check's design-v2.mjs, which was scored on real streets (export-app.mjs writes the file).
@MainActor final class AreaDayTests: XCTestCase {
    private struct Place: Decodable {
        struct Says: Decodable {
            struct Pair<A: Decodable, B: Decodable>: Decodable {
                let a: A, b: B
                init(from decoder: Decoder) throws { var c = try decoder.unkeyedContainer(); a = try c.decode(A.self); b = try c.decode(B.self) }
            }
            let q: Int, head: String, sub: String, blocks: [Pair<String, Int>], ticks: [Pair<Double, String>]
        }
        let place: String, lat: Double, lng: Double, event: Bool, charge: Bool, london: Bool, week: String, says: [Says]
        var at: CLLocationCoordinate2D { .init(latitude: lat, longitude: lng) }
    }
    private static let letters: [Character: AreaAnswer] = ["f": .free, "s": .some, "p": .pay, "r": .permit, "?": .signs]
    private static let places: [Place] = {
        let url = Bundle.freePark.url(forResource: "design-v2", withExtension: "json")!
        return try! JSONDecoder().decode([Place].self, from: Data(contentsOf: url))
    }()

    func testTheWordsAndTheBarAreTheTestedOnes() {
        for place in Self.places where !place.week.isEmpty {
            let week = place.week.map { Self.letters[$0]! }
            for says in place.says {
                // The file's weeks start on Sunday, and the app's days start today.
                let today = says.q / 96, answers = Array(week[(today * 96)...] + week + week).prefix(AreaDay.days * 96)
                let outside = says.sub == "No parking zone we know of"
                let day = AreaDay(answers: Array(answers), weekday: today, isOutsideZones: outside)
                let words = day.words(at: says.q % 96), strip = DayStrip(day, from: says.q % 96)
                XCTAssertEqual(words.title, says.head, place.place)
                XCTAssertEqual(words.detail.lowercased(), says.sub.lowercased(), "\(place.place) at \(says.q)")
                guard !says.blocks.isEmpty else { continue }       // all signs: the design has no bar
                XCTAssertEqual(strip.blocks.map(\.answer), says.blocks.map { Self.letters[Character($0.a)]! }, place.place)
                XCTAssertEqual(strip.blocks.map(\.length), says.blocks.map(\.b), place.place)
                XCTAssertEqual(strip.ticks.map(\.text), says.ticks.map(\.b), "\(place.place) at \(says.q)")
                XCTAssertEqual(strip.ticks.map { Double($0.at) }, says.ticks.map(\.a), place.place)
            }
        }
    }

    /// From the app's own streets, bays and rules, for a fortnight with no bank holidays.
    func testRealPlacesComeOutAsTested() async throws {
        let rules = RulesEngine(), data = ParkingStore(shipped: .inApp)
        let monday = ParkedText.london.date(from: DateComponents(year: 2027, month: 1, day: 11, hour: 10))!
        var off: [String] = []
        for place in Self.places {
            let bays = await data.bays(in: AreaStreets.box(around: place.at, metres: AreaStreets.bayReach))
            let found = try await data.streets(in: AreaStreets.box(around: place.at, metres: AreaStreets.reach))
            let streets = AreaStreets(found, ownRules: BaysByStreet.match(BaysByStreet.rules(bays), to: found), around: place.at)
            guard !place.week.isEmpty else { XCTAssertEqual(streets.metres, 0, place.place); continue }
            XCTAssertGreaterThan(streets.metres, 0, place.place)
            let day = AreaDay(streets, rules: rules, now: monday)
            XCTAssertEqual(day.weekday, 1)
            XCTAssertEqual(day.hasEventDays, place.event, "\(place.place), event days")
            XCTAssertEqual(rules.isInCongestionZone(place.at), place.charge, place.place)
            let week = place.week.map { Self.letters[$0]! }, mine = (0..<672).map { day.answers[($0 + 6 * 96) % 672] }
            let wrong = zip(week, mine).filter { $0 != $1 }.count
            if wrong > 0 { off.append("\(place.place) \(wrong)") }
        }
        XCTAssertEqual(off, [], "quarter hours that differ from the design’s, of 672")
    }

    /// 1 January 2027 is a Friday and a bank holiday. The Monday after is an ordinary one.
    func testABankHolidayIsOnlyThatDay() {
        let rules = RulesEngine(), line = [[CLLocationCoordinate2D(latitude: 51.5, longitude: -0.1), .init(latitude: 51.5, longitude: -0.099)]]
        let key = "bd:BEC", street = StreetFeature(id: "bd:1", borough: "bd", name: "A", zone: "BEC", ruleKey: key, isRedRoute: false, roadClass: 4,
                                                           lines: line, box: GeoBox(west: -0.1, south: 51.5, east: -0.099, north: 51.5))
        let newYear = ParkedText.london.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 11))!
        let day = AreaDay(AreaStreets([street], around: line[0][0]), rules: rules, now: newYear)
        for (ahead, holiday) in [(0, "01-01"), (3, nil), (7, nil)] as [(Int, String?)] {
            let status = rules.statuses(at: ParkingMoment(day: (5 + ahead) % 7, minutes: 660, bankHoliday: holiday))[key]
            XCTAssertEqual(day.answers[ahead * 96 + 44], status == .free ? .free : .pay, "\(ahead) days on")
        }
        XCTAssertNotEqual(day.answers[44], day.answers[7 * 96 + 44], "New Year’s Day isn’t an ordinary Friday")
    }

    func testTimesOverADayAwayNameTheirDay() {
        func day(_ free: Range<Int>) -> AreaDay { AreaDay(answers: (0..<AreaDay.days * 96).map { free.contains($0) ? .free : .pay }, weekday: 5) }
        XCTAssertEqual(day(0..<3 * 96 + 34).words(at: 40).detail, "Until Mon 8:30am")
        XCTAssertEqual(day(0..<3 * 96).words(at: 40).detail, "Until the end of Sun")
        XCTAssertEqual(day(3 * 96..<600).words(at: 40).detail, "Mostly free from Mon")
        XCTAssertEqual(day(0..<96).words(at: 40).detail, "Until midnight")
        XCTAssertEqual(day(0..<0).words(at: 40).detail, "Day and night")
        XCTAssertEqual(day(0..<2000).words(at: 40).detail, "At any time")
        // The last quarter hour that can be picked still has a week ahead of it.
        XCTAssertEqual(day(0..<2000).words(at: 7 * 96 - 1).detail, "At any time")
    }

    /// Dragging asks for the words at every step, and moving the map for a new fortnight.
    func testItsQuickEnoughToDrag() async throws {
        let rules = RulesEngine(), data = ParkingStore(shipped: .inApp), c = CLLocationCoordinate2D(latitude: 51.5471, longitude: -0.0560)
        let bays = await data.bays(in: AreaStreets.box(around: c, metres: 900)), found = try await data.streets(in: AreaStreets.box(around: c, metres: 500))
        let clock = ContinuousClock()
        var streets: AreaStreets!, day: AreaDay!
        let a = clock.measure { streets = AreaStreets(found, ownRules: BaysByStreet.match(BaysByStreet.rules(bays), to: found), around: c) }
        let b = clock.measure { day = AreaDay(streets, rules: rules, now: .now) }
        let w = clock.measure { for q in 0..<96 { _ = day.words(at: q); _ = DayStrip(day, from: q) } }
        let s = clock.measure { for q in 0..<10 { _ = rules.statuses(at: ParkingMoment(day: 1, minutes: q * 60)) } }
        // About 7, 9, 2 and 16 milliseconds when written, so there's plenty of room here for a busy Mac.
        XCTAssertLessThan(a + b, .milliseconds(300))
        XCTAssertLessThan(w, .milliseconds(200))
        XCTAssertLessThan(s, .milliseconds(300))
    }
}

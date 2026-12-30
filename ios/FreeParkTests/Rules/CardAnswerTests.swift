import CoreLocation
import XCTest

// Expected values come from data/parking/rules.json itself, or from running parking-rules.js and congestion.js in Node.

/// Match and event days: often only a few words in a council's note, and a ticket for whoever misses them.
@MainActor final class EventDayTests: XCTestCase {
    private let rules = RulesEngine()

    /// Every rule as the file has it, read here without the app's own decoding.
    private func bundledRules() throws -> [String: [String: Any]] {
        let url = try XCTUnwrap(Bundle.freePark.url(forResource: "rules", withExtension: "json"))
        let file = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        return try XCTUnwrap(file["rules"] as? [String: [String: Any]])
    }
    private func zoneCard(_ key: String, _ moment: ParkingMoment) -> ParkingCard {
        let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
        let zone = ZoneFeature(id: 0, borough: parts[0], zone: parts[1], ruleKey: key, isOutline: false, label: nil, polygons: [],
                               box: GeoBox(west: 0, south: 0, east: 0, north: 0))
        return rules.card(for: .zone(zone), at: moment)
    }

    func testEveryRuleThatMentionsThemCounts() throws {
        var inWordsOnly: Set<String> = []
        for (key, rule) in try bundledRules() {
            let words = ((rule["hours"] as? String ?? "") + " " + (rule["note"] as? String ?? "")).lowercased()
            let isMentioned = words.contains("event") || words.contains("match")
            let isStructured = rule["event"] is [String: Any]
            // Its event days have the same hours: "(event days too)".
            let expected = key != "haringey:TG-walpole" && (isMentioned || isStructured)
            XCTAssertEqual(rules.hasEventDays(ruleKey: key), expected, "\(key): \(words)")
            if isMentioned, !isStructured, expected { inWordsOnly.insert(key) }
        }
        let known = ["E", "F", "G", "H", "J", "L", "N", "Q", "V", "Y"].map { "islington:\($0)" } + ["S", "SNW", "SSE", "SSW", "W"].map { "newham:\($0)" }
            + ["towerhamlets:B4", "brent:PH"]
        XCTAssertTrue(inWordsOnly.isSuperset(of: known), "Missing: \(Set(known).subtracting(inWordsOnly))")
        XCTAssertFalse(rules.hasEventDays(ruleKey: "nowhere:X"))
    }

    func testTheWordsThatCount() {
        for text in ["Emirates Stadium events.", "Event Day Parking Zone.", "weekends on match days only", "extra match-day restrictions"] {
            XCTAssertTrue(BayText.mentionsEventDays(text), text)
        }
        for text in [nil, "", "Mon–Sat 8am–10pm (event days too)", "Romford Stadium", "matched to road junctions"] {
            XCTAssertFalse(BayText.mentionsEventDays(text), text ?? "nil")
        }
    }

    func testTheAnswerItselfSaysSo() throws {
        rules.clock = { ParkedText.london.date(from: DateComponents(year: 2026, month: 7, day: 15, hour: 10))! }     // no bank holiday near
        let line = "Hours can differ on match or event days: check the sign"
        for key in try bundledRules().keys where rules.hasEventDays(ruleKey: key) {
            for moment in [ParkingMoment(day: 2, minutes: 600), ParkingMoment(day: 6, minutes: 900), ParkingMoment(day: 0, minutes: 1380)] {
                XCTAssertTrue(zoneCard(key, moment).headline?.hasSuffix(line) == true, key)
            }
        }
        XCTAssertFalse(zoneCard("haringey:TG-walpole", ParkingMoment(day: 2, minutes: 600)).headline?.contains("event") == true)
        let street = StreetFeature(id: "islington:1", borough: "islington", name: "Drayton Park", zone: "G", ruleKey: "islington:G", isRedRoute: false,
                                   roadClass: 4, lines: [], box: GeoBox(west: 0, south: 0, east: 0, north: 0))
        let card = rules.card(for: .street(street, at: CLLocationCoordinate2D(latitude: 51.55, longitude: -0.1)), at: ParkingMoment(day: 6, minutes: 900))
        XCTAssertEqual(card.headline, "Pay to park from Mon 10am\n" + line)
    }

    /// Node: isControlled('islington:G', 6, 900) → "free", though its weekends are controlled on match days.
    func testATickedEventDayIsNeverAnOrdinaryDay() {
        let ordinary = ParkingMoment(day: 6, minutes: 900), event = ParkingMoment(day: 6, minutes: 900, isEventDay: true)
        XCTAssertEqual(rules.statuses(at: ordinary)["islington:G"], .free)
        let statuses = rules.statuses(at: event)
        for key in ["islington:G", "newham:SSE", "towerhamlets:B4"] { XCTAssertEqual(statuses[key], .unknown, key) }
        let card = zoneCard("islington:G", event)
        XCTAssertEqual(card.status, .unknown)
        XCTAssertEqual(card.headline, "The event-day hours aren’t in the data: check the sign")
        // Where the data has them, they are the answer: these two zones are free on an ordinary Saturday, and controlled
        // from noon on an event one.
        for key in ["hackney:G", "hackney:N"] {
            XCTAssertEqual(rules.statuses(at: ordinary)[key], .free, key)
            XCTAssertEqual(statuses[key], .ctrl, key)
        }
        XCTAssertEqual(zoneCard("enfield:SOUTH EDMONTON CPZ", ParkingMoment(day: 1, minutes: 780, isEventDay: true)).status, .ctrl)
        XCTAssertFalse(zoneCard("enfield:SOUTH EDMONTON CPZ", ParkingMoment(day: 1, minutes: 780, isEventDay: true)).headline?.contains("check the sign") == true)
    }

    func testABoroughsOwnWarningShowsWhereItsZonesDontSay() {
        XCTAssertTrue(zoneCard("brent:W", ParkingMoment(day: 2, minutes: 600)).rows
            .contains(.init(label: "Event days", value: "Zones near Wembley Stadium have extra event-day restrictions.")))
    }

    func testABayNearAStadium() async throws {
        let bays = await BayStore.shared.bays(in: GeoBox(west: -0.100, south: 51.555, east: -0.085, north: 51.565))
        let bay = try XCTUnwrap(bays.first { $0.kind == "shared" && $0.zone == "G" && $0.hours?.contains("Emirates") == true })
        let card = rules.card(for: .bay(bay), at: ParkingMoment(day: 2, minutes: 600))
        XCTAssertTrue(card.headline?.hasSuffix("\nHours can differ on match or event days: check the sign") == true)
        // Hackney's data has no price for a bay, so it's the zone's, and says so.
        XCTAssertTrue(card.headline?.contains("£3.65–£6.75/hour") == true, card.headline ?? "nil")
        XCTAssertTrue(card.rows.contains { $0.label == "Price" && $0.value.contains("zone’s rate") })
    }
}

/// What a card says is coming next: a weekday's name, so it has to know which date that is.
@MainActor final class NextChangeTests: XCTestCase {
    private let rules = RulesEngine()
    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date {
        ParkedText.london.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }
    private func headline(_ key: String, _ moment: ParkingMoment, now: Date) -> String? {
        rules.clock = { now }
        let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
        let zone = ZoneFeature(id: 0, borough: parts[0], zone: parts[1], ruleKey: key, isOutline: false, label: nil, polygons: [],
                               box: GeoBox(west: 0, south: 0, east: 0, north: 0))
        return rules.card(for: .zone(zone), at: moment).headline
    }

    /// Node: nextChange('hf:H', 4, 1350, false, false, ['01-01', …]) → Saturday 8:30am. New Year's Day 2027 is a Friday.
    func testNewYearsEveKnowsAboutNewYearsDay() {
        let eve = at(2026, 12, 31, 22, 30), moment = rules.moment(for: eve)
        XCTAssertEqual(headline("hf:H", moment, now: eve), "Pay to park from Sat 8:30am")
        XCTAssertEqual(headline("hf:G", moment, now: eve), "Pay to park from Fri 9am")      // charged on bank holidays
        XCTAssertEqual(headline("redbridge:7KSA", moment, now: eve)?.hasPrefix("Check the sign from Fri"), true)
        // The same Thursday picked the day before, and the map's "now" a minute behind the clock.
        XCTAssertEqual(headline("hf:H", moment, now: at(2026, 12, 30, 9)), "Pay to park from Sat 8:30am")
        XCTAssertEqual(headline("hf:H", moment, now: eve.addingTimeInterval(90)), "Pay to park from Sat 8:30am")
    }

    func testAnOrdinaryThursdayHasAnOrdinaryFriday() {
        XCTAssertEqual(headline("hf:H", ParkingMoment(day: 4, minutes: 1350), now: at(2026, 7, 13, 9)), "Pay to park from Fri 8:30am")
        // On New Year's Day itself, the next day is a Saturday like any other.
        let day = at(2027, 1, 1, 12)
        XCTAssertEqual(headline("hf:H", rules.moment(for: day), now: day)?.contains("Sat 8:30am"), true)
    }

    /// Garratt Lane's Saturday hours aren't its zone's, so they're unknown: that has to be said, not left out.
    func testUnknownHoursAheadAreSaid() {
        XCTAssertEqual(headline("wandsworth:L1", ParkingMoment(day: 5, minutes: 1200), now: at(2026, 7, 13, 9)), "Check the sign from Sat 10am")
    }
}

/// Zones with nothing to pay for, in the council's own words.
@MainActor final class PermitZoneTests: XCTestCase {
    private let rules = RulesEngine()

    func testTheyNeverSayPayToPark() {
        let keys = ["havering:GP3", "redbridge:HC", "richmond:S2", "harrow:GM1", "camden:CAG (2)", "croydon:Coulsdon Residents", "walthamforest:JF"]
        for minutes in stride(from: 0, to: 1440, by: 30) {
            let statuses = rules.statuses(at: ParkingMoment(day: 2, minutes: minutes))
            for key in keys { XCTAssertNotEqual(statuses[key], .ctrl, key) }
        }
        let zone = ZoneFeature(id: 0, borough: "havering", zone: "GP3", ruleKey: "havering:GP3", isOutline: false, label: nil, polygons: [],
                               box: GeoBox(west: 0, south: 0, east: 0, north: 0))
        let card = rules.card(for: .zone(zone), at: ParkingMoment(day: 2, minutes: 600))
        XCTAssertEqual(card.statusText, "Permit holders only")
        XCTAssertFalse(card.headline?.contains("£") == true || card.headline?.contains("price") == true, card.headline ?? "")
    }
}

/// The day picker's Bank holiday tick, which is a date's and not a weekday's.
@MainActor final class PickedDayTests: XCTestCase {
    private let rules = RulesEngine()
    private func at(_ y: Int, _ m: Int, _ d: Int) -> Date { ParkedText.london.date(from: DateComponents(year: y, month: m, day: d, hour: 10))! }

    func testTheTickGoesWithTheDay() {
        let wednesday = at(2026, 12, 30)
        var pick = DayTimePick(moment: rules.moment(for: wednesday))
        XCTAssertFalse(pick.isBankHoliday)
        pick.setDay(5, rules: rules, now: wednesday)     // New Year's Day
        XCTAssertTrue(pick.isBankHoliday)
        pick.setDay(6, rules: rules, now: wednesday)
        XCTAssertFalse(pick.isBankHoliday, "Saturday the 2nd is an ordinary one")
        pick.isBankHoliday = true                        // ticked by hand, for that Saturday
        pick.setDay(0, rules: rules, now: wednesday)
        XCTAssertFalse(pick.isBankHoliday)
        XCTAssertEqual(pick.moment.bankHoliday, nil)
        XCTAssertEqual(pick.minutes, 600, "the time stays")
    }

    func testTodayIsTheNextOfItsKind() {
        let newYear = at(2027, 1, 1)
        var pick = DayTimePick(moment: rules.moment(for: newYear))
        pick.setDay(1, rules: rules, now: newYear)
        XCTAssertFalse(pick.isBankHoliday)
        pick.setDay(5, rules: rules, now: newYear)
        XCTAssertTrue(pick.isBankHoliday)
    }
}

@MainActor final class CardPriceTests: XCTestCase {
    private let rules = RulesEngine()

    private func headline(_ key: String, _ moment: ParkingMoment = ParkingMoment(day: 2, minutes: 630), car: CarFacts? = nil) -> String {
        let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
        let zone = ZoneFeature(id: 0, borough: parts[0], zone: parts[1], ruleKey: key, isOutline: false, label: nil, polygons: [],
                               box: GeoBox(west: 0, south: 0, east: 0, north: 0))
        return rules.card(for: .zone(zone), at: moment, car: car).headline ?? ""
    }

    /// Node: ruleTariff() → westminster:A1 3.29–7.28, greenwich:BS 1.1–8.3, islington:A from 4.35, lambeth:K from 6.3.
    func testRangesShowWhole() {
        XCTAssertTrue(headline("westminster:A1").contains("£3.29–£7.28/hour"), headline("westminster:A1"))
        XCTAssertTrue(headline("greenwich:BS").contains("£1.10–£8.30/hour"), headline("greenwich:BS"))
        XCTAssertTrue(headline("islington:A").lowercased().contains("from £4.35/hour"), headline("islington:A"))
    }

    func testOnePriceIsNeverSaidToBeExact() {
        // Lambeth's is its cheapest band, and Southwark's leaves out what diesels pay on top.
        XCTAssertTrue(headline("lambeth:K").lowercased().contains("from £6.30/hour"), headline("lambeth:K"))
        XCTAssertTrue(headline("southwark:C1").lowercased().contains("from £8.60/hour"), headline("southwark:C1"))
        // One rate for all of Enfield, whose council says diesels pay no more.
        XCTAssertEqual(rules.tariff(ruleKey: "enfield:SOUTH EDMONTON CPZ", car: nil), Tariff(min: 3.3, max: 3.3, exact: true))
    }

    /// Node: tariffForCar() for a diesel goes no higher than ruleTariff() in the first four, and higher in the rest.
    func testDieselsAreOnlyMentionedWhereThePriceLeavesThemOut() {
        for key in ["rbkc:8", "hackney:N", "hackney:A", "city:City"] {
            XCTAssertEqual(rules.tariff(ruleKey: key, car: nil)?.dieselsPayMore, false, key)
        }
        for key in ["westminster:A1", "islington:A", "southwark:C1", "lambeth:K"] {
            XCTAssertEqual(rules.tariff(ruleKey: key, car: nil)?.dieselsPayMore, true, key)
        }
    }

    func testNoPriceSaysSo() {
        XCTAssertNil(rules.rate(ruleKey: "bromley:A"))
        XCTAssertTrue(headline("bromley:A").lowercased().contains("see sign for price"), headline("bromley:A"))
    }

    /// Hackney's zone B is two rules at the same prices; the bays only say "B". Neither part of zone D has a price.
    func testAZoneSplitByHoursHasItsPartsPrice() {
        XCTAssertEqual(rules.rate(ruleKey: "hackney:B"), HourlyRate(min: 4.65, max: 7.9))
        XCTAssertNil(rules.rate(ruleKey: "hackney:D"))
    }

    func testHowAPriceReads() {
        XCTAssertEqual(BayText.hourly(HourlyRate(min: 4.25, max: 9)), "£4.25–£9/hour")
        XCTAssertEqual(BayText.hourly(HourlyRate(min: 4.25, max: nil)), "from £4.25/hour")
        XCTAssertEqual(BayText.hourly(HourlyRate(min: 3, max: 3)), "£3/hour")
    }

    func testForYourCarOnlyWhenItIs() {
        XCTAssertFalse(headline("westminster:A1").contains("for your car"))
        // A car nothing is known about can't narrow anything.
        XCTAssertEqual(rules.tariff(ruleKey: "westminster:A1", car: CarFacts()), rules.tariff(ruleKey: "westminster:A1", car: nil))
        XCTAssertFalse(headline("westminster:A1", car: CarFacts()).contains("for your car"))
        let car = CarFacts(fuel: "Petrol", engineSize: 1000, firstUsed: "2020-03-01", co2: 120, euro: nil)
        let told = rules.tariff(ruleKey: "westminster:A1", car: car)
        XCTAssertEqual(headline("westminster:A1", car: car).contains("for your car"), told?.forCar == true)
    }
}

/// The charge at a picked time, which is a day of the week and not a date.
@MainActor final class CongestionMomentTests: XCTestCase {
    private let rules = RulesEngine()
    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int) -> Date {
        ParkedText.london.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }
    private func line(_ day: Int, _ hour: Int, bankHoliday: String? = nil, now: Date) -> String? {
        rules.congestionStatus(for: ParkingMoment(day: day, minutes: hour * 60, bankHoliday: bankHoliday), now: now)?.text
    }

    func testAnOrdinaryWeek() {
        let monday = at(2026, 7, 13, 9)
        XCTAssertEqual(line(3, 10, now: monday), "+ £18 Congestion Charge")
        XCTAssertEqual(line(3, 20, now: monday), "No Congestion Charge until 7am Thu")
        XCTAssertEqual(line(3, 5, now: monday), "No Congestion Charge until 7am")
        XCTAssertEqual(line(6, 10, now: monday), "No Congestion Charge until 12pm")
        XCTAssertEqual(line(6, 13, now: monday), "+ £18 Congestion Charge")
        XCTAssertEqual(line(5, 18, now: monday), "No Congestion Charge until 12pm Sat")
    }

    func testChristmasIsFree() {
        let wednesday = at(2026, 12, 30, 9)
        XCTAssertEqual(line(3, 9, now: wednesday), "No Congestion Charge until 12pm Sat")
        XCTAssertEqual(line(1, 10, now: wednesday), "+ £18 Congestion Charge")
        // New Year's Day is a bank holiday, so an ordinary Friday is the one after.
        XCTAssertEqual(line(5, 10, now: wednesday), "+ £18 Congestion Charge")
        XCTAssertEqual(line(5, 10, bankHoliday: "01-01", now: wednesday), "No Congestion Charge until 12pm Sat")
    }

    func testABankHolidayTickedByHand() {
        let monday = at(2026, 7, 13, 9)
        XCTAssertEqual(line(1, 11, bankHoliday: "", now: monday), "No Congestion Charge until 12pm")
        XCTAssertEqual(line(1, 13, bankHoliday: "", now: monday), "+ £18 Congestion Charge")
        XCTAssertEqual(line(1, 19, bankHoliday: "", now: monday), "No Congestion Charge until 7am Tue")
    }

    /// The map's own "now" is up to a minute behind the clock, and longer after a sleep.
    func testAMomentJustGoneIsStillToday() {
        XCTAssertEqual(line(3, 9, now: at(2026, 12, 30, 9).addingTimeInterval(90)), "No Congestion Charge until 12pm Sat")
    }

    func testTheEngineAnswersTheContract() {
        XCTAssertNotNil(rules.congestionLine(for: rules.moment(for: Date())))
    }
}

@MainActor final class PaletteTests: XCTestCase {
    /// WCAG's contrast ratio.
    private func contrast(_ a: UIColor, _ b: UIColor) -> Double {
        func luminance(_ c: UIColor) -> Double {
            var r = CGFloat(0), g = CGFloat(0), b = CGFloat(0), a = CGFloat(0)
            c.getRed(&r, green: &g, blue: &b, alpha: &a)
            let l = [r, g, b].map { (channel: CGFloat) -> Double in
                let v = Double(channel)
                return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2]
        }
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    func testStatusTextIsReadableInBothLooks() {
        for style in [UIUserInterfaceStyle.light, .dark] {
            let look = UITraitCollection(userInterfaceStyle: style)
            for status in ParkingStatus.allCases {
                let ratio = contrast(UIColor.onStatus.resolvedColor(with: look), status.uiColor.resolvedColor(with: look))
                XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(status), \(style == .dark ? "dark" : "light")")
            }
        }
    }

    /// Hue is what colour-blindness takes away, so pay and permit differ in lightness too.
    func testPayAndPermitDifferWithoutTheirHue() {
        for style in [UIUserInterfaceStyle.light, .dark] {
            let look = UITraitCollection(userInterfaceStyle: style)
            XCTAssertGreaterThan(contrast(ParkingStatus.ctrl.uiColor.resolvedColor(with: look), ParkingStatus.permit.uiColor.resolvedColor(with: look)), 2)
        }
    }
}

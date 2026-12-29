import CoreLocation
import XCTest

// Expected values below come either straight from data/parking/rules.json (council wording, codes,
// dates) or from running parking-rules.js / congestion.js in Node against the repo's own data
// (see the worked examples in data/parking/README.md and congestion.js's own doc comment), never
// from this engine's own output.
@MainActor
final class RulesEngineTests: XCTestCase {
    private var engine: RulesEngine!

    override func setUp() {
        super.setUp()
        engine = RulesEngine()
    }

    private func zoneBox() -> GeoBox { GeoBox(west: 0, south: 0, east: 0, north: 0) }

    private func utcDate(_ y: Int, _ m: Int, _ d: Int, _ hh: Int, _ mm: Int) -> Date {
        var comps = DateComponents()
        comps.year = y; comps.month = m; comps.day = d; comps.hour = hh; comps.minute = mm
        comps.timeZone = TimeZone(identifier: "UTC")
        return Calendar(identifier: .gregorian).date(from: comps)!
    }

    // MARK: - A real rule key: hf:E, Mon–Sun 8:30am–11pm, 90 minutes, RingGo 17500

    func testHfEDuringControlledHours() {
        let zone = ZoneFeature(id: 0, borough: "hf", zone: "E", ruleKey: "hf:E", isOutline: false, label: nil, polygons: [], box: zoneBox())
        let moment = ParkingMoment(day: 1, minutes: 600)   // Monday 10:00
        let card = engine.card(for: .zone(zone), at: moment)
        XCTAssertEqual(card.status, .ctrl)
        XCTAssertEqual(card.statusText, "Pay to park")
        XCTAssertEqual(card.title, "Zone E")
        XCTAssertEqual(card.subtitle, "Controlled parking zone · Hammersmith & Fulham")
        XCTAssertEqual(card.checked, "2026-11-18")
        // Node: isControlled → "ctrl"; nextChange → {day:1, minutes:1380 (23:00), status:"free", inDays:0}
        XCTAssertEqual(card.headline, "Up to 90 minutes · from £2.80/hour · free from 11pm")
        XCTAssertTrue(card.rows.contains { $0.label == "Hours" && $0.value == "Mon–Sun 8:30am–11pm" })
        XCTAssertTrue(card.rows.contains { $0.label == "Max stay" && $0.value == "90 minutes" })
        XCTAssertTrue(card.rows.contains { $0.label == "Pay by RingGo" && $0.value == "Location 17500" })
        XCTAssertEqual(card.sourceURL?.absoluteString, "https://www.lbhf.gov.uk/sites/default/files/2026-03/88632_46_5_c_cpz-e.pdf")
    }

    func testHfEOutsideControlledHours() {
        // Node: isControlled('hf:E', 1, 23*60+30, false, false) → "free"
        let zone = ZoneFeature(id: 0, borough: "hf", zone: "E", ruleKey: "hf:E", isOutline: false, label: nil, polygons: [], box: zoneBox())
        let card = engine.card(for: .zone(zone), at: ParkingMoment(day: 1, minutes: 23 * 60 + 30))
        XCTAssertEqual(card.status, .free)
        XCTAssertEqual(card.statusText, "Free")
    }

    // MARK: - An event-day rule

    func testEventDayRule() {
        XCTAssertTrue(engine.hasEventDays(ruleKey: "enfield:SOUTH EDMONTON CPZ"))
        XCTAssertFalse(engine.hasEventDays(ruleKey: "hf:E"))

        let zone = ZoneFeature(id: 0, borough: "enfield", zone: "SOUTH EDMONTON CPZ", ruleKey: "enfield:SOUTH EDMONTON CPZ",
                                isOutline: false, label: nil, polygons: [], box: zoneBox())

        // Node: isControlled(..., 1, 13*60, false, false) → "free" (not an event day)
        let normal = engine.card(for: .zone(zone), at: ParkingMoment(day: 1, minutes: 13 * 60, isEventDay: false))
        XCTAssertEqual(normal.status, .free)
        XCTAssertTrue(normal.rows.contains { $0.label == "Event days" && $0.value == "12 noon–9pm" })

        // Node: isControlled(..., 1, 13*60, true, false) → "ctrl" (event day, inside 12:00–21:00)
        let event = engine.card(for: .zone(zone), at: ParkingMoment(day: 1, minutes: 13 * 60, isEventDay: true))
        XCTAssertEqual(event.status, .ctrl)
        XCTAssertTrue(event.rows.contains { $0.label == "Event-day hours" && $0.value == "Event days: 12 noon–9pm" })
        XCTAssertTrue(event.rows.contains { $0.label == "Other days" && $0.value == "Event days only" })

        // Node: isControlled(..., 1, 22*60, true, false) → "free" (event day, after 9pm)
        let afterEvent = engine.card(for: .zone(zone), at: ParkingMoment(day: 1, minutes: 22 * 60, isEventDay: true))
        XCTAssertEqual(afterEvent.status, .free)
    }

    // MARK: - A permit-only rule

    func testPermitOnlyRule() {
        let zone = ZoneFeature(id: 0, borough: "hf", zone: "QQ", ruleKey: "hf:QQ", isOutline: false, label: nil, polygons: [], box: zoneBox())
        // Node: isControlled('hf:QQ', 1, 600, false, false) → "permit"
        let during = engine.card(for: .zone(zone), at: ParkingMoment(day: 1, minutes: 600))
        XCTAssertEqual(during.status, .permit)
        XCTAssertEqual(during.statusText, "Permit holders only")
        // Node: isControlled('hf:QQ', 0, 600, false, false) → "free" (Sunday isn't in the rule's days)
        let sunday = engine.card(for: .zone(zone), at: ParkingMoment(day: 0, minutes: 600))
        XCTAssertEqual(sunday.status, .free)
    }

    // MARK: - Bank holidays: free, charged (with an exception), and unspecified

    func testBankHolidayFreePolicy() {
        // hf's borough-level bankHolidays policy is "free"; hf:E has no override.
        XCTAssertEqual(engine.statuses(at: ParkingMoment(day: 1, minutes: 600, bankHoliday: ""))["hf:E"], .free)
    }

    func testBankHolidayChargedPolicyWithException() {
        // greenwich:BS: bankHolidays "charged", bankHolidayExcept ["12-25","12-26","01-01"].
        let statuses1 = engine.statuses(at: ParkingMoment(day: 1, minutes: 600, bankHoliday: ""))
        XCTAssertEqual(statuses1["greenwich:BS"], .ctrl)   // a bank holiday that isn't an exception date
        let statuses2 = engine.statuses(at: ParkingMoment(day: 1, minutes: 600, bankHoliday: "12-25"))
        XCTAssertEqual(statuses2["greenwich:BS"], .free)   // Christmas Day is excepted
        let statuses3 = engine.statuses(at: ParkingMoment(day: 1, minutes: 600, bankHoliday: nil))
        XCTAssertEqual(statuses3["greenwich:BS"], .ctrl)   // an ordinary Monday

        let zone = ZoneFeature(id: 0, borough: "greenwich", zone: "BS", ruleKey: "greenwich:BS", isOutline: false, label: nil, polygons: [], box: zoneBox())
        let card = engine.card(for: .zone(zone), at: ParkingMoment(day: 1, minutes: 600))
        XCTAssertTrue(card.rows.contains {
            $0.label == "Bank holidays" && $0.value == "Normal hours, except Christmas Day, Boxing Day and New Year’s Day"
        })
    }

    func testBankHolidayUnspecifiedPolicyNeverGuesses() {
        // redbridge:7KSA has no bankHolidays policy, at the rule or the borough: a bank holiday during
        // what would otherwise be controlled hours must come back unknown, never free or paid.
        XCTAssertEqual(engine.statuses(at: ParkingMoment(day: 1, minutes: 600, bankHoliday: ""))["redbridge:7KSA"], .unknown)
        XCTAssertEqual(engine.statuses(at: ParkingMoment(day: 1, minutes: 600, bankHoliday: nil))["redbridge:7KSA"], .ctrl)

        let zone = ZoneFeature(id: 0, borough: "redbridge", zone: "7KSA", ruleKey: "redbridge:7KSA", isOutline: false, label: nil, polygons: [], box: zoneBox())
        let card = engine.card(for: .zone(zone), at: ParkingMoment(day: 1, minutes: 600))
        XCTAssertFalse(card.rows.contains { $0.label == "Bank holidays" })
    }

    // MARK: - A null-hours rule: never coloured by a guess

    func testNullHoursRuleIsUnknown() {
        let zone = ZoneFeature(id: 0, borough: "bd", zone: "C", ruleKey: "bd:C", isOutline: false, label: nil, polygons: [], box: zoneBox())
        let card = engine.card(for: .zone(zone), at: ParkingMoment(day: 1, minutes: 600))
        XCTAssertEqual(card.status, .unknown)
        XCTAssertEqual(card.statusText, "Hours unknown")
        XCTAssertTrue(card.rows.contains { $0.label == "Hours" && $0.value == "Barking Town Centre C - 8.30am-9pm" })
        // bd's borough-wide default max stay still shows: it's not a guess about this zone's unreadable hours.
        XCTAssertTrue(card.rows.contains { $0.label == "Max stay" && $0.value == "4 hours (council default)" })
        XCTAssertTrue(card.rows.contains { $0.label == "Note" })
    }

    // MARK: - A red route: always .tfl, whatever its zone's rule would say

    func testRedRouteOverridesTheZonesRule() {
        let street = StreetFeature(id: "hf:1", borough: "hf", name: "Fulham Palace Road", zone: "E", ruleKey: "hf:E",
                                    isRedRoute: true, roadClass: 1, lines: [], box: zoneBox())
        // Monday 10:00 is controlled under hf:E, but the street is a red route: that wins.
        let card = engine.card(for: .street(street, at: CLLocationCoordinate2D(latitude: 51.48, longitude: -0.21)),
                                at: ParkingMoment(day: 1, minutes: 600))
        XCTAssertEqual(card.status, .tfl)
        XCTAssertEqual(card.statusText, "Red route")
    }

    // MARK: - An outline borough: no zone boundaries published at all

    func testOutlineBoroughWithNoPublishedZones() {
        let zone = ZoneFeature(id: 0, borough: "barnet", zone: "", ruleKey: nil, isOutline: true, label: nil, polygons: [], box: zoneBox())
        let card = engine.card(for: .zone(zone), at: ParkingMoment(day: 1, minutes: 600))
        XCTAssertEqual(card.title, "Barnet")
        XCTAssertEqual(card.subtitle, "No zone boundaries published")
        XCTAssertEqual(card.checked, "2026-11-08")
        XCTAssertTrue(card.rows.contains { $0.label == "Note" })
        XCTAssertEqual(card.sourceURL?.absoluteString,
            "https://www.barnet.gov.uk/parking/parking-and-traffic-enforcement/controlled-parking-zones-cpz/how-controlled-parking-zones")
    }

    func testOutlineBoroughWithSomeZonesDrawn() {
        // Bromley: only the town-centre zones are drawn, so it's both outlined and partially mapped.
        let zone = ZoneFeature(id: 0, borough: "bromley", zone: "", ruleKey: nil, isOutline: true, label: nil, polygons: [], box: zoneBox())
        let card = engine.card(for: .zone(zone), at: ParkingMoment(day: 1, minutes: 600))
        XCTAssertEqual(card.subtitle, "Not every zone is drawn")
        XCTAssertFalse(card.rows.isEmpty)
    }

    // MARK: - BST and GMT: London wall-clock time, not UTC

    func testLondonWallClockAcrossBST() {
        // Node londonDayTime: both read as Wednesday 10:00 London time, despite different UTC offsets.
        let bst = utcDate(2026, 7, 15, 9, 0)     // 10:00 BST
        let gmt = utcDate(2026, 1, 14, 10, 0)    // 10:00 GMT
        XCTAssertEqual(engine.moment(for: bst).day, 3)
        XCTAssertEqual(engine.moment(for: bst).minutes, 600)
        XCTAssertEqual(engine.moment(for: gmt).day, 3)
        XCTAssertEqual(engine.moment(for: gmt).minutes, 600)
    }

    func testBankHolidayOnFromTheCalendar() {
        // Node: bankHolidayOn(2026-12-25 12:00 UTC) → "12-25"; bankHolidayOn(an ordinary day) → false.
        XCTAssertEqual(engine.moment(for: utcDate(2026, 12, 25, 12, 0)).bankHoliday, "12-25")
        XCTAssertNil(engine.moment(for: utcDate(2026, 7, 15, 9, 0)).bankHoliday)
    }

    // MARK: - Congestion Charge: on and off, in both BST and GMT

    func testCongestionChargeAppliesInBST() {
        // Node: ccStatusAt(10:00 BST on a Wednesday) → charging, until 6pm.
        let status = engine.congestion(at: utcDate(2026, 7, 15, 9, 0))
        XCTAssertTrue(status.isCharging)
        XCTAssertEqual(status.text, "Congestion Charge applies until 6pm")
    }

    func testCongestionChargeDoesNotApplyInBST() {
        // Node: ccStatusAt(20:00 BST) → not charging; next period 7am tomorrow.
        let status = engine.congestion(at: utcDate(2026, 7, 15, 19, 0))
        XCTAssertFalse(status.isCharging)
        XCTAssertEqual(status.text, "No Congestion Charge until 7am tomorrow")
    }

    func testCongestionChargeAppliesInGMT() {
        // Node: ccStatusAt(10:00 GMT on a Wednesday) → charging, until 6pm.
        let status = engine.congestion(at: utcDate(2026, 1, 14, 10, 0))
        XCTAssertTrue(status.isCharging)
        XCTAssertEqual(status.text, "Congestion Charge applies until 6pm")
    }

    func testCongestionChargeDoesNotApplyInGMT() {
        // Node: ccStatusAt(22:00 GMT) → not charging; next period 7am tomorrow.
        let status = engine.congestion(at: utcDate(2026, 1, 14, 22, 0))
        XCTAssertFalse(status.isCharging)
        XCTAssertEqual(status.text, "No Congestion Charge until 7am tomorrow")
    }

    func testIsInCongestionZone() {
        // Node: ccInZone(-0.1281, 51.5080) [Trafalgar Square] → true; (-0.19, 51.507) and (0,0) → false.
        XCTAssertTrue(engine.isInCongestionZone(CLLocationCoordinate2D(latitude: 51.5080, longitude: -0.1281)))
        XCTAssertFalse(engine.isInCongestionZone(CLLocationCoordinate2D(latitude: 51.507, longitude: -0.19)))
        XCTAssertFalse(engine.isInCongestionZone(CLLocationCoordinate2D(latitude: 0, longitude: 0)))
    }
}

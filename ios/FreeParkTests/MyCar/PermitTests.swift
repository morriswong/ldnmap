import CoreLocation
import XCTest

@MainActor final class PermitTests: XCTestCase {
    private final class Data: ParkingDataProviding, @unchecked Sendable {
        var streets: [StreetFeature] = [], bays: [BayFeature] = []
        func loadZones() async throws -> [ZoneFeature] { [] }
        func loadCongestionZone() async throws -> [[[CLLocationCoordinate2D]]] { [] }
        func streets(in box: GeoBox) async throws -> [StreetFeature] { streets }
        func bays(in box: GeoBox) async -> [BayFeature] { bays }
    }
    private let rules = RulesEngine()
    private let hampsteadZone = PermitZone(borough: "camden", zone: "CAH (1)", ruleKey: "camden:CAH (1)")
    private let everywhere = GeoBox(west: -0.25, south: 51.50, east: 0.02, north: 51.59)
    private let tuesday = ParkingMoment(day: 2, minutes: 600)

    private func bay(_ kind: String, zone: String?, text: String?, borough: String = "camden", rule: String? = "bay:0") -> BayFeature {
        BayFeature(id: 1, borough: borough, kind: kind, ruleKey: rule, street: "A", zone: zone, hours: nil, maxStayMin: nil, noReturnMin: nil, price: nil, payCode: nil,
                   text: text, asOf: nil, source: "", lines: [], box: everywhere)
    }

    /// A wrong yes ends in a fine.
    func testItCoversOnlyWhatABaysOwnWordsSay() {
        let h = hampsteadZone, c = PermitZone(borough: "hackney", zone: "C", ruleKey: "hackney:C")
        XCTAssertTrue(h.covers(bay("permit", zone: "CA-H", text: "Valid permits: CA-H")))
        XCTAssertTrue(h.covers(bay("permit", zone: "CA-B", text: "Valid permits: CA-B;CA-R;CA-H")), "another zone’s, but it takes this permit too")
        XCTAssertTrue(h.covers(bay("shared", zone: "CA-H", text: "paid-for / resident permit holders")))
        XCTAssertTrue(c.covers(bay("shared", zone: "C", text: "4hr Chargeable or Zone C Permit Mon-Fri 8.30am-6.30pm", borough: "hackney")))

        XCTAssertFalse(h.covers(bay("permit", zone: "CA-H", text: "Valid permits: ICE")))
        XCTAssertFalse(h.covers(bay("permit", zone: "CA-H", text: nil)), "it doesn’t say")
        XCTAssertFalse(h.covers(bay("permit", zone: "CA-B", text: "Valid permits: CA-B")))
        XCTAssertFalse(h.covers(bay("paid", zone: "CA-H", text: "paid-for")))
        XCTAssertFalse(h.covers(bay("shared", zone: "CA-H", text: "trader / paid-for")))
        XCTAssertFalse(c.covers(bay("permit", zone: "C", text: "Estate Permit Z80", borough: "hackney")))
        XCTAssertFalse(c.covers(bay("permit", zone: "C", text: "Car club permit holders only HC12", borough: "hackney")))
        XCTAssertFalse(c.covers(bay("permit", zone: "C", text: "Zone G2 Permit Holders Mon-Sat 8.30am-6.30pm", borough: "hackney")))
        XCTAssertFalse(PermitZone(borough: "camden", zone: "C", ruleKey: "camden:C").covers(bay("permit", zone: "C", text: "Zone C Permit Holders", borough: "hackney")), "another council’s zone C")
        for line in ["single_yellow", "double_yellow", "red"] { XCTAssertFalse(h.covers(bay(line, zone: "CA-H", text: "Valid permits: CA-H"))) }
    }

    func testZonesInPartsTakeTheSamePermit() {
        let b = PermitZone(borough: "hackney", zone: "B (1)", ruleKey: "hackney:B (1)")
        XCTAssertEqual(b.onSigns, "B"); XCTAssertEqual(hampsteadZone.onSigns, "CA-H")
        for rule in ["hackney:B", "hackney:B (1)", "hackney:B (2)"] { XCTAssertTrue(b.covers(rule: rule), rule) }
        for rule in ["hackney:BA", "hackney:B (Inner area)", "hackney:C", "camden:B (1)", "bay:1"] { XCTAssertFalse(b.covers(rule: rule), rule) }
        XCTAssertEqual(PermitZone(borough: "kingston", zone: "B (Outer area) (2)", ruleKey: "x").onSigns, "B (Outer area)")
    }

    /// The map and the signs write some councils' zones differently. A permit that matches no bay at all is that, missed.
    func testEveryZoneWhereBaysAreKnownCoversSome() async throws {
        let all = await BayStore.shared.bays(in: everywhere)
        let zones = try await ParkingStore().loadZones().compactMap { PermitZone($0) }.filter { BayStore.knowsBays(in: $0.borough) }
        XCTAssertGreaterThan(zones.count, 40)
        for zone in zones { XCTAssertTrue(all.contains { zone.covers($0) }, zone.ruleKey) }
    }

    /// Against the bundled bays: every one that changes is a permit's, and no line or other bay does.
    func testOnlyCoveredBaysChangeColour() async {
        let plain = rules.statuses(at: tuesday), all = await BayStore.shared.bays(in: everywhere)
        for permit in [hampsteadZone, PermitZone(borough: "hackney", zone: "N", ruleKey: "hackney:N")] {
            let mine = PermitCover.apply(permit, to: plain)
            var changed = 0
            for bay in all {
                let own = bay.covered(by: permit), was = bay.status(plain), now = own.status(mine)
                guard was != now else { continue }
                changed += 1
                XCTAssertTrue(own.isCovered && ["permit", "shared"].contains(bay.kind) && bay.borough == permit.borough, "\(bay)")
                XCTAssertEqual(now, .free)
            }
            XCTAssertGreaterThan(changed, 100)
            XCTAssertEqual(Set(mine.filter { !PermitCover.isMarked($0.key) && plain[$0.key] != $0.value }.keys), Set(plain.filter { permit.covers(rule: $0.key) && ($0.value == .permit || $0.value == .ctrl) }.keys))
        }
    }

    private func street(_ zone: String, red: Bool = false) -> StreetFeature {
        let a = CLLocationCoordinate2D(latitude: 51.4907, longitude: -0.2065)
        return StreetFeature(id: "hf:\(zone)\(red)", borough: "hf", name: "A \(zone)", zone: zone, ruleKey: "hf:\(zone)", isRedRoute: red, roadClass: 4, lines: [[a, a.moved(50, towards: 90)]], box: everywhere)
    }

    func testAStreetsCardSaysThePermitIsWhy() {
        let app = AppModel(rules: rules, data: Data())
        app.pick(tuesday)
        let e = MapSelection.street(street("E"), at: street("E").lines[0][0])
        app.selection = e
        XCTAssertEqual(app.card?.status, .ctrl)
        app.permit = PermitZone(borough: "hf", zone: "E", ruleKey: "hf:E")
        XCTAssertEqual(app.card?.status, .free)
        XCTAssertEqual(app.card?.statusText, "OK with your permit")
        XCTAssertEqual(app.statuses["hf:E"], .free)
        XCTAssertEqual(app.card?.day.contains { $0.status == .ctrl || $0.status == .permit }, false)
        app.selection = .street(street("A"), at: street("A").lines[0][0])
        XCTAssertNil(app.card?.permitZone, "another zone")
        app.selection = .street(street("E", red: true), at: street("E").lines[0][0])
        XCTAssertEqual(app.card?.status, .tfl, "a red route is never covered")
        app.permit = nil; app.selection = e
        XCTAssertEqual(app.card?.status, .ctrl)
    }

    func testTheAreaIsOKOnlyWhileThePermitLasts() {
        let permit = PermitZone(borough: "hf", zone: "E", ruleKey: "hf:E")
        let now = ParkedText.london.date(from: DateComponents(year: 2027, month: 1, day: 4, hour: 12))!
        let streets = AreaStreets([street("E")], around: street("E").lines[0][0])
        let with = AreaDay(streets, rules: rules, now: now, permit: permit, permitDays: 1), without = AreaDay(streets, rules: rules, now: now)
        XCTAssertEqual(without.words(at: 48).title, "Pay to park")
        XCTAssertEqual(with.words(at: 48).title, "OK with your permit")
        XCTAssertEqual(with.words(at: 96 + 48).title, "OK with your permit", "its last day")
        XCTAssertEqual(with.words(at: 2 * 96 + 48).title, "Pay to park", "it has run out by then")
    }

    /// The map says it's fine, so nothing may say to move.
    func testACarWhereThePermitCoversHasNothingToMoveFor() {
        let now = ParkedText.london.date(from: DateComponents(year: 2027, month: 1, day: 4, hour: 7))!
        let permit = PermitZone(borough: "hf", zone: "E", ruleKey: "hf:E")
        XCTAssertFalse(ParkedSpots.spot(street("E"), rules: rules, now: now).steps.isEmpty)
        let spot = ParkedSpots.spot(street("E"), rules: rules, now: now, permit: permit)
        XCTAssertEqual(spot.start, .free); XCTAssertTrue(spot.steps.isEmpty)
        XCTAssertFalse(ParkedSpots.spot(street("A"), rules: rules, now: now, permit: permit).steps.isEmpty)
        XCTAssertEqual(ParkedSpots.spot(street("E", red: true), rules: rules, now: now, permit: permit).start, .noParking)
    }

    // MARK: The home page's line

    private func at(_ m: Int, _ d: Int) -> Date { ParkedText.london.date(from: DateComponents(year: 2027, month: m, day: d, hour: 12))! }
    private func line(_ ends: Date?, home: Bool, zone: PermitZone? = nil) -> PermitWords? {
        PermitWords(MyCar(ownDates: ends.map { ["permit": $0] } ?? [:], permitZone: zone), isAtHome: home, now: at(1, 1))
    }

    func testTheLineAtHomeIsAlwaysThereAndElsewhereOnlyWhenItMatters() {
        XCTAssertEqual(line(at(3, 12), home: true)?.detail, "permit to 12 Mar")
        XCTAssertEqual(line(at(3, 12), home: true)?.isUrgent, false)
        XCTAssertNil(line(at(3, 12), home: false))
        XCTAssertEqual(line(at(1, 13), home: false)?.title, "Your permit")
        XCTAssertEqual(line(at(1, 13), home: false)?.detail, "ends in 12 days")
        XCTAssertEqual(line(at(1, 13), home: true)?.detail, "permit ends in 12 days")
        XCTAssertEqual(line(at(1, 2), home: false)?.detail, "ends tomorrow")
        XCTAssertEqual(line(at(1, 1), home: false)?.detail, "ends today")
        XCTAssertEqual(line(nil, home: true)?.detail, "add your permit")
        XCTAssertEqual(line(nil, home: true, zone: hampsteadZone)?.detail, "permit zone CA-H")
        XCTAssertNil(line(nil, home: false, zone: hampsteadZone))
        XCTAssertEqual(PermitWords(MyCar(), isAtHome: true, hasNoPermit: true, now: at(1, 1))?.detail, "", "they said they have none")
        XCTAssertEqual(line(nil, home: true)?.title, "Parked at home")
    }

    func testAPermitThatHasRunOutCoversNothing() {
        let car = MyCar(ownDates: ["permit": at(1, 13)], permitZone: hampsteadZone)
        XCTAssertEqual(car.validPermit(now: at(1, 13)), hampsteadZone)
        XCTAssertNil(car.validPermit(now: at(1, 14)))
        XCTAssertEqual(MyCar(permitZone: hampsteadZone).validPermit(now: at(1, 14)), hampsteadZone, "no date given")
    }

    func testACarSavedBeforePermitsHadZonesStillOpens() throws {
        let old = try JSONDecoder().decode(MyCar.self, from: Foundation.Data(#"{"ownDates":{},"bills":[]}"#.utf8))
        XCTAssertNil(old.permitZone)
        let new = MyCar(permitZone: hampsteadZone)
        XCTAssertEqual(try JSONDecoder().decode(MyCar.self, from: JSONEncoder().encode(new)), new)
    }
}

import CoreLocation
import XCTest

/// Against the bundled bays: Camden's, which are in every build.
@MainActor final class BayTests: XCTestCase {
    private let rules = RulesEngine()
    private let bloomsbury = GeoBox(west: -0.145, south: 51.518, east: -0.133, north: 51.527)
    private func at(_ day: Int, _ h: Int, _ m: Int = 0, bankHoliday: String? = nil) -> ParkingMoment {
        ParkingMoment(day: day, minutes: h * 60 + m, bankHoliday: bankHoliday)
    }
    private func bay(_ match: (BayFeature) -> Bool) async throws -> BayFeature {
        let all = await BayStore.shared.bays(in: bloomsbury)
        return try XCTUnwrap(all.first(where: match))
    }

    private func allBays(_ match: (BayFeature) -> Bool) async -> [BayFeature] {
        await BayStore.shared.bays(in: GeoBox(west: -0.25, south: 51.50, east: 0.02, north: 51.59)).filter(match)
    }

    func testEachBayComesOnceAndHasAKnownKind() async {
        let bays = await BayStore.shared.bays(in: bloomsbury)
        XCTAssertGreaterThan(bays.count, 100)
        XCTAssertEqual(Set(bays.map(\.id)).count, bays.count)
        XCTAssertTrue(bays.allSatisfy { BayFeature.names[$0.kind] != nil })
    }

    func testPaidBayShowsItsOwnSign() async throws {
        let b = try await bay { $0.payCode == "13909" }
        let now = rules.card(for: .bay(b), at: at(2, 10))
        XCTAssertEqual(now.title, "Fitzroy Street")
        XCTAssertEqual(now.status, .ctrl)
        XCTAssertEqual(now.headline, "Up to 2 hours · £7–£16.38/hour · free from 6:30pm")
        XCTAssertTrue(now.rows.contains(.init(label: "Hours", value: "Mon-Sat 08:30-18:30")))
        XCTAssertTrue(now.rows.contains(.init(label: "Max stay", value: "2 hours")))
        XCTAssertTrue(now.rows.contains(.init(label: "Pay by phone", value: "Location 13909")))
        XCTAssertEqual(rules.card(for: .bay(b), at: at(0, 10)).status, .free)
    }

    func testPermitBayIsNeverPayToPark() async throws {
        let b = try await bay { $0.kind == "permit" && $0.hours == "mon-sat 08:30-18:30" }
        XCTAssertEqual(rules.card(for: .bay(b), at: at(2, 10)).status, .permit)
        XCTAssertEqual(rules.card(for: .bay(b), at: at(2, 20)).status, .free)
        // Camden's bank holiday policy is about paid bays, so a permit bay isn't called free.
        XCTAssertEqual(rules.card(for: .bay(b), at: at(1, 10, bankHoliday: "12-28")).status, .unknown)
    }

    /// "mon-fri 10:00 - 16:00 & 19:00 - 23:00": the evening is Monday to Friday too.
    func testEveningHoursKeepTheirDays() async throws {
        let same = await allBays { $0.hours == "mon-fri 10:00 - 16:00 & 19:00 - 23:00, sat & sun 09:30-23:00" && ["paid", "shared"].contains($0.kind) }
        let b = try XCTUnwrap(same.first)
        XCTAssertEqual(rules.card(for: .bay(b), at: at(3, 20)).status, .ctrl)
        XCTAssertEqual(rules.card(for: .bay(b), at: at(3, 17)).status, .free)
    }

    /// Hackney doesn't say what zone N's bank holidays are, so its bays can't promise they're free.
    func testAPaidBayTakesItsZonesBankHolidays() async throws {
        let zone = rules.statuses(at: at(1, 12, bankHoliday: "12-28"))
        XCTAssertEqual(zone["hackney:N"], .unknown)
        let own = await allBays { $0.borough == "hackney" && $0.zone == "N" && ["paid", "shared"].contains($0.kind) }
        XCTAssertFalse(own.isEmpty)
        XCTAssertFalse(own.contains { $0.status(zone) == .free })
    }

    func testSpecialBaysAreNeverFreeForAll() async throws {
        let b = try await bay { $0.kind == "disabled" }
        for hour in [3, 10, 22] { XCTAssertEqual(rules.card(for: .bay(b), at: at(0, hour)).status, .reserved) }
    }

    func testEveryBaysStatusMatchesItsCard() async {
        let moment = at(3, 11), statuses = rules.statuses(at: moment)
        for b in await BayStore.shared.bays(in: bloomsbury).prefix(300) {
            XCTAssertEqual(b.status(statuses), rules.card(for: .bay(b), at: moment).status)
        }
    }

    func testStreetCardUsesItsBaysMaxStay() async throws {
        let b = try await bay { $0.payCode == "13909" }
        let street = StreetFeature(id: "camden:x", borough: "camden", name: "Fitzroy Street", zone: "CAE", ruleKey: "camden:CAE",
                                   isRedRoute: false, roadClass: 4, lines: b.lines, box: b.box)
        let plain = rules.card(for: .street(street, at: b.centre), at: at(2, 10))
        let card = StreetBays.add([b], on: street, statuses: rules.statuses(at: at(2, 10)), to: plain)
        XCTAssertEqual(card.rows.filter { $0.label == "Max stay" }.map(\.value), ["2 hours, by bay"])
        XCTAssertEqual(card.rows.first?.value, "1 pay to park\nTap a bay for its rules")
        // Camden prices street by street, so only the bays know.
        XCTAssertEqual(plain.headline, "See sign for price · free from 6:30pm")
        XCTAssertEqual(card.headline, "£7–£16.38/hour · free from 6:30pm")
        XCTAssertEqual(card.rows.filter { $0.label == "Price" }.map(\.value), ["£7–£16.38/hour, by bay"])
    }

    func testYellowLines() {
        func line(_ kind: String, _ key: String?) -> BayFeature {
            BayFeature(id: 0, borough: "camden", kind: kind, ruleKey: key, street: nil, zone: nil, hours: nil, maxStayMin: nil, noReturnMin: nil,
                       price: nil, payCode: nil, text: nil, asOf: nil, source: "", lines: [], box: bloomsbury)
        }
        XCTAssertEqual(line("double_yellow", nil).status([:]), .tfl)
        XCTAssertEqual(line("single_yellow", "k").status(["k": .ctrl]), .tfl)
        XCTAssertEqual(line("single_yellow", "k").status(["k": .free]), .free)
        XCTAssertEqual(line("single_yellow", nil).status([:]), .unknown)
    }

    func testBayRulesStayOutOfZoneCards() async throws {
        let zones = try await ParkingStore().loadZones()
        let zone = try XCTUnwrap(zones.first { $0.borough == "camden" && $0.zone == "CAE" })
        XCTAssertFalse(rules.card(for: .zone(zone), at: at(2, 10)).rows.contains { $0.label.hasPrefix("bay:") })
    }
}

/// A street's card and its colour on the map both go by its own bays.
@MainActor final class StreetAnswerTests: XCTestCase {
    private let rules = RulesEngine()
    private let tuesday = ParkingMoment(day: 2, minutes: 600)
    private let here = GeoBox(west: -0.145, south: 51.518, east: -0.133, north: 51.527)

    /// Made-up statuses, so each case is only about how the bays combine.
    private let statuses: [String: ParkingStatus] = ["pay": .ctrl, "pay2": .ctrl, "permit": .permit, "permit2": .permit, "free": .free]
    private func bay(_ id: Int, _ kind: String, _ rule: String?, street: String = "Test Street", maxStay: Int? = nil, price: String? = nil) -> BayFeature {
        BayFeature(id: id, borough: "camden", kind: kind, ruleKey: rule, street: street, zone: nil, hours: nil, maxStayMin: maxStay, noReturnMin: nil,
                   price: price, payCode: nil, text: nil, asOf: nil, source: "", lines: [], box: here)
    }
    private func street(_ name: String = "Test Street", borough: String = "camden", isRedRoute: Bool = false) -> StreetFeature {
        StreetFeature(id: "\(borough):x", borough: borough, name: name, zone: "Z", ruleKey: "\(borough):Z", isRedRoute: isRedRoute, roadClass: 4, lines: [], box: here)
    }
    /// What a zone says on its own, with an event line under it.
    private let zoneSays = ParkingCard(title: "Test Street", status: .ctrl, statusText: "Pay to park",
        headline: "Up to 4 hours · about £4.65/hour · free from 6:30pm\nHours can differ on match or event days: check the sign",
        rows: [.init(label: "Hours", value: "Mon–Sat"), .init(label: "Price", value: "About £4.65/hour"), .init(label: "Max stay", value: "4 hours")],
        day: [DaySpan(from: 0, to: 1440, status: .ctrl)])
    private func bayCard(_ status: ParkingStatus, _ headline: String?) -> ParkingCard {
        ParkingCard(title: "", status: status, statusText: "", headline: headline, rows: [.init(label: "Hours", value: "Mon-Fri")],
                    day: [DaySpan(from: 0, to: 1440, status: status)])
    }
    private let eventLine = "Hours can differ on match or event days: check the sign"

    func testAllPermitBaysBeatAZoneThatSaysPay() {
        let card = StreetBays.add([bay(1, "permit", "permit"), bay(2, "permit", "permit"), bay(3, "disabled", nil)], on: street(), statuses: statuses, to: zoneSays)
        XCTAssertEqual(card.status, .permit)
        XCTAssertEqual(card.statusText, "Permit holders only")
        XCTAssertEqual(card.headline, eventLine)
        XCTAssertTrue(card.day.isEmpty)
        XCTAssertEqual(card.rows.map(\.label), ["Bays shown here", "Zone hours"])
    }

    func testTheBaysOwnTimesAreUsedWhereTheyAgree() {
        let same = StreetBays.add([bay(1, "permit", "permit"), bay(2, "permit", "permit2")], on: street(), statuses: statuses, to: zoneSays) { _ in
            self.bayCard(.permit, "Free from 11pm")
        }
        XCTAssertEqual(same.headline, "Free from 11pm\n" + eventLine)
        XCTAssertEqual(same.day, [DaySpan(from: 0, to: 1440, status: .permit)])
        XCTAssertEqual(same.rows.first { $0.label == "Hours" }?.value, "Mon-Fri")
        let differ = StreetBays.add([bay(1, "permit", "permit"), bay(2, "permit", "permit2")], on: street(), statuses: statuses, to: zoneSays) {
            self.bayCard(.permit, $0.id == 1 ? "Free from 11pm" : "Free from 6:30pm")
        }
        XCTAssertEqual(differ.headline, "Times can differ by bay\n" + eventLine)
        // A bay out of view has a rule none of these do.
        let more = StreetBays.add([bay(1, "permit", "permit")], on: street(), statuses: statuses, to: zoneSays, knownRules: ["permit", "permit2"]) { _ in
            self.bayCard(.permit, "Free from 11pm")
        }
        XCTAssertEqual(more.headline, "Times can differ by bay\n" + eventLine)
        XCTAssertTrue(more.day.isEmpty)
    }

    func testPaidBaysGiveTheirOwnStayAndPrice() {
        let bays = [bay(1, "paid", "pay", maxStay: 60, price: "£3"), bay(2, "shared", "pay2", maxStay: 120, price: "£5")]
        let card = StreetBays.add(bays, on: street(), statuses: statuses, to: zoneSays) {
            self.bayCard(.ctrl, "Up to \($0.id) hours · £\($0.id * 2 + 1)/hour · free from 6:30pm")
        }
        XCTAssertEqual(card.status, .ctrl)
        XCTAssertEqual(card.headline, "Max stay can differ by bay · £3–£5/hour · free from 6:30pm\n" + eventLine)
        XCTAssertEqual(card.rows.first { $0.label == "Price" }?.value, "£3–£5/hour, by bay")
        XCTAssertEqual(card.rows.first { $0.label == "Max stay" }?.value, "1 hour or 2 hours, by bay")
    }

    func testDifferentBaysNeverGiveOneAnswer() {
        let card = StreetBays.add([bay(1, "paid", "pay"), bay(2, "permit", "permit")], on: street(), statuses: statuses, to: zoneSays)
        XCTAssertEqual(card.status, .unknown)
        XCTAssertEqual(card.statusText, "Depends on the bay")
        XCTAssertEqual(card.headline, "Bays here differ: some are pay to park, some are for permit holders only\n" + eventLine)
        XCTAssertTrue(card.day.isEmpty)
        // The other kind can be out of view, and the map's colours still count it.
        let half = StreetBays.add([bay(1, "paid", "pay")], on: street(), statuses: statuses, to: zoneSays, knownRules: ["pay", "permit"])
        XCTAssertEqual(half.statusText, "Depends on the bay")
        let none = StreetBays.add([], on: street(), statuses: statuses, to: zoneSays, knownRules: ["permit"])
        XCTAssertEqual(none.status, .permit)
        XCTAssertFalse(none.rows.contains { $0.label == "Bays shown here" })
    }

    func testWithNoBaysForCarsTheZoneStillAnswers() {
        for bays in [[], [bay(2, "single_yellow", "pay")], [bay(1, "permit", "permit", street: "Other Street")]] {
            let card = StreetBays.add(bays, on: street(), statuses: statuses, to: zoneSays)
            XCTAssertEqual(card.status, .ctrl)
            XCTAssertEqual(card.headline, zoneSays.headline)
            XCTAssertEqual(card.day, zoneSays.day)
        }
        // A red route's signs rule, whatever bays share its name.
        XCTAssertEqual(StreetBays.add([bay(1, "permit", "permit")], on: street(isRedRoute: true), statuses: statuses, to: zoneSays).status, .ctrl)
    }

    /// Gower Street's bays are all for loading, in a zone that's pay to park.
    func testAStreetOfSpecialBaysIsNeverPayToPark() async throws {
        let bays = await BayStore.shared.bays(in: here)
        let own = bays.filter { !$0.isLine && $0.street?.caseInsensitiveCompare("Gower Street") == .orderedSame }
        XCTAssertFalse(own.isEmpty)
        XCTAssertFalse(own.contains { $0.takesCars })
        let gower = StreetFeature(id: "camden:x", borough: "camden", name: "Gower Street", zone: "CAE", ruleKey: "camden:CAE", isRedRoute: false,
                                  roadClass: 4, lines: [], box: here)
        for moment in [tuesday, ParkingMoment(day: 2, minutes: 1200)] {      // the zone is pay to park, then free
            let zone = rules.card(for: .street(gower, at: CLLocationCoordinate2D(latitude: 51.5225, longitude: -0.134)), at: moment)
            XCTAssertNotEqual(zone.status, .unknown)
            let card = StreetBays.add(bays, on: gower, statuses: rules.statuses(at: moment), to: zone) { self.rules.card(for: .bay($0), at: moment) }
            XCTAssertEqual(card.status, .unknown)
            XCTAssertEqual(card.statusText, "Check the signs")
            XCTAssertEqual(card.headline, "No ordinary bays here that we know of")
            XCTAssertTrue(card.day.isEmpty)
            XCTAssertFalse(card.rows.contains { ["Price", "Max stay", "Hours"].contains($0.label) })
            XCTAssertTrue(card.rows.contains { $0.label == "Zone hours" })
        }
        // The event line stays, and an ordinary bay out of view still counts.
        let special = StreetBays.add([bay(1, "disabled", nil)], on: street(), statuses: statuses, to: zoneSays)
        XCTAssertEqual(special.headline, "No ordinary bays here that we know of\n" + eventLine)
        XCTAssertEqual(StreetBays.add([bay(1, "disabled", nil)], on: street(), statuses: statuses, to: zoneSays, knownRules: ["permit"]).status, .permit)
    }

    /// Every real street around here, at several times: the card's answer is the map's colour, or says the bays differ.
    func testCardsNeverContradictTheMap() async {
        let bays = await BayStore.shared.bays(in: here)
        let streets = Set(bays.compactMap(\.street)).map { street($0) }
        for moment in [tuesday, ParkingMoment(day: 2, minutes: 1200), ParkingMoment(day: 6, minutes: 660), ParkingMoment(day: 0, minutes: 660)] {
            let now = rules.statuses(at: moment)
            let zone = ParkingCard(title: "", status: .ctrl, statusText: "Pay to park", headline: "See sign for price", rows: [])
            for s in streets {
                let known = BaysByStreet.match(BaysByStreet.rules(bays), to: [s])[s.id] ?? []
                let found = Set(known.map { now[$0] ?? .unknown })
                let card = StreetBays.add(bays, on: s, statuses: now, to: zone, knownRules: known) { self.rules.card(for: .bay($0), at: moment) }
                if found.isEmpty { XCTAssertEqual(card.status, card.bayCounts.isEmpty ? .ctrl : .unknown, s.name ?? "") }
                else if found.count == 1 { XCTAssertEqual(card.status, found.first, s.name ?? "") }
                else { XCTAssertEqual(card.statusText, "Depends on the bay", s.name ?? "") }
                if card.status == .permit { XCTAssertFalse(card.headline?.contains("£") == true || card.headline?.contains("price") == true, s.name ?? "") }
            }
        }
    }
}

@MainActor final class CardDesignTests: XCTestCase {
    private let rules = RulesEngine()
    private func fitzroy() async throws -> BayFeature {
        let all = await BayStore.shared.bays(in: GeoBox(west: -0.145, south: 51.518, east: -0.133, north: 51.527))
        return try XCTUnwrap(all.first { $0.payCode == "13909" })
    }

    func testTheSignSaysWhatTheRowsSay() async throws {
        let card = rules.card(for: .bay(try await fitzroy()), at: ParkingMoment(day: 2, minutes: 600))
        XCTAssertEqual(card.sign, ParkingSign(symbol: .parking, who: "Pay here", hours: "Mon-Sat 08:30-18:30", maxStay: "2 hours", noReturn: nil, payCode: "13909"))
        // Everything the sign doesn't show is still on the card.
        XCTAssertEqual(card.otherRows.map(\.label), ["Price"])
    }

    func testDayBarCoversTheWholeDay() async throws {
        let bay = try await fitzroy()
        for day in 0...6 {
            let spans = rules.card(for: .bay(bay), at: ParkingMoment(day: day, minutes: 600)).day
            XCTAssertEqual(spans.first?.from, 0)
            XCTAssertEqual(spans.last?.to, 1440)
            XCTAssertTrue(zip(spans, spans.dropFirst()).allSatisfy { $0.to == $1.from })
        }
        XCTAssertEqual(rules.card(for: .bay(bay), at: ParkingMoment(day: 2, minutes: 600)).day.map(\.status), [.free, .ctrl, .free])
    }

    func testPricesSplitOnlyBetweenPrices() {
        XCTAssertEqual(BayText.prices("EV: £7 / 1: £8 (Petrol: £2 / Diesel: £4) / 2: £9"), "EV: £7\n1: £8 (Petrol: £2 / Diesel: £4)\n2: £9")
    }

    func testAMissingMaxStayStaysOnTheCard() {
        let sign = ParkingSign(symbol: .parking, who: "", hours: "")
        let card = ParkingCard(title: "", status: .ctrl, statusText: "", rows: [.init(label: "Hours", value: "x"), .init(label: "Max stay", value: "Not in the data")], sign: sign)
        XCTAssertEqual(card.otherRows.map(\.label), ["Max stay"])
    }
}

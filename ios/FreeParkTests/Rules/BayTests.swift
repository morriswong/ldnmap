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
        XCTAssertEqual(now.headline, "Up to 2 hours · free from 6:30pm")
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

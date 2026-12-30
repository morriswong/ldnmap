import CoreLocation
import XCTest

@MainActor final class ShortAnswerTests: XCTestCase {
    private func answer(_ status: ParkingStatus, _ headline: String?, text: String = "Said in full", hasDay: Bool = true, day: Int = 3) -> ShortAnswer {
        let card = ParkingCard(title: "Test Street", subtitle: nil, status: status, statusText: text, headline: headline, rows: [], sourceURL: nil, checked: nil,
                               day: hasDay ? [DaySpan(from: 0, to: 1440, status: status)] : [])
        return ShortAnswer(card: card, day: day)
    }

    func testPayingSaysThePriceAndTheLongestStay() {
        let a = answer(.ctrl, "Up to 4 hours · £7.68/hour · Free from 6:30pm")
        XCTAssertEqual(a.title, "Pay until 6:30pm")
        XCTAssertEqual(a.detail, "£7.68 an hour, 4 hours max")     // the bar shows that it's free after
    }

    func testAChangeForTheWorseIsSaidEvenWithTheBar() {
        XCTAssertEqual(answer(.free, "Pay to park from 8:30am").title, "Free until 8:30am")
        XCTAssertEqual(answer(.free, "Pay to park from 8:30am").detail, "Then you pay")
        XCTAssertEqual(answer(.ctrl, "Up to 2 hours · Permit holders only from 6pm").detail, "2 hours max\nThen permit only")
        XCTAssertEqual(answer(.permit, "Free from 6:30pm").title, "Permit only until 6:30pm")
        XCTAssertEqual(answer(.permit, "Free from 6:30pm").detail, "Then free")
    }

    func testWithoutABarTheWordsSayWhatComesNext() {
        XCTAssertEqual(answer(.ctrl, "Free from 6:30pm", hasDay: false).detail, "Then free")
    }

    func testMatchDaysAreAlwaysSaid() {
        let a = answer(.free, "Pay to park from 8:30am\n" + BayText.eventHoursDiffer)
        XCTAssertEqual(a.detail, "Then you pay\nMatch or event day? Check the sign")
        XCTAssertEqual(answer(.unknown, BayText.eventHoursDiffer).detail, "Match or event day? Check the sign")
        XCTAssertTrue(a.isLong)
    }

    func testMidnightReadsAsTheEndOfADay() {
        XCTAssertEqual(answer(.free, "Pay to park from Thu midnight", day: 3).title, "Free until midnight")
        XCTAssertEqual(answer(.free, "Pay to park from Mon midnight", day: 6).title, "Free until the end of Sun")
        XCTAssertEqual(answer(.free, "Pay to park from Mon 8:30am", day: 6).title, "Free until Mon 8:30am")
    }

    /// Anything it has no short words for is still said.
    func testNothingItDoesntKnowIsDropped() {
        XCTAssertEqual(answer(.unknown, "Bays here differ: some are free, some are pay to park", text: "Depends on the bay"),
                       answer(.unknown, "Bays here differ: some are free, some are pay to park", text: "Depends on the bay"))
        XCTAssertEqual(answer(.unknown, "Bays here differ: some are free, some are pay to park", text: "Depends on the bay").title, "Depends on the bay")
        XCTAssertEqual(answer(.unknown, "Bays here differ: some are free, some are pay to park").detail, "Bays here differ: some are free, some are pay to park")
        XCTAssertEqual(answer(.ctrl, "Max stay can differ by bay · from £2/hour").detail, "From £2 an hour, max stay can differ by bay")
        XCTAssertEqual(answer(.free, nil, text: "Free").title, "Free")
        XCTAssertNil(answer(.free, nil, text: "Free").detail)
    }

    /// Every rule in the file, all week: no bay with a longest stay is shown as "Pay" without it, and every time it
    /// changes is in the title.
    func testTheRealRulesKeepTheirLongestStayAndTheirNextChange() throws {
        let rules = RulesEngine()
        let url = try XCTUnwrap(Bundle.freePark.url(forResource: "rules", withExtension: "json"))
        let file = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var paid = 0
        for key in try XCTUnwrap(file["rules"] as? [String: Any]).keys {
            let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            let zone = ZoneFeature(id: 0, borough: parts[0], zone: parts[1], ruleKey: key, isOutline: false, label: nil, polygons: [],
                                   box: GeoBox(west: 0, south: 0, east: 0, north: 0))
            for day in [0, 3, 6] {
                for minutes in [600, 1200] {
                    let card = rules.card(for: .zone(zone), at: ParkingMoment(day: day, minutes: minutes))
                    let a = ShortAnswer(card: card, day: day), first = (card.headline ?? "").components(separatedBy: "\n")[0]
                    if card.status == .ctrl {
                        paid += 1
                        if first.lowercased().contains("up to ") { XCTAssertTrue(a.detail?.contains(" max") == true, "\(key): \(first) → \(a.detail ?? "nil")") }
                        if first.contains("£") { XCTAssertTrue(a.detail?.contains("£") == true, "\(key): \(first)") }
                    }
                    if [.ctrl, .free, .permit].contains(card.status), first.contains(" from "), !first.contains("from £") {
                        XCTAssertTrue(a.title.contains(" until "), "\(key): \(first) → \(a.title)")
                    }
                    if BayText.mentionsEventDays(card.headline) { XCTAssertTrue(a.detail?.contains("Check the sign") == true || a.detail?.lowercased().contains("event") == true || a.detail?.lowercased().contains("match") == true, key) }
                }
            }
        }
        XCTAssertGreaterThan(paid, 300)
    }
}

import XCTest

final class FuelDataWeeksTests: XCTestCase {
    private func csv(rows: Int) -> Data {
        var lines = ["Date,Petrol,Diesel,Duty,Duty,VAT,VAT"]
        for i in 0..<rows {
            let day = 1 + (i % 28)
            lines.append(String(format: "%02d/01/2020,120.%d,123.%d,57.95,57.95,20,20", day, i % 10, i % 10))
        }
        return Data(("\u{FEFF}" + lines.joined(separator: "\r\n")).utf8)
    }

    // MARK: - CSV parsing

    func testParsesDatesAndPetrolDieselColumns() throws {
        let header = Data("\u{FEFF}Date,Petrol,Diesel\r\n01/01/2018,120.19,123.51\r\n08/01/2018,120.52,123.97\r\n".utf8)
        let data = header + csv(rows: 48)
        let weeks = try FuelDataWeeks.parse(data, minRows: 10)
        XCTAssertEqual(weeks.first?.petrol, 120.19)
        XCTAssertEqual(weeks.first?.diesel, 123.51)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let comps = cal.dateComponents([.year, .month, .day], from: weeks.first!.date)
        XCTAssertEqual(comps, DateComponents(year: 2018, month: 1, day: 1))
    }

    func testResultIsSortedOldestFirstEvenWhenTheFileIsNot() throws {
        let header = Data("""
        \u{FEFF}Date,Petrol,Diesel
        08/01/2020,121,124
        01/01/2020,120,123
        15/01/2020,122,125
        """.replacingOccurrences(of: "\n", with: "\r\n").utf8)
        let data = header + csv(rows: 47)
        let weeks = try FuelDataWeeks.parse(data, minRows: 10)
        XCTAssertEqual(weeks.map(\.date), weeks.map(\.date).sorted())
    }

    func testUnparseableRowsAreSkippedNotFatal() throws {
        var lines = ["Date,Petrol,Diesel"]
        lines.append("not-a-date,120,123")
        lines.append("01/01/2020,not-a-number,123")
        for i in 0..<48 { lines.append(String(format: "0%d/02/2020,120.%d,123.%d", 1 + i % 9, i % 10, i % 10)) }
        let data = Data(("\u{FEFF}" + lines.joined(separator: "\r\n")).utf8)
        let weeks = try FuelDataWeeks.parse(data, minRows: 10)
        XCTAssertEqual(weeks.count, 48)
    }

    func testTooFewRowsThrowsRatherThanReplacingGoodDataWithATruncatedFile() {
        let data = Data("\u{FEFF}Date,Petrol,Diesel\r\n01/01/2020,120,123\r\n".utf8)
        XCTAssertThrowsError(try FuelDataWeeks.parse(data, minRows: 50))
    }

    func testTheRealSampleShapeParses() throws {
        let data = csv(rows: 460)
        let weeks = try FuelDataWeeks.parse(data)
        XCTAssertGreaterThanOrEqual(weeks.count, 50)
    }

    // MARK: - Picking the right attachment

    private func contentAPIBody(attachments: [[String: Any]]) -> Data {
        try! JSONSerialization.data(withJSONObject: ["details": ["attachments": attachments]])
    }

    func testPicksTheCSVCoveringTheCurrentRangeNotTheSupersededOne() throws {
        let data = contentAPIBody(attachments: [
            ["title": "Weekly road fuel prices (Excel)", "url": "https://assets.publishing.service.gov.uk/media/1/x.xlsx"],
            ["title": "Weekly road fuel prices (CSV) 2003 to 2017", "url": "https://assets.publishing.service.gov.uk/media/2/old.csv"],
            ["title": "Weekly road fuel prices (CSV) 2018 to 2026", "url": "https://assets.publishing.service.gov.uk/media/3/current.csv"],
        ])
        let url = try FuelDataWeeks.csvURL(fromContentAPI: data)
        XCTAssertEqual(url.absoluteString, "https://assets.publishing.service.gov.uk/media/3/current.csv")
    }

    func testRejectsAnAttachmentHostedSomewhereOtherThanTheGovernmentAssetHost() {
        let data = contentAPIBody(attachments: [
            ["title": "Weekly road fuel prices (CSV) 2018 to 2026", "url": "https://evil.example.com/current.csv"],
        ])
        XCTAssertThrowsError(try FuelDataWeeks.csvURL(fromContentAPI: data)) { error in
            XCTAssertEqual(error as? FuelDataError, .badHost("evil.example.com"))
        }
    }

    func testRejectsHTTPEvenOnTheRightHost() {
        let data = contentAPIBody(attachments: [
            ["title": "Weekly road fuel prices (CSV) 2018 to 2026", "url": "http://assets.publishing.service.gov.uk/media/3/current.csv"],
        ])
        XCTAssertThrowsError(try FuelDataWeeks.csvURL(fromContentAPI: data))
    }

    func testNoMatchingAttachmentThrows() {
        let data = contentAPIBody(attachments: [
            ["title": "Weekly road fuel prices (Excel)", "url": "https://assets.publishing.service.gov.uk/media/1/x.xlsx"],
        ])
        XCTAssertThrowsError(try FuelDataWeeks.csvURL(fromContentAPI: data))
    }
}

import XCTest

final class FuelDataDecodingTests: XCTestCase {
    private func json(_ object: Any) -> Data { try! JSONSerialization.data(withJSONObject: object) }

    private func station(_ overrides: [String: Any] = [:]) -> [String: Any] {
        var base: [String: Any] = [
            "node_id": "abc123", "name": "SHELL COBHAM", "brand": "SHELL",
            "address": "M25 JUNCTION 9/10, COBHAM", "postcode": "KT11 3JS",
            "latitude": 51.305064, "longitude": -0.409766, "borough": "Elmbridge",
            "price_ppl": 171.9, "price_updated": "2026-12-21T11:19:03.000Z"
        ]
        for (k, v) in overrides { base[k] = v }
        return base
    }

    // MARK: - The real shape

    func testDecodesTheRealResponseShape() throws {
        let data = json([
            "fuel": "E10", "area": "london", "warning": NSNull(), "typical_ppl": 147.9,
            "data_fetched_at": "2026-12-29T15:33:54.630Z",
            "stations": [station(), station(["node_id": "def456", "name": "gulf", "brand": "gulf"])]
        ])
        let prices = try FuelDataDecoding.prices(from: data, kind: .e10)
        XCTAssertEqual(prices.kind, .e10)
        XCTAssertEqual(prices.stations.count, 2)
        XCTAssertEqual(prices.typical, 147.9)
        XCTAssertFalse(prices.isStale)
        XCTAssertNotNil(prices.fetched)
        XCTAssertEqual(prices.stations[0].name, "Shell Cobham")
        XCTAssertEqual(prices.stations[0].address, "M25 Junction 9/10, Cobham")
        XCTAssertEqual(prices.stations[1].name, "Gulf")
    }

    func testNonNullWarningMarksTheWholeAnswerStale() throws {
        let data = json(["warning": "prices may be delayed", "stations": [station()]])
        let prices = try FuelDataDecoding.prices(from: data, kind: .e10)
        XCTAssertTrue(prices.isStale)
    }

    func testExplicitNullWarningIsNotStale() throws {
        let data = json(["warning": NSNull(), "stations": [station()]])
        let prices = try FuelDataDecoding.prices(from: data, kind: .e10)
        XCTAssertFalse(prices.isStale)
    }

    func testAMissingWarningKeyIsNotStale() throws {
        let data = json(["stations": [station()]])
        let prices = try FuelDataDecoding.prices(from: data, kind: .e10)
        XCTAssertFalse(prices.isStale)
    }

    // MARK: - One bad station doesn't fail the batch

    func testOneBadStationIsDroppedNotFatal() throws {
        let data = json([
            "stations": [
                station(),
                station(["node_id": "impossible-price", "price_ppl": 999.0]),
                station(["node_id": "no-coordinates", "latitude": NSNull()]),
                station(["node_id": "too-cheap", "price_ppl": 1.0]),
            ]
        ])
        let prices = try FuelDataDecoding.prices(from: data, kind: .e10)
        XCTAssertEqual(prices.stations.count, 1)
        XCTAssertEqual(prices.stations[0].id, "abc123")
    }

    func testPriceAtTheBoundaryOfThePlausibleRangeIsKept() throws {
        let data = json(["stations": [station(["price_ppl": 80.0]), station(["node_id": "x", "price_ppl": 350.0])]])
        let prices = try FuelDataDecoding.prices(from: data, kind: .e10)
        XCTAssertEqual(prices.stations.count, 2)
    }

    // MARK: - Error shapes

    func testAnErrorBodyThrows() {
        let data = json(["error": "fuel is required"])
        XCTAssertThrowsError(try FuelDataDecoding.prices(from: data, kind: .e10)) { error in
            XCTAssertEqual(error as? FuelDataError, .serverError("fuel is required"))
        }
    }

    func testAnEnabledOnlyBodyWithNoStationsThrowsRatherThanReadingAsEmpty() {
        let data = json(["enabled": true])
        XCTAssertThrowsError(try FuelDataDecoding.prices(from: data, kind: .e10)) { error in
            XCTAssertEqual(error as? FuelDataError, .noStations)
        }
    }

    func testAnEmptyStationsArrayThrows() {
        let data = json(["enabled": true, "stations": []])
        XCTAssertThrowsError(try FuelDataDecoding.prices(from: data, kind: .e10)) { error in
            XCTAssertEqual(error as? FuelDataError, .noStations)
        }
    }

    func testUnparseableBodyThrowsDecode() {
        XCTAssertThrowsError(try FuelDataDecoding.prices(from: Data("not json".utf8), kind: .e10)) { error in
            XCTAssertEqual(error as? FuelDataError, .decode)
        }
    }
}

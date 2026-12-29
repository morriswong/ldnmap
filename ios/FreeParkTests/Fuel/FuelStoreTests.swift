import XCTest

final class FuelStoreTests: XCTestCase {
    private let base = FuelStore.liveBaseURL
    private let contentURL = FuelStore.weeklyPricesContentURL

    private func priceURL(_ kind: FuelKind = .e10) -> URL {
        var c = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "area", value: "london"), URLQueryItem(name: "fuel", value: kind.rawValue)]
        return c.url!
    }

    private func pricesJSON(price: Double = 140, warning: Any = NSNull()) -> Data {
        try! JSONSerialization.data(withJSONObject: [
            "fuel": "E10", "warning": warning, "typical_ppl": price,
            "data_fetched_at": "2026-12-29T15:33:54.630Z",
            "stations": [["node_id": "s1", "name": "Test Station", "latitude": 51.5, "longitude": -0.1, "price_ppl": price]]
        ])
    }

    private func makeStore(network: FuelNetworking, folder: URL = makeTempCacheFolder(),
                            now: @escaping @Sendable () -> Date = { Date() }) -> FuelStore {
        FuelStore(network: network, cacheFolder: folder, now: now, baseURL: base, contentURL: contentURL)
    }

    // MARK: - Stale fallback

    func testANetworkFailureFallsBackToTheLastGoodAnswerMarkedStale() async throws {
        let net = FakeFuelNetwork()
        await net.set(priceURL(), data: pricesJSON(price: 140))
        let clock = TestClock()
        let folder = makeTempCacheFolder()
        let store = makeStore(network: net, folder: folder, now: { clock.now() })

        let first = try await store.prices(.e10)
        XCTAssertFalse(first.isStale)

        await net.set(priceURL(), [.failure(FakeFuelNetwork.Offline())])
        clock.advance(by: 60 * 60 * 24)   // one day later: still well within the 3-day window
        let fallback = try await store.prices(.e10)
        XCTAssertTrue(fallback.isStale)
        XCTAssertEqual(fallback.stations.first?.id, "s1")
    }

    func testAFallbackOlderThanThreeDaysThrowsInstead() async throws {
        let net = FakeFuelNetwork()
        await net.set(priceURL(), data: pricesJSON())
        let clock = TestClock()
        let store = makeStore(network: net, now: { clock.now() })
        _ = try await store.prices(.e10)

        await net.set(priceURL(), [.failure(FakeFuelNetwork.Offline())])
        clock.advance(by: 60 * 60 * 24 * 3 + 60)   // just past 3 days
        do {
            _ = try await store.prices(.e10)
            XCTFail("a saved copy over three days old must not be served")
        } catch { }
    }

    func testNoSavedCopyAtAllRethrowsTheNetworkError() async {
        let net = FakeFuelNetwork()
        await net.set(priceURL(), [.failure(FakeFuelNetwork.Offline())])
        let store = makeStore(network: net)
        do {
            _ = try await store.prices(.e10)
            XCTFail()
        } catch is FakeFuelNetwork.Offline { } catch { XCTFail("wrong error: \(error)") }
    }

    func testAServerErrorBodyAlsoFallsBackToASavedCopy() async throws {
        let net = FakeFuelNetwork()
        await net.set(priceURL(), data: pricesJSON())
        let store = makeStore(network: net)
        _ = try await store.prices(.e10)

        await net.set(priceURL(), json: ["error": "fuel is required"], status: 400)
        let fallback = try await store.prices(.e10)
        XCTAssertTrue(fallback.isStale)
    }

    // MARK: - Cancellation

    func testCancellationPropagatesRatherThanFallingBackToCache() async throws {
        let net = FakeFuelNetwork()
        await net.set(priceURL(), data: pricesJSON())
        let store = makeStore(network: net)
        _ = try await store.prices(.e10)   // seed a good, fresh fallback

        await net.set(priceURL(), [.failure(CancellationError())])
        do {
            _ = try await store.prices(.e10)
            XCTFail("a cancellation must not be masked by a cache fallback")
        } catch is CancellationError { } catch { XCTFail("wrong error: \(error)") }
    }

    // MARK: - Weekly prices: network / saved / bundle fallback chain

    private func contentJSON(url: String) -> Data {
        try! JSONSerialization.data(withJSONObject: [
            "details": ["attachments": [
                ["title": "Weekly road fuel prices (CSV) 2018 to 2026", "url": url],
            ]]
        ])
    }

    private func weeklyCSV(rows: Int = 60) -> Data {
        var lines = ["Date,Petrol,Diesel"]
        for i in 0..<rows { lines.append(String(format: "0%d/01/2020,120.%d,123.%d", 1 + i % 9, i % 10, i % 10)) }
        return Data(("\u{FEFF}" + lines.joined(separator: "\r\n")).utf8)
    }

    func testWeeksFetchesTheContentAPIThenTheCSVItPointsTo() async throws {
        let csvURL = "https://assets.publishing.service.gov.uk/media/1/current.csv"
        let net = FakeFuelNetwork()
        await net.set(contentURL, data: contentJSON(url: csvURL))
        await net.set(URL(string: csvURL)!, data: weeklyCSV())
        let store = makeStore(network: net)

        let weeks = try await store.weeks()
        XCTAssertGreaterThanOrEqual(weeks.count, 50)
    }

    func testAFreshSavedCopySkipsTheNetworkEntirely() async throws {
        let csvURL = "https://assets.publishing.service.gov.uk/media/1/current.csv"
        let net = FakeFuelNetwork()
        await net.set(contentURL, data: contentJSON(url: csvURL))
        await net.set(URL(string: csvURL)!, data: weeklyCSV())
        let clock = TestClock()
        let store = makeStore(network: net, now: { clock.now() })
        _ = try await store.weeks()

        clock.advance(by: 60 * 60 * 6)   // six hours: within the 12-hour freshness window
        _ = try await store.weeks()
        let count = await net.callCount(contentURL)
        XCTAssertEqual(count, 1, "a fresh saved copy shouldn't touch the network again")
    }

    func testANetworkFailureFallsBackToASavedCopyOfAnyAge() async throws {
        let csvURL = "https://assets.publishing.service.gov.uk/media/1/current.csv"
        let net = FakeFuelNetwork()
        await net.set(contentURL, data: contentJSON(url: csvURL))
        await net.set(URL(string: csvURL)!, data: weeklyCSV())
        let clock = TestClock()
        let store = makeStore(network: net, now: { clock.now() })
        _ = try await store.weeks()

        await net.set(contentURL, [.failure(FakeFuelNetwork.Offline())])
        clock.advance(by: 60 * 60 * 24 * 30)   // a month later: no 3-day-style limit for weekly prices
        let weeks = try await store.weeks()
        XCTAssertGreaterThanOrEqual(weeks.count, 50)
    }

    func testNoSavedCopyFallsBackToTheBundledFile() async throws {
        let net = FakeFuelNetwork()
        await net.set(contentURL, [.failure(FakeFuelNetwork.Offline())])
        let store = makeStore(network: net)
        let weeks = try await store.weeks()
        XCTAssertGreaterThanOrEqual(weeks.count, 50, "the bundled data/fuel/weekly.csv should have been used")
    }

    func testAttachmentHostedOffTheGovernmentAssetHostFailsTheFetchNotJustTheParse() async throws {
        let net = FakeFuelNetwork()
        await net.set(contentURL, data: contentJSON(url: "https://evil.example.com/current.csv"))
        let store = makeStore(network: net)
        let weeks = try await store.weeks()   // falls back to the bundle instead of trusting the host
        XCTAssertGreaterThanOrEqual(weeks.count, 50)
        let evilCalls = await net.callCount(URL(string: "https://evil.example.com/current.csv")!)
        XCTAssertEqual(evilCalls, 0, "a disallowed host must never be fetched")
    }
}

import CoreLocation
import XCTest

/// Helpers to build the tile JSON tools/tile_parking.py writes ({"s": [...]}), matching the
/// properties parseStreets()/StreetFeature expect.
private func streetFeature(_ n: Int, name: String = "Test Street", zone: String = "A",
                            rule: String = "x:A", cls: Int = 4,
                            coords: [[Double]] = [[-0.1, 51.5], [-0.11, 51.51]]) -> [String: Any] {
    ["type": "Feature",
     "properties": ["name": name, "zone": zone, "rule": rule, "cls": cls, "n": n] as [String: Any],
     "geometry": ["type": "LineString", "coordinates": coords]]
}
private func tileBody(_ streets: [[String: Any]]) -> Any { ["s": streets, "k": [], "m": []] }

final class ParkingStreetTileTests: XCTestCase {
    private let base = ParkingStore.liveBaseURL

    /// A box whose two tile keys both belong to one borough, used by most of these tests.
    private let twoTileIndex: [String: Any] = ["lng": 1, "lat": 1, "b": ["hf": ["0_0", "1_0"]]]
    private let box = GeoBox(west: 0, south: 0, east: 1.5, north: 0.5)   // -> "0_0", "1_0"

    private func makeStore(network: FakeParkingNetwork, folder: URL = makeTempCacheFolder(),
                            clock: TestClock = TestClock()) -> ParkingStore {
        ParkingStore(network: network, cacheFolder: folder, now: { clock.now() })
    }

    // MARK: - Dedupe

    func testAStreetSpanningTwoTilesComesBackOnce() async throws {
        let net = FakeParkingNetwork()
        await net.set(base.appendingPathComponent("tiles.json"), json: twoTileIndex)
        // n: 1 only in tile 0_0, n: 5 (the street crossing the boundary) in both, n: 2 only in 1_0.
        await net.set(base.appendingPathComponent("hf/t/0_0.json"),
                      json: tileBody([streetFeature(1), streetFeature(5)]))
        await net.set(base.appendingPathComponent("hf/t/1_0.json"),
                      json: tileBody([streetFeature(5), streetFeature(2)]))

        let streets = try await makeStore(network: net).streets(in: box)
        XCTAssertEqual(Set(streets.map(\.id)), ["hf:1", "hf:2", "hf:5"])
        XCTAssertEqual(streets.count, 3, "the shared street (n: 5) must appear once, not twice")
    }

    // MARK: - The site's 200-with-index.html for a missing path

    func testAnHTMLAnswerIsNeverTakenAsAnEmptyTile() async {
        let net = FakeParkingNetwork()
        await net.set(base.appendingPathComponent("tiles.json"), json: twoTileIndex)
        await net.set(base.appendingPathComponent("hf/t/0_0.json"), [.html])
        await net.set(base.appendingPathComponent("hf/t/1_0.json"),
                      json: tileBody([streetFeature(1)]))

        do {
            _ = try await makeStore(network: net).streets(in: box)
            XCTFail("an HTML 200 for a tile must surface as a failure, not an empty street list")
        } catch {
            // expected: the bad tile must not be silently treated as "no streets here"
        }
    }

    // MARK: - Partial failure, then a retry that only re-fetches what failed

    func testAFailedTileIsRetriedWithoutRefetchingTheOneThatSucceeded() async throws {
        let net = FakeParkingNetwork()
        let okURL = base.appendingPathComponent("hf/t/0_0.json")
        let badURL = base.appendingPathComponent("hf/t/1_0.json")
        await net.set(base.appendingPathComponent("tiles.json"), json: twoTileIndex)
        await net.set(okURL, json: tileBody([streetFeature(1)]))
        await net.set(badURL, [.failure(FakeParkingNetwork.Offline())])

        let store = makeStore(network: net)

        do {
            _ = try await store.streets(in: box)
            XCTFail("one tile failing should surface as an error")
        } catch let error as StreetsIncomplete {
            XCTAssertEqual(error.streets.map(\.id), ["hf:1"], "the tile that loaded isn't lost with the other")
            XCTAssertEqual(error.missing, 1)
        }
        let okCallsAfterFirst = await net.callCount(okURL)
        XCTAssertEqual(okCallsAfterFirst, 1)

        // Now the previously-bad tile starts answering.
        await net.set(badURL, json: tileBody([streetFeature(2)]))
        let streets = try await store.streets(in: box)
        XCTAssertEqual(Set(streets.map(\.id)), ["hf:1", "hf:2"])

        // The tile that already succeeded must not have been asked for again.
        let okCallsAfterRetry = await net.callCount(okURL)
        XCTAssertEqual(okCallsAfterRetry, 1, "the tile that already loaded shouldn't be refetched")
        let badCalls = await net.callCount(badURL)
        XCTAssertEqual(badCalls, 2, "only the failed tile is retried")
    }

    // MARK: - Disk cache: staleness, offline fallback, corruption

    /// One tile saved as `name`, then four days pass: a new store on the same folder finds an old copy.
    private func agedStore(_ net: FakeParkingNetwork, name: String) async throws -> ParkingStore {
        await net.set(base.appendingPathComponent("tiles.json"), json: ["lng": 1, "lat": 1, "b": ["hf": ["0_0"]]] as [String: Any])
        await net.set(tile, json: tileBody([streetFeature(1, name: name)]))
        let folder = makeTempCacheFolder(), clock = TestClock()
        _ = try await makeStore(network: net, folder: folder, clock: clock).streets(in: oneTile)
        clock.advance(by: 60 * 60 * 24 * 4)
        return makeStore(network: net, folder: folder, clock: clock)
    }
    private var tile: URL { base.appendingPathComponent("hf/t/0_0.json") }
    private let oneTile = GeoBox(west: 0, south: 0, east: 0.5, north: 0.5)   // -> "0_0" only

    func testAnOldTileShowsAtOnceThenItsNewerCopyFollows() async throws {
        let net = FakeParkingNetwork()
        let store = try await agedStore(net, name: "Old Street")
        await net.set(tile, json: tileBody([streetFeature(1, name: "New Street")]))
        await net.hold()

        var seen: [String?] = []
        for try await update in store.streetUpdates(in: oneTile) {
            XCTAssertTrue(update.isComplete)
            seen.append(update.streets.first?.name)
            await net.release()     // only once the old copy is in hand: showing it never waited for the network
        }
        XCTAssertEqual(seen, ["Old Street", "New Street"])
        let again = try await store.streets(in: oneTile)
        XCTAssertEqual(again.first?.name, "New Street")
        let calls = await net.callCount(tile)
        XCTAssertEqual(calls, 2)
    }

    func testARefreshThatBringsNothingNewSaysNothing() async throws {
        let net = FakeParkingNetwork()
        let store = try await agedStore(net, name: "Same Street")
        var updates = 0
        for try await _ in store.streetUpdates(in: oneTile) { updates += 1 }
        XCTAssertEqual(updates, 1, "the same streets again would only make the map draw them again")
        for try await _ in store.streetUpdates(in: oneTile) { updates += 1 }
        XCTAssertEqual(updates, 2)
        let calls = await net.callCount(tile)
        XCTAssertEqual(calls, 2, "it counts as fresh once it's been checked")
    }

    func testAFailedRefreshIsNotTriedAgainStraightAway() async throws {
        let net = FakeParkingNetwork()
        let store = try await agedStore(net, name: "Cached Street")
        await net.set(tile, [.html])
        for _ in 0..<3 {
            for try await update in store.streetUpdates(in: oneTile) { XCTAssertEqual(update.streets.first?.name, "Cached Street") }
        }
        let calls = await net.callCount(tile)
        XCTAssertEqual(calls, 2)
    }

    func testTilesShowAsTheyArrive() async throws {
        let net = FakeParkingNetwork()
        await net.set(base.appendingPathComponent("tiles.json"), json: twoTileIndex)
        await net.set(base.appendingPathComponent("hf/t/0_0.json"), json: tileBody([streetFeature(1)]))
        await net.set(base.appendingPathComponent("hf/t/1_0.json"), json: tileBody([streetFeature(2)]))
        let store = makeStore(network: net)
        _ = try await store.streets(in: oneTile)     // 0_0 is on the phone
        await net.hold()

        var seen: [[String]] = []
        for try await update in store.streetUpdates(in: box) {
            seen.append(update.streets.map(\.id).sorted())
            XCTAssertEqual(update.isComplete, seen.count == 2)
            await net.release()
        }
        XCTAssertEqual(seen, [["hf:1"], ["hf:1", "hf:2"]])
    }

    func testAStaleTileIsServedFromCacheWhenOffline() async throws {
        let net = FakeParkingNetwork()
        let url = base.appendingPathComponent("hf/t/0_0.json")
        let singleTileIndex: [String: Any] = ["lng": 1, "lat": 1, "b": ["hf": ["0_0"]]]
        await net.set(base.appendingPathComponent("tiles.json"), json: singleTileIndex)
        await net.set(url, json: tileBody([streetFeature(1, name: "Cached Street")]))

        let folder = makeTempCacheFolder()
        let clock = TestClock()
        let box0 = GeoBox(west: 0, south: 0, east: 0.5, north: 0.5)

        _ = try await makeStore(network: net, folder: folder, clock: clock).streets(in: box0)

        // Past freshness, and now offline: the stale cached copy should still be served.
        clock.advance(by: 60 * 60 * 24 * 4)
        await net.set(url, [.failure(FakeParkingNetwork.Offline())])
        let streets = try await makeStore(network: net, folder: folder, clock: clock).streets(in: box0)
        XCTAssertEqual(streets.first?.name, "Cached Street")
    }

    func testACorruptCacheFileIsRefetchedRatherThanServedBroken() async throws {
        let net = FakeParkingNetwork()
        let url = base.appendingPathComponent("hf/t/0_0.json")
        let singleTileIndex: [String: Any] = ["lng": 1, "lat": 1, "b": ["hf": ["0_0"]]]
        await net.set(base.appendingPathComponent("tiles.json"), json: singleTileIndex)
        await net.set(url, json: tileBody([streetFeature(1, name: "First Street")]))

        let folder = makeTempCacheFolder()
        let box0 = GeoBox(west: 0, south: 0, east: 0.5, north: 0.5)
        _ = try await makeStore(network: net, folder: folder).streets(in: box0)

        // Corrupt the tile's cache file (not the tiles.json index's), whatever its internal name.
        let dataFiles = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "data" && $0.lastPathComponent != "tiles.data" }
        XCTAssertEqual(dataFiles.count, 1)
        try Data("not valid json at all {{{".utf8).write(to: dataFiles[0])

        await net.set(url, json: tileBody([streetFeature(1, name: "Refetched Street")]))
        let streets = try await makeStore(network: net, folder: folder).streets(in: box0)
        XCTAssertEqual(streets.first?.name, "Refetched Street")
        let refetchCalls = await net.callCount(url)
        XCTAssertEqual(refetchCalls, 2, "the corrupt copy must be refetched, not retried silently")
    }
}

import CoreLocation
import XCTest

final class FuelModelTests: XCTestCase {
    // MARK: - Newest request wins

    @MainActor
    func testNewestRequestWinsEvenWhenAnswersArriveOutOfOrder() async {
        let data = FakeFuelData()
        // Started first but answers slowly; started second but answers almost at once.
        data.queuePrices(.e5, delayNanos: 150_000_000, .success(fuelPricesFixture(.e5, typical: 150)))
        data.queuePrices(.diesel, delayNanos: 2_000_000, .success(fuelPricesFixture(.diesel, typical: 160)))
        let model = FuelModel(data: data)

        let first = Task { await model.choose(.e5) }
        while data.callCount(.e5) == 0 { await Task.yield() }     // `async let` alone doesn't promise which starts first
        await model.choose(.diesel)
        await first.value

        XCTAssertEqual(model.prices?.kind, .diesel, "the later request should win even though it answered first")
    }

    // MARK: - Switching fuel

    @MainActor
    func testSwitchingFuelClearsOldPricesImmediately() async {
        let data = FakeFuelData()
        data.queuePrices(.diesel, .success(fuelPricesFixture(.diesel)))
        let model = FuelModel(data: data, kind: .diesel)
        await model.load()
        XCTAssertNotNil(model.prices)

        // Switch to a fuel whose answer is slow: the diesel prices must not linger under the new name.
        data.queuePrices(.e5, delayNanos: 100_000_000, .success(fuelPricesFixture(.e5)))
        let task = Task { await model.choose(.e5) }
        try? await Task.sleep(nanoseconds: 10_000_000)   // give `choose` time to clear prices and start loading
        XCTAssertNil(model.prices, "the previous fuel's prices must not be shown under the new fuel's name")
        await task.value
        XCTAssertEqual(model.prices?.kind, .e5)
    }

    // MARK: - Refresh throttling

    @MainActor
    func testRefreshOnlyReloadsAfterTenMinutes() async {
        let data = FakeFuelData()
        data.queuePrices(.e10, .success(fuelPricesFixture(.e10)))
        let clock = TestClock()
        let model = FuelModel(data: data, kind: .e10, now: { clock.now() })
        await model.load()
        XCTAssertEqual(data.callCount(.e10), 1)

        clock.advance(by: 60 * 5)   // five minutes: too soon
        await model.refresh()
        XCTAssertEqual(data.callCount(.e10), 1)

        data.queuePrices(.e10, .success(fuelPricesFixture(.e10)))
        clock.advance(by: 60 * 6)   // eleven minutes since the load: due for a refresh
        await model.refresh()
        XCTAssertEqual(data.callCount(.e10), 2)
    }

    @MainActor
    func testOldPricesAreLookedForAgainTheNextTime() async {
        let data = FakeFuelData()
        let fresh = fuelPricesFixture(.e10)
        let old = FuelPrices(kind: .e10, stations: fresh.stations, typical: fresh.typical, fetched: nil, isStale: true)
        data.queuePrices(.e10, .success(old))
        data.queuePrices(.e10, .success(fresh))
        let clock = TestClock()
        let model = FuelModel(data: data, kind: .e10, now: { clock.now() })
        await model.load()
        XCTAssertEqual(model.prices?.isStale, true)

        clock.advance(by: 30)       // the signal's back
        await model.refresh()
        XCTAssertEqual(model.prices?.isStale, false)

        clock.advance(by: 30)
        await model.refresh()
        XCTAssertEqual(data.callCount(.e10), 2, "fresh ones are left alone for ten minutes")
    }

    @MainActor
    func testRefreshAlwaysLoadsWhenNothingHasLoadedYet() async {
        let data = FakeFuelData()
        data.queuePrices(.e10, .success(fuelPricesFixture(.e10)))
        let model = FuelModel(data: data, kind: .e10)
        await model.refresh()
        XCTAssertEqual(data.callCount(.e10), 1)
        XCTAssertNotNil(model.prices)
    }

    // MARK: - Deselecting a station that's gone

    @MainActor
    func testASelectedStationNoLongerInTheListIsDeselected() async {
        let data = FakeFuelData()
        data.queuePrices(.e10, .success(fuelPricesFixture(.e10, stationCount: 2)))
        let model = FuelModel(data: data, kind: .e10)
        await model.load()
        model.selectedID = "s0"
        XCTAssertNotNil(model.selected)

        let withoutS0 = FuelPrices(kind: .e10, stations: [
            FuelStation(id: "s9", name: "Other", brand: nil, address: nil, postcode: nil, borough: nil,
                        latitude: 51.5, longitude: -0.1, pence: 140, updated: nil)
        ], typical: 140, fetched: nil, isStale: false)
        data.queuePrices(.e10, .success(withoutS0))
        await model.load()
        XCTAssertNil(model.selectedID, "a station missing from the fresh list must be deselected")
    }

    @MainActor
    func testASelectedStationStillInTheListSurvivesAReload() async {
        let data = FakeFuelData()
        data.queuePrices(.e10, .success(fuelPricesFixture(.e10, stationCount: 2)))
        let model = FuelModel(data: data, kind: .e10)
        await model.load()
        model.selectedID = "s0"

        data.queuePrices(.e10, .success(fuelPricesFixture(.e10, stationCount: 2)))
        await model.load()
        XCTAssertEqual(model.selectedID, "s0")
    }

    // MARK: - FuelLevel edges

    func testFuelLevelHasNoTypicalPriceToCompareAgainst() {
        XCTAssertEqual(FuelLevel(140, typical: nil), .typical)
    }

    func testFuelLevelAtExactlyTheLowMarginCountsAsLow() {
        XCTAssertEqual(FuelLevel(137, typical: 140), .low)   // 140 - 3
    }

    func testFuelLevelAtExactlyTheHighMarginCountsAsHigh() {
        XCTAssertEqual(FuelLevel(143, typical: 140), .high)   // 140 + 3
    }

    func testFuelLevelJustInsideTheMarginCountsAsTypical() {
        XCTAssertEqual(FuelLevel(137.1, typical: 140), .typical)
        XCTAssertEqual(FuelLevel(142.9, typical: 140), .typical)
    }

    // MARK: - inView

    @MainActor
    func testInViewIsEmptyWithNoBoxYet() async {
        let data = FakeFuelData()
        data.queuePrices(.e10, .success(fuelPricesFixture(.e10, stationCount: 3)))
        let model = FuelModel(data: data, kind: .e10)
        await model.load()
        XCTAssertTrue(model.inView.isEmpty)
    }

    @MainActor
    func testInViewIsFilteredToTheBoxAndSortedCheapestFirst() async {
        let data = FakeFuelData()
        let stations = [
            FuelStation(id: "far", name: "Far", brand: nil, address: nil, postcode: nil, borough: nil,
                        latitude: 52.0, longitude: -0.1, pence: 120, updated: nil),
            FuelStation(id: "near-dear", name: "Near dear", brand: nil, address: nil, postcode: nil, borough: nil,
                        latitude: 51.50, longitude: -0.10, pence: 150, updated: nil),
            FuelStation(id: "near-cheap", name: "Near cheap", brand: nil, address: nil, postcode: nil, borough: nil,
                        latitude: 51.51, longitude: -0.11, pence: 130, updated: nil),
        ]
        data.queuePrices(.e10, .success(FuelPrices(kind: .e10, stations: stations, typical: 140, fetched: nil, isStale: false)))
        let model = FuelModel(data: data, kind: .e10)
        await model.load()
        model.mapMoved(to: GeoBox(west: -0.2, south: 51.4, east: 0.0, north: 51.6))
        XCTAssertEqual(model.inView.map(\.id), ["near-cheap", "near-dear"])
    }
}

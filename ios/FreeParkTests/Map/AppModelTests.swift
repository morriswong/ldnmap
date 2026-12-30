import CoreLocation
import MapKit
import Observation
import XCTest

/// What the model loads for the map, and when it says so.
@MainActor final class AppModelTests: XCTestCase {
    /// Camden's bays are in every build, and so are its streets here.
    private let bloomsbury = CLLocationCoordinate2D(latitude: 51.5225, longitude: -0.139)
    private func box(_ width: Double) -> GeoBox {
        GeoBox(west: bloomsbury.longitude - width / 2, south: bloomsbury.latitude - width / 2,
               east: bloomsbury.longitude + width / 2, north: bloomsbury.latitude + width / 2)
    }

    func testBaysOnlyShowCloseInAndStreetsAreColouredByThemBefore() async {
        let model = AppModel(rules: RulesEngine(), data: CamdenData())
        model.pick(ParkingMoment(day: 2, minutes: 600))
        await model.mapMoved(to: box(0.012))
        XCTAssertTrue(model.bays.isEmpty)
        XCTAssertFalse(model.streets.isEmpty)

        let known = model.streets.filter { !$0.isRedRoute }.map { model.bayStatuses(on: $0) }
        XCTAssertFalse(known.contains(nil), "Camden's bays are known, so no street goes by its zone alone")
        XCTAssertTrue(known.contains([.permit]))
        XCTAssertTrue(known.contains([.ctrl, .permit]), "some streets have both, and mustn't be shown as one")
        XCTAssertTrue(model.hasMixedStreets)

        // A street's card still counts its bays, though they aren't drawn yet.
        let mixed = model.streets.filter { model.bayStatuses(on: $0) == [.ctrl, .permit] }
        XCTAssertTrue(mixed.contains {
            model.selection = .street($0, at: $0.lines[0][0])
            return model.card?.bayCounts.isEmpty == false
        })

        await model.mapMoved(to: box(0.005))
        XCTAssertFalse(model.bays.isEmpty)
        XCTAssertFalse(model.hasMixedStreets)
    }

    func testATurnedMapIsJudgedByItsWidthNotTheBoxAroundIt() async {
        let model = AppModel(rules: RulesEngine(), data: CamdenData())
        await model.mapMoved(to: box(0.012), width: 0.005)
        XCTAssertFalse(model.bays.isEmpty)
    }

    func testLoadingIsOnlyMentionedWhenItTakesAMoment() async throws {
        let model = AppModel(rules: DevRules(), data: CamdenData(delay: 0.9))
        let load = Task { await model.mapMoved(to: box(0.012)) }
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertFalse(model.isLoadingStreets)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(model.isLoadingStreets)
        await load.value
        XCTAssertFalse(model.isLoadingStreets)

        let quick = AppModel(rules: DevRules(), data: CamdenData())
        await quick.mapMoved(to: box(0.012))
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertFalse(quick.isLoadingStreets)
    }

    // MARK: Loading as it arrives, and only when it's needed

    func testStreetsShowAsTheyArriveWithTheirOwnBaysKnown() async throws {
        let all = try await CamdenData().streets(in: BaysByStreet.wholeTiles(box(0.012)))
        let data = SteppedData(), model = AppModel(rules: RulesEngine(), data: data)
        model.pick(ParkingMoment(day: 2, minutes: 600))
        let load = Task { await model.mapMoved(to: box(0.012)) }
        await data.waitForLoads(1)

        data.send(Array(all.prefix(all.count / 2)), isComplete: false)
        await wait { model.streets.count == all.count / 2 }
        XCTAssertTrue(model.streets.contains { model.bayStatuses(on: $0) == [.permit] }, "coloured by their bays from the first")

        data.send(all, missing: 1)
        await wait { model.streets.count == all.count }
        XCTAssertNotNil(model.loadError, "a missing tile mustn't look like no restrictions")
        XCTAssertFalse(model.isLoadingStreets, "though newer copies may still be on their way")
        data.finish()
        await load.value

        // What's missing is asked for again when the map next stops, and not all the way through a move.
        await model.mapMoved(to: box(0.012), isMoving: true)
        XCTAssertEqual(data.loads, 1)
        let again = Task { await model.mapMoved(to: box(0.012)) }
        await data.waitForLoads(2)
        data.send(all)
        data.finish()
        await again.value
        XCTAssertNil(model.loadError)
    }

    func testASmallMoveLoadsNothingAndALongOneLoadsAheadOfTheEdge() async {
        let data = CamdenData(), model = AppModel(rules: DevRules(), data: data)
        // In the middle of a tile, so there's room on every side.
        func at(_ tiles: Double) -> GeoBox {
            let west = -0.135 + tiles * 0.015
            return GeoBox(west: west + 0.006, south: 51.524, east: west + 0.009, north: 51.526)
        }
        await model.mapMoved(to: at(0))
        XCTAssertEqual(data.loads, 1)
        let bays = model.bays.count
        XCTAssertGreaterThan(bays, 0)

        await model.mapMoved(to: at(0.02))
        await model.mapMoved(to: at(0.02), isMoving: true)
        XCTAssertEqual(data.loads, 1)
        XCTAssertEqual(model.bays.count, bays)

        await model.mapMoved(to: at(0.35), isMoving: true)     // not at the edge of its tile yet
        XCTAssertEqual(data.loads, 2)
        await model.mapMoved(to: at(0.35))
        XCTAssertEqual(data.loads, 2, "stopping there has nothing to add")

        // Zooming out past streets clears them only once the map is still.
        await model.mapMoved(to: box(0.05), isMoving: true)
        XCTAssertFalse(model.streets.isEmpty)
        await model.mapMoved(to: box(0.05))
        XCTAssertTrue(model.streets.isEmpty)
        XCTAssertTrue(model.bays.isEmpty)
        XCTAssertEqual(data.loads, 2)
    }

    func testAnOlderLoadNeverReplacesANewerOne() async throws {
        let some = try await CamdenData().streets(in: box(0.012))
        let data = SteppedData(), model = AppModel(rules: DevRules(), data: data)
        let first = Task { await model.mapMoved(to: box(0.012)) }
        await data.waitForLoads(1)
        let old = data.newest
        let far = GeoBox(west: -0.18, south: 51.55, east: -0.17, north: 51.56)
        let second = Task { await model.mapMoved(to: far) }
        await data.waitForLoads(2)
        old?.yield(StreetsUpdate(streets: some, missing: 0, isComplete: true))
        await first.value
        XCTAssertTrue(model.streets.isEmpty)
        data.send([some[0]])
        data.finish()
        await second.value
        XCTAssertEqual(model.streets.map(\.id), [some[0].id])
    }

    func testAMinuteThatChangesNoStatusLeavesTheMapAlone() {
        let model = AppModel(rules: DevRules(), data: CamdenData())     // its statuses change on the hour
        model.pick(ParkingMoment(day: 2, minutes: 600))
        let told = Told()
        withObservationTracking { _ = model.statuses } onChange: { told.isTold = true }
        model.pick(ParkingMoment(day: 2, minutes: 601))
        XCTAssertFalse(told.isTold)
        XCTAssertEqual(model.moment.minutes, 601)
        model.pick(ParkingMoment(day: 2, minutes: 660))
        XCTAssertTrue(told.isTold)
    }
    private final class Told: @unchecked Sendable { var isTold = false }

    private func wait(_ isDone: () -> Bool) async {
        for _ in 0..<200 where !isDone() { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(isDone())
    }

    /// The card is kept between reads, so it has to follow everything it's made from.
    func testAStreetsCardFollowsTheTimeAndItsBays() async throws {
        let rules = RulesEngine(), model = AppModel(rules: rules, data: CamdenData())
        let daytime = ParkingMoment(day: 2, minutes: 600), night = ParkingMoment(day: 2, minutes: 1380)
        model.pick(daytime)
        await model.mapMoved(to: box(0.012))
        let paid = try XCTUnwrap(model.streets.first { model.bayStatuses(on: $0) == [.ctrl] })
        model.selection = .street(paid, at: paid.lines[0][0])
        let card = try XCTUnwrap(model.card)
        XCTAssertEqual(card.status, .ctrl)
        XCTAssertEqual(model.card, card)
        model.pick(night)
        XCTAssertEqual(model.card?.status, model.bayStatuses(on: paid)?.first)
        XCTAssertNotEqual(model.card, card)
        model.pick(daytime)
        XCTAssertEqual(model.card, card)
        await model.mapMoved(to: box(0.05))     // too far out, so its bays are put away
        XCTAssertEqual(model.card, card, "the open street is the same one, with the same bays")
    }

    /// Its zone would say "Pay to park".
    func testAnOpenStreetKeepsItsBaysAnswerWhenTheMapMovesOn() async throws {
        let model = AppModel(rules: RulesEngine(), data: CamdenData())
        model.pick(ParkingMoment(day: 2, minutes: 600))
        await model.mapMoved(to: box(0.012))
        let statuses = model.statuses
        let permit = try XCTUnwrap(model.streets.first { model.bayStatuses(on: $0) == [.permit] && statuses[$0.ruleKey] == .ctrl })
        let paid = try XCTUnwrap(model.streets.first { model.bayStatuses(on: $0) == [.ctrl] })
        model.selection = .street(permit, at: permit.lines[0][0])
        let card = try XCTUnwrap(model.card)
        XCTAssertEqual(card.status, .permit)

        await model.mapMoved(to: GeoBox(west: -0.18, south: 51.55, east: -0.17, north: 51.56))
        XCTAssertEqual(model.card, card)
        model.pick(ParkingMoment(day: 2, minutes: 1380))     // and it still follows the time
        XCTAssertNotEqual(model.card, card)
        model.pick(ParkingMoment(day: 2, minutes: 600))
        XCTAssertEqual(model.card, card)

        // Another street gets its own answer, not the last one's.
        await model.mapMoved(to: box(0.012))
        model.selection = .street(paid, at: paid.lines[0][0])
        XCTAssertEqual(model.card?.status, .ctrl)
    }

    func testCongestionNoteOnlyInsideTheZone() {
        let rules = RulesEngine()
        let model = AppModel(rules: rules, data: CamdenData())
        model.pick(ParkingMoment(day: 2, minutes: 600))
        XCTAssertNotNil(model.congestionNote(at: CLLocationCoordinate2D(latitude: 51.5136, longitude: -0.1340)))
        XCTAssertEqual(model.congestionNote(at: CLLocationCoordinate2D(latitude: 51.5136, longitude: -0.1340)), rules.congestionLine(for: model.moment))
        XCTAssertNil(model.congestionNote(at: CLLocationCoordinate2D(latitude: 51.5556, longitude: -0.1746)))
    }

    func testWholeTilesReachTheEdgesAndNoFurther() throws {
        let grid = try XCTUnwrap(BayStore.index)
        let b = GeoBox(west: grid.lng * -9.5, south: grid.lat * 5152.5, east: grid.lng * -8.5, north: grid.lat * 5152.7)
        let whole = BaysByStreet.wholeTiles(b)
        XCTAssertEqual(whole.west, grid.lng * -10, accuracy: 1e-6)
        XCTAssertEqual(whole.east, grid.lng * -8, accuracy: 1e-6)
        XCTAssertEqual(whole.south, grid.lat * 5152, accuracy: 1e-6)
        XCTAssertEqual(whole.north, grid.lat * 5153, accuracy: 1e-6)
        XCTAssertLessThan(whole.east, grid.lng * -8)
    }
}

/// The map tests' real streets with the app's real bays, as slowly as asked.
private final class CamdenData: ParkingDataProviding, @unchecked Sendable {
    private let real = DevParkingData()
    private let delay: Double
    /// How many times the map has asked for streets.
    private(set) var loads = 0
    init(delay: Double = 0) { self.delay = delay }
    func loadZones() async throws -> [ZoneFeature] { try await real.loadZones() }
    func loadCongestionZone() async throws -> [[[CLLocationCoordinate2D]]] { [] }
    func streets(in box: GeoBox) async throws -> [StreetFeature] {
        loads += 1
        if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
        return try await real.streets(in: box).filter { $0.borough == "camden" }
    }
    func bays(in box: GeoBox) async -> [BayFeature] { await BayStore.shared.bays(in: box) }
}

/// Streets that arrive when the test says so.
@MainActor private final class SteppedData: ParkingDataProviding {
    private var streams: [AsyncThrowingStream<StreetsUpdate, Error>.Continuation] = []
    var loads: Int { streams.count }
    var newest: AsyncThrowingStream<StreetsUpdate, Error>.Continuation? { streams.last }

    func waitForLoads(_ n: Int) async {
        for _ in 0..<200 where streams.count < n { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(streams.count, n)
    }
    func send(_ streets: [StreetFeature], missing: Int = 0, isComplete: Bool = true) {
        newest?.yield(StreetsUpdate(streets: streets, missing: missing, isComplete: isComplete))
    }
    func finish() { newest?.finish() }

    nonisolated func loadZones() async throws -> [ZoneFeature] { [] }
    nonisolated func loadCongestionZone() async throws -> [[[CLLocationCoordinate2D]]] { [] }
    nonisolated func streets(in box: GeoBox) async throws -> [StreetFeature] { [] }
    nonisolated func bays(in box: GeoBox) async -> [BayFeature] { await BayStore.shared.bays(in: box) }
    nonisolated func streetUpdates(in box: GeoBox) -> AsyncThrowingStream<StreetsUpdate, Error> {
        AsyncThrowingStream { continuation in Task { @MainActor in self.streams.append(continuation) } }
    }
}

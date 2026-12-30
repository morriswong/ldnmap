import CoreLocation
import MapKit
import XCTest

private let home = CLLocationCoordinate2D(latitude: 51.5000, longitude: -0.1300)

/// 1 km north, then 1 km east.
private func plan(from s: CLLocationCoordinate2D = home, name: String = "A", time: TimeInterval = 600) -> RoutePlan {
    let corner = s.moved(1000, towards: 0)
    return RoutePlan(name: name, expectedTime: time, coordinates: [s, corner, corner.moved(1000, towards: 90)],
                     legs: [("", 0), ("Turn right onto Left Lane", 1000), ("Arrive at the destination", 1000)])
}

@MainActor private final class FakeFinder: RouteFinding {
    var answers: [[RoutePlan]] = []
    var asked = 0
    var held: CheckedContinuation<Void, Never>?
    var holdsNext = false
    func routes(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D) async throws -> [RoutePlan] {
        asked += 1
        let mine = answers.isEmpty ? nil : answers.removeFirst()
        if holdsNext { holdsNext = false; await withCheckedContinuation { held = $0 } }
        guard let mine else { throw URLError(.notConnectedToInternet) }
        return mine
    }
    var nameHeld: CheckedContinuation<Void, Never>?
    var holdsName = false
    func name(of c: CLLocationCoordinate2D) async -> (title: String, subtitle: String?)? {
        if holdsName { holdsName = false; await withCheckedContinuation { nameHeld = $0 } }
        return ("1 Test Street", nil)
    }
}
@MainActor private final class FakeLocation: DriveLocating {
    var onFix: ((DriveFix) -> Void)?
    var error: Error?
    var isOn = false
    func current() async throws -> CLLocationCoordinate2D { if let error { throw error }; return home }
    func start() { isOn = true }
    func stop() { isOn = false }
    func at(_ c: CLLocationCoordinate2D, accuracy: Double = 5) { onFix?(DriveFix(coordinate: c, accuracy: accuracy, speed: 10, course: nil)) }
}
@MainActor private final class FakeVoice: DriveSpeaking {
    var said: [String] = []
    func say(_ text: String) { said.append(text) }
    func stop() {}
}

@MainActor final class NavigatorTests: XCTestCase {
    private var finder: FakeFinder!, location: FakeLocation!, voice: FakeVoice!, nav: Navigator!
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() async throws {
        finder = FakeFinder(); location = FakeLocation(); voice = FakeVoice()
        nav = Navigator(finder: finder, location: location, voice: voice, now: { [unowned self] in clock })
    }
    private func settle() async { for _ in 0..<20 { await Task.yield() } }
    private func drive() async {
        finder.answers = [[plan(), plan(name: "B")]]
        await nav.pick(home.moved(1000, towards: 0).moved(1000, towards: 90))
        await nav.findRoutes()
        nav.start()
    }

    func testPickingAPlaceNamesItAndFindsRoutes() async {
        finder.answers = [[plan(), plan(name: "B")]]
        await nav.pick(home)
        XCTAssertEqual(nav.place?.title, "1 Test Street")
        await nav.findRoutes()
        XCTAssertEqual(nav.phase, .routes)
        nav.choose(nav.routes[1].id)
        nav.start()
        XCTAssertEqual(nav.selected?.name, "B")
        XCTAssertTrue(location.isOn)
    }

    func testOneTapDriveStartsOrSaysWhyNot() async {
        finder.answers = [[plan()]]
        await nav.drive(to: home.moved(1000, towards: 0), title: "Test Street")
        XCTAssertEqual(nav.phase, .driving)
        nav.end()
        await nav.drive(to: home, title: "Test Street")     // no connection this time
        XCTAssertEqual(nav.phase, .place)
        XCTAssertNotNil(nav.error)
    }

    func testTheQuickestRouteIsFirstAndPicked() async {
        finder.answers = [[plan(name: "Slow", time: 900), plan(name: "Quick", time: 500)]]
        await nav.directions(to: home.moved(1000, towards: 0), title: "Test Street")
        XCTAssertEqual(nav.routes.map(\.name), ["Quick", "Slow"])
        XCTAssertEqual(nav.selected?.name, "Quick")
    }

    func testARerouteTakesTheQuickestToo() async {
        await drive()
        let off = home.moved(300, towards: 270)
        finder.answers = [[plan(from: off, name: "Slow", time: 900), plan(from: off, name: "Quick", time: 500)]]
        for _ in 0..<3 { location.at(off) }
        await settle()
        XCTAssertEqual(nav.selected?.name, "Quick")
    }

    func testTheMapIsOnlyForTheRouteUntilArriving() async {
        finder.answers = [[plan()]]; finder.holdsNext = true
        await nav.pick(home, title: "Test Street")
        XCTAssertFalse(nav.isGuiding)
        let t = Task { await nav.findRoutes() }
        await settle()
        XCTAssertTrue(nav.isGuiding, "while finding")
        finder.held?.resume(); await t.value
        XCTAssertTrue(nav.isGuiding)
        nav.stepBack()
        XCTAssertFalse(nav.isGuiding)
        XCTAssertEqual(nav.phase, .place)
    }

    func testRoutesClosedWhileTheyWereBeingFoundStayClosed() async {
        finder.answers = [[plan()]]; finder.holdsNext = true
        await nav.pick(home, title: "Test Street")
        let t = Task { await nav.findRoutes() }
        await settle()
        nav.stepBack()
        finder.held?.resume(); await t.value
        XCTAssertEqual(nav.phase, .place)
        XCTAssertFalse(nav.isGuiding)
        XCTAssertTrue(nav.routes.isEmpty)
    }

    func testAPinsAddressStillShowsWhenItsRoutesWereAskedForFirst() async {
        finder.answers = [[plan()]]; finder.holdsName = true
        let t = Task { await nav.pick(home) }
        await settle()
        await nav.findRoutes()
        XCTAssertEqual(nav.place?.title, "Dropped pin")
        finder.nameHeld?.resume()
        await t.value
        XCTAssertEqual(nav.phase, .routes)
        XCTAssertEqual(nav.place?.title, "1 Test Street")
    }

    func testAnAddressForAnEarlierPinIsDropped() async {
        finder.holdsName = true
        let t = Task { await nav.pick(home) }
        await settle()
        await nav.pick(home.moved(500, towards: 0), title: "Other Street")
        finder.nameHeld?.resume()
        await t.value
        XCTAssertEqual(nav.place?.title, "Other Street")
    }

    func testAOneTapDriveNeverSetsOffToAnotherPlacePickedMeanwhile() async {
        finder.answers = [[plan(name: "First")], [plan(name: "Second")]]; finder.holdsNext = true
        let t = Task { await nav.drive(to: home.moved(1000, towards: 0), title: "First Street") }
        await settle()
        await nav.pick(home.moved(500, towards: 0), title: "Second Street")
        await nav.findRoutes()
        finder.held?.resume()
        await t.value
        XCTAssertEqual(nav.phase, .routes)
        XCTAssertEqual(nav.selected?.name, "Second")
        XCTAssertFalse(location.isOn)
    }

    func testARouteThatArrivesAfterTheSheetClosedIsDropped() async {
        finder.answers = [[plan()]]; finder.holdsNext = true
        await nav.pick(home)
        let t = Task { await nav.findRoutes() }
        await settle()
        nav.closePlace()
        finder.held?.resume()
        await t.value
        XCTAssertEqual(nav.phase, .idle)
        XCTAssertTrue(nav.routes.isEmpty)
    }

    func testRefusedLocationAndNoConnectionAreSaidPlainly() async {
        await nav.pick(home)
        location.error = DriveError.denied
        await nav.findRoutes()
        XCTAssertTrue(nav.isDenied)
        location.error = DriveError.tooVague
        await nav.findRoutes()
        XCTAssertTrue(nav.isDenied, "Settings is where it's put right")
        XCTAssertEqual(nav.error, "Directions need your exact location. Turn on Precise Location in Settings.")
        location.error = nil
        await nav.findRoutes()
        XCTAssertFalse(nav.isDenied)
        XCTAssertEqual(nav.error, "Couldn't get directions. Check your connection.")
        XCTAssertFalse(nav.isBusy)
    }

    func testTheTurnIsAtTheEndOfItsStep() async throws {
        await drive()
        location.at(home.moved(300, towards: 0))
        let p = try XCTUnwrap(nav.progress)
        XCTAssertEqual(p.instruction, "Turn right onto Left Lane")
        XCTAssertEqual(p.toTurn, 700, accuracy: 10)
        XCTAssertEqual(p.remaining, 1700, accuracy: 15)
        XCTAssertEqual(p.remainingTime, 510, accuracy: 8)
        location.at(home.moved(1000, towards: 0).moved(200, towards: 90))
        XCTAssertEqual(nav.progress?.instruction, "Arrive at the destination")
    }

    func testAWholeDriveIsSpokenOnceEachThenArrives() async {
        await drive()
        for m in stride(from: 0.0, through: 1000, by: 10) { location.at(home.moved(m, towards: 0)) }
        for m in stride(from: 10.0, through: 1000, by: 10) { location.at(home.moved(1000, towards: 0).moved(m, towards: 90)) }
        XCTAssertEqual(voice.said, ["Continue for 0.6 miles", "In half a mile, turn right onto Left Lane", "Turn right onto Left Lane",
                                    "Continue for 0.6 miles", "In half a mile, you will arrive", "You have arrived"])
        XCTAssertEqual(nav.phase, .arrived)
        XCTAssertFalse(location.isOn)
    }

    func testThreeFixesOffTheRouteFindANewOneButOneDoesNot() async {
        await drive()
        location.at(home.moved(300, towards: 0))
        let off = home.moved(300, towards: 0).moved(200, towards: 270)
        finder.answers = [[plan(from: off, name: "New")]]
        location.at(off); location.at(home.moved(320, towards: 0)); location.at(off); location.at(off)
        await settle()
        XCTAssertEqual(finder.asked, 1)
        location.at(off)
        await settle()
        XCTAssertEqual(finder.asked, 2)
        XCTAssertEqual(nav.selected?.name, "New")
        XCTAssertFalse(nav.isRerouting)
    }

    func testAFailedRerouteWaitsThenTriesAgain() async {
        await drive()
        let off = home.moved(300, towards: 270)
        for _ in 0..<6 { location.at(off); await settle() }
        XCTAssertEqual(finder.asked, 2)
        XCTAssertNotNil(nav.error)
        clock += 11
        finder.answers = [[plan(from: off, name: "New")]]
        location.at(off); await settle()
        XCTAssertEqual(nav.selected?.name, "New")
        XCTAssertNil(nav.error)
    }

    func testAFailedRerouteIsForgottenOnceBackOnTheRoute() async {
        await drive()
        for _ in 0..<3 { location.at(home.moved(300, towards: 270)) }
        await settle()
        XCTAssertNotNil(nav.error)
        location.at(home.moved(20, towards: 0))
        XCTAssertNil(nav.error)
        XCTAssertEqual(nav.phase, .driving)
    }

    /// Fixes at one spot, one a minute, each a few metres out.
    private func wait(_ minutes: Int, at c: CLLocationCoordinate2D, accuracy: Double = 5) async {
        for m in 0..<minutes {
            clock += 60
            location.at(c.moved(8, towards: Double(m * 90)), accuracy: accuracy)
            await settle()
        }
    }
    private let corner = home.moved(1000, towards: 0)

    func testADriveParkedJustShortEndsQuietly() async {
        await drive()
        let short = corner.moved(900, towards: 90)
        location.at(short)
        let said = voice.said
        await wait(14, at: short)
        XCTAssertEqual(nav.phase, .driving)
        await wait(3, at: short)
        XCTAssertEqual(nav.phase, .arrived)
        XCTAssertFalse(location.isOn)
        XCTAssertEqual(voice.said, said)
    }

    func testAQueueNeverEndsADrive() async {
        await drive()
        // Far from the place, however long it takes.
        await wait(60, at: corner.moved(700, towards: 90))
        XCTAssertEqual(nav.phase, .driving)
        // Close by, but creeping along.
        for m in stride(from: 860.0, through: 960, by: 20) { await wait(5, at: corner.moved(m, towards: 90)) }
        XCTAssertEqual(nav.phase, .driving)
        XCTAssertTrue(location.isOn)
    }

    func testAPlaceCloseByButALongDriveRoundIsNotParkedAt() async {
        // Over the railway from the place, with the bridge still a kilometre away.
        let across = home.moved(100, towards: 270)
        finder.answers = [[RoutePlan(name: "Round", expectedTime: 600, coordinates: [home, corner, corner.moved(100, towards: 270), across],
                                     legs: [("Turn left", 1000), ("Turn left", 100), ("Arrive at the destination", 1000)])]]
        await nav.pick(across, title: "Test Street")
        await nav.findRoutes()
        nav.start()
        await wait(60, at: home)
        XCTAssertEqual(nav.phase, .driving)
    }

    func testPoorFixesAreIgnoredAndMuteIsSilent() async {
        await drive()
        nav.isMuted = true
        location.at(home.moved(300, towards: 0))
        let before = nav.progress
        location.at(home.moved(900, towards: 180), accuracy: 1500)
        XCTAssertTrue(nav.hasWeakSignal)
        XCTAssertEqual(nav.progress, before)
        XCTAssertTrue(voice.said.isEmpty)
    }

    func testEndingStopsLocationAndALateRerouteCannotRestartIt() async {
        await drive()
        finder.answers = [[plan(name: "Late")]]; finder.holdsNext = true
        for _ in 0..<3 { location.at(home.moved(300, towards: 270)) }
        await settle()
        nav.end()
        finder.held?.resume()
        await settle()
        XCTAssertEqual(nav.phase, .idle)
        XCTAssertTrue(nav.routes.isEmpty)
        XCTAssertFalse(location.isOn)
    }

    func testARouteThatCrossesItselfKeepsItsPlace() {
        let a = home, b = a.moved(300, towards: 0), c = b.moved(300, towards: 90), d = c.moved(150, towards: 180)
        let loop = RoutePlan(name: "Loop", expectedTime: 60, coordinates: [a, b, c, d, d.moved(600, towards: 270)], legs: [("Go", 1350)])
        let crossing = a.moved(150, towards: 0)
        XCTAssertEqual(loop.position(of: crossing, last: 140)!.along, 150, accuracy: 5)
        XCTAssertEqual(loop.position(of: crossing, last: 1000)!.along, 1050, accuracy: 10)
    }

    func testWordsAndIcons() {
        XCTAssertEqual(RoadDistance.short(30), "30 yd")
        XCTAssertEqual(RoadDistance.short(200), "200 yd")
        XCTAssertEqual(RoadDistance.short(1609), "1.0 mi")
        XCTAssertEqual(RoadDistance.spoken(400), "a quarter of a mile")
        XCTAssertEqual(TurnIcon.name(for: "Turn right onto Left Lane"), "arrow.turn.up.right")
        XCTAssertEqual(TurnIcon.name(for: "Bear left onto Euston Road"), "arrow.up.left")
        XCTAssertEqual(DriveText.duration(3900), "1 hr 5 min")
    }

    func testALongPressDropsThePinAndRoutesSurviveAStrayTap() async {
        let model = AppModel(rules: DevRules(), data: DevParkingData())
        let map = MKMapView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let coordinator = ParkingMapView.Coordinator(model: model, navigator: nav)
        finder.answers = [[plan(), plan(name: "B")]]
        coordinator.pressed(at: home)
        await settle()
        coordinator.applyNavigation(to: map)
        XCTAssertEqual(map.annotations.filter { $0 is DestinationPin }.count, 1)
        await nav.findRoutes()
        coordinator.applyNavigation(to: map)
        XCTAssertEqual(map.overlays.compactMap { ($0 as? RouteLine)?.kind }, [.alternateCasing, .alternate, .casing, .line])
        coordinator.tapped(at: home, in: map)
        XCTAssertEqual(nav.phase, .routes)
        nav.closePlace()
        coordinator.applyNavigation(to: map)
        XCTAssertTrue(map.overlays.isEmpty)
        XCTAssertTrue(map.annotations.isEmpty)
    }
}

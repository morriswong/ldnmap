import CoreLocation
import Foundation
import Observation

struct DriveFix: Equatable {
    var coordinate: CLLocationCoordinate2D
    var accuracy: Double
    var speed: Double        // m/s, 0 when unknown
    var course: Double?      // degrees, nil when standing still
    static func == (a: Self, b: Self) -> Bool {
        a.coordinate.latitude == b.coordinate.latitude && a.coordinate.longitude == b.coordinate.longitude
            && a.accuracy == b.accuracy && a.speed == b.speed && a.course == b.course
    }
}

enum DriveError: Error {
    case denied, noLocation
    /// Precise Location is off, so where the phone is could be a mile or more out.
    case tooVague
}

@MainActor protocol DriveLocating: AnyObject {
    var onFix: ((DriveFix) -> Void)? { get set }
    func current() async throws -> CLLocationCoordinate2D
    func start()
    func stop()
}
@MainActor protocol RouteFinding: AnyObject {
    func routes(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D) async throws -> [RoutePlan]
    func name(of c: CLLocationCoordinate2D) async -> (title: String, subtitle: String?)?
}
@MainActor protocol DriveSpeaking: AnyObject {
    func say(_ text: String)
    func stop()
}

/// Picking a place, choosing a route and following it. Views read it; only its methods change it.
@MainActor @Observable final class Navigator {
    enum Phase { case idle, place, routes, driving, arrived }
    struct Place { var coordinate: CLLocationCoordinate2D; var title: String; var subtitle: String? }

    private(set) var phase = Phase.idle
    private(set) var place: Place?
    private(set) var routes: [RoutePlan] = []
    private(set) var selectedID: UUID?
    private(set) var isBusy = false
    private(set) var isDenied = false
    private(set) var error: String?
    /// Directions were asked for from another page (a street, a station, the parking list), so that's what's under them.
    private(set) var isDirect = false
    private(set) var progress: RouteProgress?
    private(set) var fix: DriveFix?
    private(set) var bearing = 0.0
    private(set) var isRerouting = false
    private(set) var hasWeakSignal = false
    /// The map keeps to the car until it's dragged away.
    var isFollowing = true
    var isMuted = false { didSet { if isMuted { voice.stop() } } }

    private let finder: RouteFinding
    private let location: DriveLocating
    private let voice: DriveSpeaking
    private let now: () -> Date
    private var seq = 0          // the newest request wins
    private var picks = 0        // which place it's about: finding its routes moves `seq` on, but not this
    private var announcer = DriveAnnouncer()
    private var strayFixes = 0
    private var furthest = 0.0
    private var lastReroute = Date.distantPast
    private var rest: (at: CLLocationCoordinate2D, since: Date)?     // where the car last stopped getting anywhere

    init(finder: RouteFinding, location: DriveLocating, voice: DriveSpeaking, now: @escaping () -> Date = Date.init) {
        self.finder = finder; self.location = location; self.voice = voice; self.now = now
        location.onFix = { [weak self] in self?.moved(to: $0) }
    }

    var selected: RoutePlan? { routes.first { $0.id == selectedID } }
    var showsSheet: Bool { phase == .place || phase == .routes }
    var isDriving: Bool { phase == .driving || phase == .arrived }
    /// Finding, choosing or following a route: the map is only for that, with no parking on it. It's back on arrival.
    var isGuiding: Bool { phase == .routes || phase == .driving || (phase == .place && (isBusy || error != nil)) }

    // MARK: Choosing

    /// `title` when it's already known (a street's card); otherwise the address is looked up.
    func pick(_ c: CLLocationCoordinate2D, title: String? = nil) async {
        guard !isDriving else { return }
        reset()
        place = Place(coordinate: c, title: title ?? "Dropped pin")
        phase = .place
        guard title == nil else { return }
        let mine = picks
        guard let found = await finder.name(of: c), mine == picks else { return }
        place?.title = found.title; place?.subtitle = found.subtitle
    }

    /// From another page, which is what closing the routes goes back to.
    func directions(to c: CLLocationCoordinate2D, title: String) async {
        await pick(c, title: title)
        guard place != nil else { return }     // on a drive
        isDirect = true
        await findRoutes()
    }

    func findRoutes() async {
        guard let place, showsSheet else { return }
        seq += 1
        let mine = seq
        isBusy = true; error = nil; isDenied = false
        do {
            let from = try await location.current()
            guard mine == seq else { return }
            let found = try await quickestFirst(from: from, to: place.coordinate)
            guard mine == seq else { return }
            if found.isEmpty { error = "No driving route found." } else {
                routes = found; selectedID = found[0].id; phase = .routes
            }
        } catch {
            guard mine == seq else { return }
            switch error {
            case DriveError.denied: isDenied = true; self.error = "Directions need your location. Turn it on in Settings."
            case DriveError.tooVague: isDenied = true; self.error = "Directions need your exact location. Turn on Precise Location in Settings."
            case DriveError.noLocation: self.error = "Couldn't find where you are. Try again outside or near a window."
            default: self.error = "Couldn't get directions. Check your connection."
            }
        }
        isBusy = false
    }

    private func quickestFirst(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D) async throws -> [RoutePlan] {
        try await finder.routes(from: from, to: to).sorted { $0.expectedTime < $1.expectedTime }
    }

    func choose(_ id: UUID) { if phase == .routes { selectedID = id } }

    /// Swiping the sheet away, or picking something else. Never ends a drive.
    func closePlace() { if showsSheet { reset() } }

    // MARK: Driving

    /// Straight off along the quickest route. If there isn't one, the place's page says why.
    func drive(to c: CLLocationCoordinate2D, title: String) async {
        guard !isDriving else { return }
        let mine = picks + 1     // the pick it's about to make
        await directions(to: c, title: title)
        guard mine == picks else { return }     // something else was picked meanwhile: its routes aren't these
        start()
    }

    func start() {
        guard phase == .routes, let plan = selected else { return }
        phase = .driving
        isFollowing = true; error = nil; rest = nil
        follow(plan)
        location.start()
    }

    func end() { reset() }

    /// Out of the routes, or a drive that's stopped short: back to the place's own page, or to the one that asked.
    func stepBack() {
        guard isGuiding else { return }
        guard !isDirect, let was = place else { return reset() }
        reset()
        place = was; phase = .place
    }

    private func follow(_ plan: RoutePlan) {
        routes = [plan]; selectedID = plan.id
        progress = plan.progress(at: 0)
        announcer = DriveAnnouncer(); strayFixes = 0; furthest = 0
    }

    private func reset() {
        seq += 1; picks += 1
        if isDriving { location.stop(); voice.stop() }
        phase = .idle; place = nil; isDirect = false; routes = []; selectedID = nil
        isBusy = false; isDenied = false; error = nil; progress = nil; fix = nil
        isRerouting = false; hasWeakSignal = false; isFollowing = true
        lastReroute = .distantPast; rest = nil
    }

    private func moved(to f: DriveFix) {
        guard phase == .driving, let plan = selected, let place else { return }
        guard f.accuracy >= 0, f.accuracy <= 100 else { hasWeakSignal = true; return }
        hasWeakSignal = false
        guard let at = plan.position(of: f.coordinate, last: fix == nil ? nil : progress?.along) else { return }
        fix = f
        bearing = f.course ?? at.bearing

        let straight = Self.metres(from: f.coordinate, to: place.coordinate)
        if straight < 30 || (at.offset < 45 && plan.length - at.along < 25) {
            phase = .arrived
            location.stop()
            say("You have arrived")
            return
        }

        if hasParked(at: f.coordinate, straight: straight, left: plan.length - at.along) {
            phase = .arrived      // unspoken: the driver has probably walked off with the phone
            location.stop()
            return
        }

        // Off the line, or going back along it, for three fixes running: not one stray reading.
        furthest = max(furthest, at.along)
        let isStray = at.offset > max(45, f.accuracy) || furthest - at.along > 100
        strayFixes = isStray ? strayFixes + 1 : 0
        if strayFixes >= 3 { reroute(from: f.coordinate, to: place.coordinate); return }
        guard !isStray, !isRerouting else { return }     // a wrong turn's next instruction isn't on this route
        if error != nil { error = nil }     // back on the route after all, so there's no new one to wait for
        let p = plan.progress(at: at.along)
        progress = p
        if let words = announcer.phrase(for: p, speed: f.speed) { say(words) }
    }

    /// Parked a little short, the car never reaches the place, and the drive would keep the phone's GPS on all day. A
    /// queue stands still too, so it has to be nearly there as well, and in one spot for longer than a queue would be:
    /// running on costs some battery, but ending in traffic would lose the driver their directions.
    private func hasParked(at c: CLLocationCoordinate2D, straight: Double, left: Double) -> Bool {
        guard let rest, Self.metres(from: c, to: rest.at) < 30 else { self.rest = (c, now()); return false }
        return straight < 150 && left < 500 && now().timeIntervalSince(rest.since) > 15 * 60
    }

    private static func metres(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D) -> Double {
        CLLocation(latitude: a.latitude, longitude: a.longitude).distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }

    private func reroute(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D) {
        guard !isRerouting, now().timeIntervalSince(lastReroute) > 10 else { return }
        isRerouting = true; lastReroute = now()
        seq += 1
        let mine = seq
        Task {
            let found = try? await quickestFirst(from: from, to: to).first
            guard mine == seq, phase == .driving else { return }
            isRerouting = false
            if let found { error = nil; follow(found) } else { error = "Couldn't find a new route yet. Trying again…" }
        }
    }

    private func say(_ s: String) { if !isMuted { voice.say(s) } }
}

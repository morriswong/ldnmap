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

enum DriveError: Error { case denied, noLocation }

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
    private var announcer = DriveAnnouncer()
    private var strayFixes = 0
    private var furthest = 0.0
    private var lastReroute = Date.distantPast

    init(finder: RouteFinding, location: DriveLocating, voice: DriveSpeaking, now: @escaping () -> Date = Date.init) {
        self.finder = finder; self.location = location; self.voice = voice; self.now = now
        location.onFix = { [weak self] in self?.moved(to: $0) }
    }

    var selected: RoutePlan? { routes.first { $0.id == selectedID } }
    var showsSheet: Bool { phase == .place || phase == .routes }
    var isDriving: Bool { phase == .driving || phase == .arrived }

    // MARK: Choosing

    /// `title` when it's already known (a street's card); otherwise the address is looked up.
    func pick(_ c: CLLocationCoordinate2D, title: String? = nil) async {
        guard !isDriving else { return }
        reset()
        place = Place(coordinate: c, title: title ?? "Dropped pin")
        phase = .place
        guard title == nil else { return }
        let mine = seq
        guard let found = await finder.name(of: c), mine == seq else { return }
        place?.title = found.title; place?.subtitle = found.subtitle
    }

    func findRoutes() async {
        guard let place, showsSheet else { return }
        seq += 1
        let mine = seq
        isBusy = true; error = nil; isDenied = false
        do {
            let from = try await location.current()
            guard mine == seq else { return }
            let found = try await finder.routes(from: from, to: place.coordinate)
            guard mine == seq else { return }
            if found.isEmpty { error = "No driving route found." } else {
                routes = found; selectedID = found[0].id; phase = .routes
            }
        } catch {
            guard mine == seq else { return }
            switch error {
            case DriveError.denied: isDenied = true; self.error = "Directions need your location. Turn it on in Settings."
            case DriveError.noLocation: self.error = "Couldn't find where you are. Try again outside or near a window."
            default: self.error = "Couldn't get directions. Check your connection."
            }
        }
        isBusy = false
    }

    func choose(_ id: UUID) { if phase == .routes { selectedID = id } }

    /// Swiping the sheet away, or picking something else. Never ends a drive.
    func closePlace() { if showsSheet { reset() } }

    // MARK: Driving

    /// Straight off along the quickest route. If there isn't one, the place's page says why.
    func drive(to c: CLLocationCoordinate2D, title: String) async {
        await pick(c, title: title)
        await findRoutes()
        start()
    }

    func start() {
        guard phase == .routes, let plan = selected else { return }
        phase = .driving
        isFollowing = true; error = nil
        follow(plan)
        location.start()
    }

    func end() { reset() }

    private func follow(_ plan: RoutePlan) {
        routes = [plan]; selectedID = plan.id
        progress = plan.progress(at: 0)
        announcer = DriveAnnouncer(); strayFixes = 0; furthest = 0
    }

    private func reset() {
        seq += 1
        if isDriving { location.stop(); voice.stop() }
        phase = .idle; place = nil; routes = []; selectedID = nil
        isBusy = false; isDenied = false; error = nil; progress = nil; fix = nil
        isRerouting = false; hasWeakSignal = false; isFollowing = true
        lastReroute = .distantPast
    }

    private func moved(to f: DriveFix) {
        guard phase == .driving, let plan = selected, let place else { return }
        guard f.accuracy >= 0, f.accuracy <= 100 else { hasWeakSignal = true; return }
        hasWeakSignal = false
        guard let at = plan.position(of: f.coordinate, last: fix == nil ? nil : progress?.along) else { return }
        fix = f
        bearing = f.course ?? at.bearing

        let straight = CLLocation(latitude: f.coordinate.latitude, longitude: f.coordinate.longitude)
            .distance(from: CLLocation(latitude: place.coordinate.latitude, longitude: place.coordinate.longitude))
        if straight < 30 || (at.offset < 45 && plan.length - at.along < 25) {
            phase = .arrived
            location.stop()
            say("You have arrived")
            return
        }

        // Off the line, or going back along it, for three fixes running: not one stray reading.
        furthest = max(furthest, at.along)
        let isStray = at.offset > max(45, f.accuracy) || furthest - at.along > 100
        strayFixes = isStray ? strayFixes + 1 : 0
        if strayFixes >= 3 { reroute(from: f.coordinate, to: place.coordinate); return }
        guard !isStray, !isRerouting else { return }     // a wrong turn's next instruction isn't on this route
        let p = plan.progress(at: at.along)
        progress = p
        if let words = announcer.phrase(for: p, speed: f.speed) { say(words) }
    }

    private func reroute(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D) {
        guard !isRerouting, now().timeIntervalSince(lastReroute) > 10 else { return }
        isRerouting = true; lastReroute = now()
        seq += 1
        let mine = seq
        Task {
            let found = try? await finder.routes(from: from, to: to).first
            guard mine == seq, phase == .driving else { return }
            isRerouting = false
            if let found { error = nil; follow(found) } else { error = "Couldn't find a new route yet. Trying again…" }
        }
    }

    private func say(_ s: String) { if !isMuted { voice.say(s) } }
}

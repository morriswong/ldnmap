import AVFoundation
import CoreLocation
import MapKit

/// Apple Maps' own routes and addresses.
@MainActor final class AppleRouteFinder: RouteFinding {
    func routes(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D) async throws -> [RoutePlan] {
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: from))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: to))
        request.transportType = .automobile
        request.requestsAlternateRoutes = true
        return try await MKDirections(request: request).calculate().routes.map { r in
            var line = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: r.polyline.pointCount)
            r.polyline.getCoordinates(&line, range: NSRange(location: 0, length: line.count))
            return RoutePlan(name: r.name, expectedTime: r.expectedTravelTime, hasTolls: r.hasTolls,
                             coordinates: line, legs: r.steps.map { ($0.instructions, $0.distance) })
        }
    }

    func name(of c: CLLocationCoordinate2D) async -> (title: String, subtitle: String?)? {
        guard let p = try? await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: c.latitude, longitude: c.longitude)).first
        else { return nil }
        let street = [p.subThoroughfare, p.thoroughfare].compactMap { $0 }.joined(separator: " ")
        guard let title = street.isEmpty ? p.name : street else { return nil }
        let rest = [p.subLocality ?? p.locality, p.postalCode].compactMap { $0 }.joined(separator: ", ")
        return (title, rest.isEmpty ? nil : rest)
    }
}

/// The phone's position: once for a route, then continuously for a drive, even with the screen locked.
@MainActor final class DriveLocation: NSObject, DriveLocating, CLLocationManagerDelegate {
    var onFix: ((DriveFix) -> Void)?
    private let manager = CLLocationManager()
    private var waiting: CheckedContinuation<CLLocationCoordinate2D, Error>?
    private var isDriving = false
    private var isAskingForExact = false

    override init() {
        super.init()
        manager.delegate = self
        manager.activityType = .automotiveNavigation
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.pausesLocationUpdatesAutomatically = false
    }

    func current() async throws -> CLLocationCoordinate2D {
        answer(.failure(CancellationError()))
        if manager.authorizationStatus.permissionState == .denied { throw DriveError.denied }
        if let l = manager.location, -l.timestamp.timeIntervalSinceNow < 20, (0..<100).contains(l.horizontalAccuracy) { return l.coordinate }
        return try await withCheckedThrowingContinuation {
            waiting = $0
            if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() } else { look() }
        }
    }

    /// With Precise Location off, the phone's place can be a mile or more out, so it asks for the exact one first.
    private func look() {
        guard manager.accuracyAuthorization == .reducedAccuracy else { manager.requestLocation(); return }
        guard !isAskingForExact else { return }
        isAskingForExact = true
        manager.requestTemporaryFullAccuracyAuthorization(withPurposeKey: "Directions") { @Sendable [weak self] _ in
            Task { @MainActor [weak self] in self?.wasAskedForExact() }
        }
    }

    private func wasAskedForExact() {
        isAskingForExact = false
        guard waiting != nil else { return }
        if manager.accuracyAuthorization == .reducedAccuracy { answer(.failure(DriveError.tooVague)) } else { manager.requestLocation() }
    }

    /// A place to start from, or to look for parking around, has to be on the right street or near it.
    nonisolated static func usable(_ l: CLLocation, isExact: Bool) -> Result<CLLocationCoordinate2D, Error> {
        guard isExact else { return .failure(DriveError.tooVague) }
        return (0...200).contains(l.horizontalAccuracy) ? .success(l.coordinate) : .failure(DriveError.noLocation)
    }

    func start() {
        isDriving = true
        if manager.accuracyAuthorization == .reducedAccuracy {
            manager.requestTemporaryFullAccuracyAuthorization(withPurposeKey: "Directions")
        }
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.startUpdatingLocation()
    }

    func stop() {
        isDriving = false
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
    }

    private func answer(_ r: Result<CLLocationCoordinate2D, Error>) {
        let w = waiting
        waiting = nil
        w?.resume(with: r)
    }

    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        Task { @MainActor in
            guard waiting != nil else { return }
            switch manager.authorizationStatus.permissionState {
            case .authorized: look()
            case .denied: answer(.failure(DriveError.denied))
            case .notDetermined: break
            }
        }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last else { return }
        Task { @MainActor in
            answer(Self.usable(l, isExact: manager.accuracyAuthorization == .fullAccuracy))
            guard isDriving else { return }
            onFix?(DriveFix(coordinate: l.coordinate, accuracy: l.horizontalAccuracy, speed: max(0, l.speed),
                            course: l.course >= 0 && l.speed > 1.5 ? l.course : nil))
        }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in answer(.failure(DriveError.noLocation)) }
    }
}

/// Spoken directions, turning music down while they play.
@MainActor final class DriveVoice: NSObject, DriveSpeaking, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()
    override init() { super.init(); synth.delegate = self }

    func say(_ text: String) {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? session.setActive(true)
        synth.stopSpeaking(at: .immediate)      // the newest instruction is the one that matters
        let words = AVSpeechUtterance(string: text)
        words.voice = AVSpeechSynthesisVoice(language: "en-GB")
        synth.speak(words)
    }

    func stop() { synth.stopSpeaking(at: .immediate); release() }

    private func release() {
        guard !synth.isSpeaking else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        Task { @MainActor in release() }
    }
    /// Cut off, by a mute or the drive's end: or the music would stay turned down.
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) {
        Task { @MainActor in release() }
    }
}

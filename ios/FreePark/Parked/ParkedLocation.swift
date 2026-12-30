import CoreLocation
import UIKit

/// `imprecise`: Precise Location is off, which only Settings can change. `tooVague`: it's on, and the reading was poor.
enum ParkedLocationError: Error { case denied, imprecise, tooVague, none }

@MainActor protocol ParkedLocating: AnyObject {
    func current() async throws -> CLLocationCoordinate2D
    /// Keeps the app going, if the phone is locked meanwhile, until what this returns is called.
    func stayAwake() -> @MainActor () -> Void
}
extension ParkedLocating { func stayAwake() -> @MainActor () -> Void { {} } }

/// iOS gives an app that's just been left about half a minute to finish what it was doing.
@MainActor private final class ExtraTime {
    private var id = UIBackgroundTaskIdentifier.invalid
    init() { id = UIApplication.shared.beginBackgroundTask(withName: "Saving where the car is") { [weak self] in self?.end() } }
    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

/// One careful reading of where the phone is: good enough to tell one bay from the next, or an error.
@MainActor final class ParkedLocation: NSObject, ParkedLocating, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var waiting: CheckedContinuation<CLLocationCoordinate2D, Error>?
    private var best: CLLocation?
    private var limit: Task<Void, Never>?

    override init() { super.init(); manager.delegate = self; manager.desiredAccuracy = kCLLocationAccuracyBest }

    func current() async throws -> CLLocationCoordinate2D {
        finish(.failure(CancellationError()))
        if manager.authorizationStatus.permissionState == .denied { throw ParkedLocationError.denied }
        return try await withCheckedThrowingContinuation {
            waiting = $0
            if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() } else { begin() }
        }
    }

    func stayAwake() -> @MainActor () -> Void {
        let time = ExtraTime()
        return { time.end() }
    }

    private func begin() {
        best = nil
        if manager.accuracyAuthorization == .reducedAccuracy { return finish(.failure(ParkedLocationError.imprecise)) }
        manager.startUpdatingLocation()
        limit = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            self?.settle()
        }
    }

    /// Time's up: the best reading, if it's any use.
    private func settle() {
        guard let best else { return finish(.failure(ParkedLocationError.none)) }
        finish(best.horizontalAccuracy <= 50 ? .success(best.coordinate) : .failure(ParkedLocationError.tooVague))
    }

    private func finish(_ r: Result<CLLocationCoordinate2D, Error>) {
        limit?.cancel(); limit = nil
        manager.stopUpdatingLocation()
        let w = waiting
        waiting = nil
        w?.resume(with: r)
    }

    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        Task { @MainActor in
            guard waiting != nil, limit == nil else { return }
            switch manager.authorizationStatus.permissionState {
            case .authorized: begin()
            case .denied: finish(.failure(ParkedLocationError.denied))
            case .notDetermined: break
            }
        }
    }
    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations found: [CLLocation]) {
        Task { @MainActor in
            for l in found where l.horizontalAccuracy >= 0 && -l.timestamp.timeIntervalSinceNow < 10 {
                if best == nil || l.horizontalAccuracy < best!.horizontalAccuracy { best = l }
            }
            if waiting != nil, let best, best.horizontalAccuracy <= 12 { finish(.success(best.coordinate)) }
        }
    }
    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {}   // it may yet find one; settle() decides
}

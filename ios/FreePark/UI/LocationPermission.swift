import CoreLocation
import Foundation
import Observation

/// What the Locate button can do right now.
enum LocationPermissionState: Equatable {
    case notDetermined
    case authorized
    case denied   // denied or restricted: only Settings can fix it
}

/// What a tap on the Locate button should do for a given permission state. A pure function so
/// the three branches are testable without a real CLLocationManager.
enum LocationTapAction: Equatable {
    case requestPermission
    case requestLocation
    case showSettingsAlert
}

extension LocationPermissionState {
    var tapAction: LocationTapAction {
        switch self {
        case .notDetermined: return .requestPermission
        case .authorized: return .requestLocation
        case .denied: return .showSettingsAlert
        }
    }
}

extension CLAuthorizationStatus {
    var permissionState: LocationPermissionState {
        switch self {
        case .notDetermined: return .notDetermined
        case .authorizedWhenInUse, .authorizedAlways: return .authorized
        case .denied, .restricted: return .denied
        @unknown default: return .denied
        }
    }
}

/// Asks for when-in-use permission only when the Locate button is tapped, then reports one
/// location and stops. It isn't sent anywhere; only directions (DriveLocation) send Apple the start of the route.
@MainActor @Observable final class LocationPermission: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private(set) var state: LocationPermissionState
    private(set) var isLocating = false
    /// When it was last found, so what depends on where the phone is looks again.
    private(set) var foundAt: Date?
    /// Locate was tapped with location off: the sheet says how to turn it on.
    var needsSettings = false
    /// Until there's an answer. Refused, it waits on, for location being turned on in Settings after all.
    private var onLocation: ((CLLocationCoordinate2D) -> Void)?

    override init() {
        state = manager.authorizationStatus.permissionState
        super.init()
        manager.delegate = self
    }

    /// Where the phone last was, without asking for anything: nil unless that's allowed already and still worth showing.
    var lastKnown: CLLocationCoordinate2D? { Self.lastKnown(to: manager) }

    static func lastKnown(to manager: CLLocationManager) -> CLLocationCoordinate2D? {
        guard manager.authorizationStatus.permissionState == .authorized, let last = manager.location, isUseful(last) else { return nil }
        return last.coordinate
    }

    /// Half an hour is a drive across town, and a kilometre is further than the map shows.
    nonisolated static func isUseful(_ l: CLLocation, now: Date = Date()) -> Bool {
        l.horizontalAccuracy >= 0 && l.horizontalAccuracy <= 1000 && now.timeIntervalSince(l.timestamp) < 30 * 60
    }

    /// The map goes where the phone is only if nobody has moved it, or picked another place, since that was asked.
    nonisolated static func isStillWanted(asked: Date, touched: Date?, hasNewPick: Bool, isDriving: Bool) -> Bool {
        !isDriving && !hasNewPick && (touched ?? .distantPast) <= asked
    }

    /// Finds where the phone is again, moving nothing. Only when that's allowed already.
    func refresh() { if state == .authorized, onLocation == nil { manager.requestLocation() } }

    /// Tap handler. `.denied` is not acted on here: the caller sets `needsSettings`.
    func locate(onLocation: @escaping (CLLocationCoordinate2D) -> Void) {
        self.onLocation = onLocation
        switch state.tapAction {
        case .requestPermission:
            manager.requestWhenInUseAuthorization()
        case .requestLocation:
            isLocating = true
            manager.requestLocation()
        case .showSettingsAlert:
            break
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            state = status.permissionState
            if state == .authorized, onLocation != nil {
                isLocating = true
                manager.requestLocation()
            } else if state == .denied {
                isLocating = false
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let c = locations.last?.coordinate else { return }
        Task { @MainActor in
            isLocating = false; foundAt = .now
            let tell = onLocation
            onLocation = nil      // told once: a later change in Settings mustn't move the map again
            tell?(c)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in isLocating = false; onLocation = nil }
    }
}

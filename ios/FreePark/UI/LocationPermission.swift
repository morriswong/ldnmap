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
    private var onLocation: ((CLLocationCoordinate2D) -> Void)?

    override init() {
        state = manager.authorizationStatus.permissionState
        super.init()
        manager.delegate = self
    }

    /// Tap handler. `.denied` is not acted on here: the caller shows the Settings alert.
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
            isLocating = false
            onLocation?(c)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in isLocating = false }
    }
}

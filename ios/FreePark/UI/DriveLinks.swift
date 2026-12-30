import CoreLocation
import Foundation

/// The three apps the website offers in navAppLinks (app.js). Apple Maps is always available;
/// Google Maps and Waze only show up when they're installed.
enum DriveApp: String, CaseIterable {
    case apple, google, waze

    var label: String {
        switch self {
        case .apple: return "Apple Maps"
        case .google: return "Google Maps"
        case .waze: return "Waze"
        }
    }

    /// The scheme to probe with `UIApplication.canOpenURL` to see if the app is installed.
    /// Apple Maps ships with iOS, so it needs no probe.
    var probeScheme: String? {
        switch self {
        case .apple: return nil
        case .google: return "comgooglemaps://"
        case .waze: return "waze://"
        }
    }

    /// The link to open, mirroring app.js's navAppLinks.
    func url(to c: CLLocationCoordinate2D) -> URL {
        let ll = String(format: "%.6f,%.6f", c.latitude, c.longitude)
        switch self {
        case .apple:
            return URL(string: "https://maps.apple.com/?daddr=\(ll)&dirflg=d")!
        case .google:
            return URL(string: "https://www.google.com/maps/dir/?api=1&destination=\(ll)&travelmode=driving")!
        case .waze:
            // Not navigate=yes: that starts the drive at once, with no chance to choose a route.
            return URL(string: "https://waze.com/ul?ll=\(ll)")!
        }
    }
}

extension DriveApp {
    /// Where the driver's last choice is kept, so the parking list opens the same one.
    static let key = "directionsApp"

    /// Apple Maps always; Google Maps and Waze only when `canOpen` reports them installed.
    static func installed(canOpen: (String) -> Bool) -> [DriveApp] { allCases.filter { $0.probeScheme.map(canOpen) ?? true } }

    /// Beside Directions: the apps someone chose to install come before the one every iPhone has.
    static func offered(_ installed: [DriveApp]) -> [DriveApp] { [.google, .waze, .apple].filter(installed.contains) }
}

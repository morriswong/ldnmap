import CoreLocation
import Foundation

/// One row of the "Drive here" list.
struct DriveLink: Identifiable, Equatable {
    let id: String       // the app's name, stable for a SwiftUI List row
    let label: String
    let url: URL
}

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
            return URL(string: "https://waze.com/ul?ll=\(ll)&navigate=yes")!
        }
    }
}

enum DriveLinks {
    /// Apple Maps always; Google Maps and Waze only when `canOpen` reports them installed.
    /// `canOpen` is injected so this stays testable without `UIApplication`.
    static func rows(to c: CLLocationCoordinate2D, canOpen: (String) -> Bool) -> [DriveLink] {
        DriveApp.allCases.compactMap { app in
            if let scheme = app.probeScheme, !canOpen(scheme) { return nil }
            return DriveLink(id: app.rawValue, label: app.label, url: app.url(to: c))
        }
    }
}

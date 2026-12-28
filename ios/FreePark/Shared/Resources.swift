import Foundation

private final class BundleMarker {}

extension Bundle {
    /// The bundle holding the rules and data: the app, or the test bundle when testing.
    static let freePark = Bundle(for: BundleMarker.self)
}

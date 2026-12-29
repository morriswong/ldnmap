import AppIntents
import Foundation

extension Notification.Name { static let parkHere = Notification.Name("parkHere") }

/// Siri, the Action button and Control Center. It opens the app, because iOS gives an app that only has
/// "While Using" access its location only then: the price of never tracking anyone in the background.
struct ParkHereIntent: AppIntent {
    static let title: LocalizedStringResource = "I’ve Parked"
    static let description = IntentDescription("Saves where your car is and tells you when to move it.")
    static let openAppWhenRun = true
    /// Kept until the app's screen is up to act on it.
    @MainActor static var isWaiting = false

    @MainActor func perform() async throws -> some IntentResult {
        Self.isWaiting = true
        NotificationCenter.default.post(name: .parkHere, object: nil)
        return .result()
    }
}

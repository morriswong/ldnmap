import AppIntents
import Foundation

/// Something asked for from outside the app, kept until its screen is up to act on it.
enum AskedFor {
    case park, findParking
    @MainActor private static var waiting: AskedFor?
    static let notice = Notification.Name("askedFor")

    @MainActor func ask() {
        Self.waiting = self
        NotificationCenter.default.post(name: Self.notice, object: nil)
    }
    @MainActor static func take() -> AskedFor? {
        defer { waiting = nil }
        return waiting
    }
}

/// Siri, the Action button and Control Center. It opens the app, because iOS gives an app that only has
/// "While Using" access its location only then: the price of never tracking anyone in the background.
/// Not offered for now: saving where the car is gets its own way in later. A shortcut or Action button already using it
/// still works.
struct ParkHereIntent: AppIntent {
    static let isDiscoverable = false
    static let title: LocalizedStringResource = "I’ve Parked"
    static let description = IntentDescription("Saves where your car is, so you can find it on the map.")
    static let openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult {
        AskedFor.park.ask()
        return .result()
    }
}

struct FindParkingIntent: AppIntent {
    static let title: LocalizedStringResource = "Find Parking Near Me"
    static let description = IntentDescription("Lists the closest streets you can park on right now.")
    static let openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult {
        AskedFor.findParking.ask()
        return .result()
    }
}

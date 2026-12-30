import AppIntents
import Foundation

/// Answered without opening the app.
struct WhenToMoveIntent: AppIntent {
    static let title: LocalizedStringResource = "When Do I Move My Car?"
    static let description = IntentDescription("Says when your parked car needs to move.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: IntentDialog(stringLiteral: Self.answer(ParkedCarStore().load(), now: Date())))
    }

    static func answer(_ car: ParkedCar?, now: Date) -> String {
        guard let car else { return "You haven’t saved a parking spot. Say “I’ve parked with CanPark” when you do." }
        guard car.deadline(after: now) != nil else {
            let detail = (car.detail(at: now) ?? (car.reminder == .off ? car.overdue(at: now) : nil)).map { " " + $0 } ?? ""
            return "\(car.place): \(car.headline(at: now)).\(detail) Check the sign on the street."
        }
        return "\(car.place): \(car.headline(at: now)). \(car.detail(at: now) ?? "") Always check the sign."
    }
}

struct CanParkShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: ParkHereIntent(), phrases: ["I’ve parked with \(.applicationName)", "I parked with \(.applicationName)", "Save my parking in \(.applicationName)"],
                    shortTitle: "I’ve Parked", systemImageName: "parkingsign.circle.fill")
        AppShortcut(intent: FindParkingIntent(), phrases: ["Find parking with \(.applicationName)", "Find parking near me with \(.applicationName)", "Where can I park with \(.applicationName)"],
                    shortTitle: "Find Parking", systemImageName: "parkingsign")
        AppShortcut(intent: WhenToMoveIntent(), phrases: ["When do I move my car with \(.applicationName)", "When does my parking end in \(.applicationName)"],
                    shortTitle: "When to Move", systemImageName: "clock.fill")
    }
    static let shortcutTileColor = ShortcutTileColor.yellow
}

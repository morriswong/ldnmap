import Foundation
import UserNotifications

/// The buttons on a reminder about one of the car's dates. They work without opening the app.
enum CarReminder {
    /// The lookup sees for itself when an MOT or tax is renewed, so those have no "I’ve renewed it".
    static func buttons(isOwn: Bool) -> String { isOwn ? "mycar.own" : "mycar.official" }

    enum Button: String {
        case renewed = "mycar.renewed", tomorrow = "mycar.tomorrow"
        var action: UNNotificationAction {
            switch self {
            // It changes what's saved, so not from a locked phone.
            case .renewed: UNNotificationAction(identifier: rawValue, title: "I’ve renewed it", options: .authenticationRequired)
            case .tomorrow: UNNotificationAction(identifier: rawValue, title: "Remind me tomorrow")
            }
        }
    }
    static var categories: Set<UNNotificationCategory> {
        [UNNotificationCategory(identifier: buttons(isOwn: true), actions: [Button.renewed.action, Button.tomorrow.action], intentIdentifiers: []),
         UNNotificationCategory(identifier: buttons(isOwn: false), actions: [Button.tomorrow.action], intentIdentifiers: [])]
    }

    @MainActor static func press(_ button: String, about: String?, mine: MyCarModel) async {
        guard let which = about.flatMap(CarDate.init) else { return }
        switch Button(rawValue: button) {
        case .renewed: await mine.renew(which)
        case .tomorrow: await mine.remindTomorrow(which)
        case nil: break     // a plain tap only opens the app
        }
    }
}

/// iOS tells one object about every press on a notification. It has to be there before the app has finished starting,
/// because a press can be what starts it.
final class CarReminderPresses: NSObject, UNUserNotificationCenterDelegate {
    static let shared = CarReminderPresses()
    @MainActor private var mine: MyCarModel?

    @MainActor func listen(for mine: MyCarModel) {
        self.mine = mine
        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().setNotificationCategories(CarReminder.categories)
    }

    // Not the async version: iOS can call that one off the main thread.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        let button = response.actionIdentifier, about = response.notification.request.content.userInfo["about"] as? String
        Task { @MainActor in
            if let mine { await CarReminder.press(button, about: about, mine: mine) }
            done()
        }
    }
}

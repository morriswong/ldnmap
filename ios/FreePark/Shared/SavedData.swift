import Foundation
import UserNotifications

/// Everything kept outside the keychain: settings, recent places, and the prices and streets saved for when there's no signal.
enum SavedData {
    static func clear(defaults: UserDefaults = .standard, domain: String? = Bundle.main.bundleIdentifier,
                      caches: URL? = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first) {
        // One at a time, so whatever is watching a setting hears about it.
        for key in (domain.flatMap(defaults.persistentDomain(forName:)) ?? [:]).keys { defaults.removeObject(forKey: key) }
        defaults.set(true, forKey: "hasLaunched")     // it isn't a new install, and the keychain has been cleared already
        // The folders stay, as they're in use. Only what's in them goes.
        for folder in ["ParkingData", "FuelData"] {
            guard let folder = caches?.appendingPathComponent(folder) else { continue }
            for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] { try? FileManager.default.removeItem(at: file) }
        }
        URLCache.shared.removeAllCachedResponses()
    }

    static func clearNotifications() {
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
    }
}

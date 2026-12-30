import ActivityKit
import Foundation
import UserNotifications
import WidgetKit

struct ParkedAlert: Equatable {
    let id: String; let date: Date; let title: String; let body: String
    /// The buttons under it, and what they're about (CarReminder).
    var buttons: String?, about: String?
}

enum ParkedAlertPlan {
    /// 30 and 10 minutes before each thing to act on, or at the time itself when it's sooner than that.
    static func alerts(for car: ParkedCar, now: Date) -> [ParkedAlert] {
        var out: [ParkedAlert] = []
        for step in car.reminders(after: now) {
            var times = [30.0, 10].map { step.date.addingTimeInterval(-$0 * 60) }.filter { $0 > now }
            if times.isEmpty { times = [step.date] }
            for t in times {
                out.append(ParkedAlert(id: "parked-\(out.count)", date: t, title: step.kind.title(ParkedText.when(step.date, from: t)),
                                       body: "\(car.place). \(step.kind.reason)"))
            }
        }
        return Array(out.prefix(40))    // iOS keeps 64 at most
    }
}

@MainActor protocol ParkedAlerting: AnyObject {
    /// Asks the first time. false: the driver has said no.
    func allow() async -> Bool
    func isDenied() async -> Bool
    func set(_ alerts: [ParkedAlert]) async
}

@MainActor final class ParkedNotifications: ParkedAlerting {
    private let centre = UNUserNotificationCenter.current()
    private let prefix: String      // each kind of alert replaces only its own

    init(prefix: String = "parked") { self.prefix = prefix }

    func allow() async -> Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment["UI_PREVIEW"] != nil { return true }   // no question over the pictures
        #endif
        return await ask()
    }
    private func ask() async -> Bool { (try? await centre.requestAuthorization(options: [.alert, .sound])) ?? false }
    func isDenied() async -> Bool { await centre.notificationSettings().authorizationStatus == .denied }

    func set(_ alerts: [ParkedAlert]) async {
        let ours = (0..<64).map { "\(prefix)-\($0)" }
        centre.removePendingNotificationRequests(withIdentifiers: ours)
        centre.removeDeliveredNotifications(withIdentifiers: ours)      // or "Move by 10am" stays up after it's been moved
        for a in alerts {
            let content = UNMutableNotificationContent()
            content.title = a.title; content.body = a.body; content.sound = .default
            if let buttons = a.buttons { content.categoryIdentifier = buttons }
            if let about = a.about { content.userInfo = ["about": about] }
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, a.date.timeIntervalSinceNow), repeats: false)
            try? await centre.add(UNNotificationRequest(identifier: a.id, content: content, trigger: trigger))
        }
    }
}

@MainActor protocol ParkedShowing: AnyObject {
    /// Brings the Lock Screen countdown and the widgets in line with the car, or its absence.
    func show(_ car: ParkedCar?) async
}

@MainActor final class ParkedLiveActivity: ParkedShowing {
    /// iOS ends a Live Activity after 8 hours, so one is only started for something sooner than that.
    static let reach: TimeInterval = 8 * 3600

    static func isWorthShowing(_ car: ParkedCar, now: Date) -> Bool {
        car.deadline(after: now).map { $0.date.timeIntervalSince(now) <= reach } ?? false
    }

    func show(_ car: ParkedCar?) async {
        WidgetCenter.shared.reloadAllTimelines()
        #if compiler(>=6.0)
        if #available(iOS 18, *) { ControlCenter.shared.reloadAllControls() }
        #endif
        let running = Activity<ParkedActivityAttributes>.activities
        let now = Date()
        guard let car, Self.isWorthShowing(car, now: now) else {
            for a in running { await a.end(nil, dismissalPolicy: .immediate) }
            return
        }
        let content = ActivityContent(state: ParkedActivityAttributes.ContentState(car: car), staleDate: car.deadline(after: now)?.date)
        let alive = running.filter { $0.activityState == .active || $0.activityState == .stale }
        if let first = alive.first {
            await first.update(content)
            for a in running where a.id != first.id { await a.end(nil, dismissalPolicy: .immediate) }
        } else if ActivityAuthorizationInfo().areActivitiesEnabled {
            for a in running { await a.end(nil, dismissalPolicy: .immediate) }
            _ = try? Activity.request(attributes: ParkedActivityAttributes(), content: content)
        }
    }
}

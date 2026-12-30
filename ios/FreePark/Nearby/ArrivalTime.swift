import Foundation

/// When the car would get there, for a list about later. A real date rather than a day and a time, so clock changes and
/// bank holidays are the right ones, and always in London's clock.
enum ArrivalTime {
    private static let london = ParkedText.london

    /// How far ahead a list can look.
    static func latest(from now: Date) -> Date { london.date(byAdding: .day, value: 7, to: now) ?? now.addingTimeInterval(7 * 86400) }

    /// Where "later" starts: the next half hour that's at least 15 minutes off.
    static func later(than now: Date) -> Date {
        Date(timeIntervalSince1970: ((now.timeIntervalSince1970 + 900) / 1800).rounded(.up) * 1800)
    }

    /// The next time it's the day and time picked for the map; nil when that's about now.
    static func next(_ moment: ParkingMoment, after now: Date) -> Date? {
        let c = london.dateComponents([.weekday, .hour, .minute], from: now)
        let since = (c.hour ?? 0) * 60 + (c.minute ?? 0) - moment.minutes
        if c.weekday == moment.day + 1, (0..<15).contains(since) { return nil }
        return london.nextDate(after: now, matching: DateComponents(hour: moment.minutes / 60, minute: moment.minutes % 60, weekday: moment.day + 1),
                               matchingPolicy: .nextTime)
    }

    /// "6pm today", "9am tomorrow", "9am Mon 4 Jan".
    static func words(_ date: Date, now: Date) -> String {
        let when = ParkedText.when(date, from: now)
        // Midnight belongs to the evening before it, as in ParkedText.
        let isMidnight = ParkedText.clock(date) == "midnight", day = isMidnight ? date.addingTimeInterval(-60) : date
        switch days(from: now, to: day) {
        case ...0: return isMidnight ? when : when + " today"
        case 1: return when
        default:
            let c = london.dateComponents([.day, .month], from: day)
            return when + " \(c.day ?? 0) " + london.shortMonthSymbols[(c.month ?? 1) - 1]
        }
    }

    /// When something changes during a stay. "Tomorrow" is the day after today, not after another day's arrival, so for
    /// those it's the day's name: "8:30am Fri".
    static func change(_ date: Date, arriving: Date, now: Date) -> String {
        guard days(from: now, to: arriving) > 0 else { return ParkedText.when(date, from: arriving) }
        let clock = ParkedText.clock(date), isMidnight = clock == "midnight"
        let day = isMidnight ? date.addingTimeInterval(-60) : date
        if days(from: arriving, to: day) <= 0 { return clock }
        return clock + (isMidnight ? " on " : " ") + london.shortWeekdaySymbols[london.component(.weekday, from: day) - 1]
    }

    private static func days(from a: Date, to b: Date) -> Int {
        london.dateComponents([.day], from: london.startOfDay(for: a), to: london.startOfDay(for: b)).day ?? 0
    }
}

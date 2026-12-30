import Foundation

/// What parking is like from some moment on. Shared by the app and its widgets.
enum ParkedKind: String, Codable, Sendable {
    case free, pay, permit, noParking, maxStay, check
    /// The driver's own time: a reminder they chose instead of the automatic one.
    case ticket

    /// The stay can't go on past this.
    var endsStay: Bool { self != .free && self != .pay }

    /// Something the council’s pay app doesn’t already tell the driver.
    var needsAction: Bool { self != .free && self != .maxStay }

    /// "Move by 8:30am tomorrow".
    func title(_ when: String) -> String {
        switch self {
        case .free: return "Pay until \(when)"     // what matters is that it isn’t free yet
        case .pay: return "Pay from \(when)"
        case .permit, .noParking, .maxStay: return "Move by \(when)"
        case .check: return "Check the sign by \(when)"
        case .ticket: return "Move by \(when)"
        }
    }
    /// "Permit holders only from 8:30am.": the same change said as a fact, for a driver who hasn't asked to be told to move.
    func fact(_ when: String) -> String {
        switch self {
        case .free: return "Free from \(when)."
        case .pay: return "Pay from \(when)."
        case .permit: return "Permit holders only from \(when)."
        case .noParking: return "No parking from \(when)."
        case .maxStay: return "The longest stay here ends at \(when)."
        case .check: return "The hours aren’t clear from \(when)."
        case .ticket: return "You chose \(when)."
        }
    }
    var reason: String {
        switch self {
        case .free: return "It’s free after that."
        case .pay: return "Paid hours start then."
        case .permit: return "It’s permit holders only after that."
        case .noParking: return "No parking after that."
        case .maxStay: return "That’s the longest stay allowed."
        case .check: return "The hours after that aren’t clear in the council’s data."
        case .ticket: return "That’s the time you chose."
        }
    }
    var symbol: String {
        switch self {
        case .free: return "checkmark.circle.fill"
        case .pay: return "sterlingsign.circle.fill"
        case .permit: return "person.text.rectangle.fill"
        case .noParking: return "nosign"
        case .maxStay, .ticket: return "clock.badge.exclamationmark.fill"
        case .check: return "questionmark.circle.fill"
        }
    }
}

struct ParkedStep: Codable, Hashable, Sendable {
    let date: Date
    let kind: ParkedKind
}

/// How CanPark reminds the driver: on its own, by their own time, or not at all.
enum ParkedReminder: Codable, Hashable, Sendable {
    case automatic
    case own(Date)
    case off
}

/// Where the car is and what happens there next. It stays on this phone.
struct ParkedCar: Codable, Hashable, Sendable {
    var latitude, longitude: Double
    var place: String
    var area: String?
    var parkedAt: Date
    var start: ParkedKind
    /// What the rules do next, in order; stops at the first one that ends the stay.
    var rules: [ParkedStep]
    var reminder: ParkedReminder = .automatic
    /// Match or event days have other hours here, and the app doesn't know their dates.
    var hasEventDays = false
    /// Saved the moment the phone knew where it was; the rules there are still to be looked up.
    var needsRules = false
    /// The driver said this is home, so nothing here asks them to move.
    var isHome = false
    /// Which bay, street or zone the rules are from (`ParkedSpot.key`), to carry on with the same one later.
    var rulesFrom: String?
    /// How far the rules were worked out, once that's past the first week.
    var rulesUntil: Date?

    init(latitude: Double, longitude: Double, place: String, area: String? = nil, parkedAt: Date, start: ParkedKind,
         rules: [ParkedStep], reminder: ParkedReminder = .automatic, hasEventDays: Bool = false, needsRules: Bool = false, isHome: Bool = false) {
        self.latitude = latitude; self.longitude = longitude; self.place = place; self.area = area
        self.parkedAt = parkedAt; self.start = start; self.rules = rules; self.reminder = reminder; self.hasEventDays = hasEventDays
        self.needsRules = needsRules; self.isHome = isHome
    }

    /// Kept only to read a car saved by a build with separate "ticket" and "alerts" settings.
    private enum CodingKeys: String, CodingKey {
        case latitude, longitude, place, area, parkedAt, start, rules, reminder, hasEventDays, needsRules, isHome, rulesFrom, rulesUntil, alertsOn, ticketEnds
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        latitude = try c.decode(Double.self, forKey: .latitude)
        longitude = try c.decode(Double.self, forKey: .longitude)
        place = try c.decode(String.self, forKey: .place)
        area = try c.decodeIfPresent(String.self, forKey: .area)
        parkedAt = try c.decode(Date.self, forKey: .parkedAt)
        start = try c.decode(ParkedKind.self, forKey: .start)
        rules = try c.decode([ParkedStep].self, forKey: .rules)
        hasEventDays = try c.decodeIfPresent(Bool.self, forKey: .hasEventDays) ?? false
        needsRules = try c.decodeIfPresent(Bool.self, forKey: .needsRules) ?? false
        isHome = try c.decodeIfPresent(Bool.self, forKey: .isHome) ?? false
        rulesFrom = try c.decodeIfPresent(String.self, forKey: .rulesFrom)
        rulesUntil = try c.decodeIfPresent(Date.self, forKey: .rulesUntil)
        if let reminder = try c.decodeIfPresent(ParkedReminder.self, forKey: .reminder) {
            self.reminder = reminder
        } else if let ticketEnds = try c.decodeIfPresent(Date.self, forKey: .ticketEnds) {
            reminder = .own(ticketEnds)
        } else if try c.decodeIfPresent(Bool.self, forKey: .alertsOn) == false {
            reminder = .off
        } else {
            reminder = .automatic
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(latitude, forKey: .latitude)
        try c.encode(longitude, forKey: .longitude)
        try c.encode(place, forKey: .place)
        try c.encodeIfPresent(area, forKey: .area)
        try c.encode(parkedAt, forKey: .parkedAt)
        try c.encode(start, forKey: .start)
        try c.encode(rules, forKey: .rules)
        try c.encode(reminder, forKey: .reminder)
        try c.encode(hasEventDays, forKey: .hasEventDays)
        try c.encode(needsRules, forKey: .needsRules)
        try c.encode(isHome, forKey: .isHome)
        try c.encodeIfPresent(rulesFrom, forKey: .rulesFrom)
        try c.encodeIfPresent(rulesUntil, forKey: .rulesUntil)
    }

    /// The rules with the driver's own reminder time standing in for the automatic one: it covers the
    /// paid hours before it, but a real must-move time after it still stands. At home only their own time counts.
    var steps: [ParkedStep] {
        guard case let .own(at) = reminder else { return isHome ? [] : rules }
        if isHome { return [ParkedStep(date: at, kind: .ticket)] }
        let covered: Set<ParkedKind> = [.pay, .free, .maxStay]
        return (rules.filter { $0.date > at || !covered.contains($0.kind) } + [ParkedStep(date: at, kind: .ticket)])
            .sorted { $0.date < $1.date }
    }
    /// At home, with no time of their own set: nothing to say but that.
    var isSettledAtHome: Bool { isHome && steps.isEmpty }
    func next(after now: Date) -> ParkedStep? { hasEnded(at: now) ? nil : steps.first { $0.date > now } }
    /// A step that ends the stay has passed.
    func hasEnded(at now: Date) -> Bool { steps.contains { $0.date <= now && $0.kind.endsStay } }
    /// The same, for a driver who asked to be told.
    func mustMove(at now: Date) -> Bool { reminder != .off && hasEnded(at: now) }

    /// The rules are worked out a week at a time.
    static let daysKnown = 7
    var rulesEnd: Date {
        rulesUntil ?? ParkedText.london.date(byAdding: .day, value: Self.daysKnown, to: ParkedText.london.startOfDay(for: parkedAt)) ?? parkedAt
    }
    /// Nothing known so far ends the stay, so there will be more to know after `rulesEnd`.
    var goesOn: Bool { !start.endsStay && !rules.contains { $0.kind.endsStay } }
    /// What the rules said last isn't true for ever: it may be paid hours again by now.
    func hasRunOut(at now: Date) -> Bool { goesOn && !isHome && now >= rulesEnd }
    /// The days the driver's own time can be on: a week from now, however long the car has been there.
    func ownTimes(at now: Date) -> ClosedRange<Date> { parkedAt...max(parkedAt, now).addingTimeInterval(7 * 86400) }

    /// The countdown's target: a time the driver must act on. Becoming free and a paid bay's own longest
    /// stay are never counted down to, alerted on or put on the Lock Screen — the council's pay app
    /// already times those, so they're said as plain facts (`detail(at:)`) instead.
    func deadline(after now: Date) -> ParkedStep? {
        guard reminder != .off, let step = next(after: now) else { return nil }
        return step.kind.needsAction ? step : nil
    }
    /// What there will be alerts for, in order: also those that come after paid time that's running now.
    func reminders(after now: Date) -> [ParkedStep] {
        reminder == .off || mustMove(at: now) ? [] : steps.filter { $0.date > now && $0.kind.needsAction }
    }

    /// The state in a few words, before any countdown.
    func nowText(at now: Date) -> String {
        if let over = steps.first(where: { $0.date <= now && $0.kind.endsStay }) {
            // Not "permit holders only now": those hours may be over again by the time this is read.
            if reminder == .off { return over.kind == .maxStay ? "The longest stay is over" : "The hours here have changed" }
            switch over.kind {
            case .check: return "Check the sign now"
            case .ticket: return "Your own time has passed"
            default: return "Time to move your car"
            }
        }
        if isHome { return "Parked at home" }
        switch nowKind(at: now) {
        case .free: return "Free now"
        case .pay:
            if case let .own(at) = reminder, at > now { return "Paid for now" }
            return "Pay to park now"
        case .permit: return "Permit holders only now"
        case .noParking: return "No parking here now"
        default: return "Check the sign"
        }
    }
    func nowKind(at now: Date) -> ParkedKind { hasRunOut(at: now) ? .check : steps.last { $0.date <= now }?.kind ?? start }

    /// The one line that matters most: what to do next and by when, or what's true now.
    func headline(at now: Date) -> String {
        guard let d = deadline(after: now) else { return nowText(at: now) }
        return d.kind.title(ParkedText.when(d.date, from: now))
    }

    /// The line under the headline: why there's a countdown, or — while paying, with nothing to act
    /// on yet — the plain fact of when it changes, such as "Free from 6pm." or a stated longest stay.
    func detail(at now: Date) -> String? {
        guard !mustMove(at: now) else { return nil }
        if let d = deadline(after: now) { return d.kind.reason }
        if hasRunOut(at: now) { return "CanPark works the hours out a week ahead, and that week is over." }
        guard let step = next(after: now) else { return nil }
        switch step.kind {
        case .free: return "Free from \(ParkedText.when(step.date, from: now))."
        case .maxStay: return maxStayFact(step, from: now)
        default: return step.kind.fact(ParkedText.when(step.date, from: now))     // reminders are off: still worth saying
        }
    }

    /// Once the stay is over: why, and since when. "The longest stay here ended at 3pm."
    func overdue(at now: Date) -> String? {
        guard let over = steps.first(where: { $0.date <= now && $0.kind.endsStay }) else { return nil }
        let when = ParkedText.past(over.date, now: now)
        if over.kind == .maxStay { return "The longest stay here ended at \(when)." }
        return over.kind.fact(when)
    }

    /// "Up to 2 hours, until 3pm.": the length of the run that `step` cuts off, from when it began.
    private func maxStayFact(_ step: ParkedStep, from now: Date) -> String {
        let runStart = rules.firstIndex(of: step).flatMap { $0 > 0 ? rules[$0 - 1].date : nil } ?? parkedAt
        let minutes = Int(step.date.timeIntervalSince(runStart) / 60)
        return "Up to \(ParkedText.duration(minutes)), until \(ParkedText.when(step.date, from: now))."
    }
}

/// Times in London's clock, whatever the phone is set to.
enum ParkedText {
    static let london: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/London")!
        c.locale = Locale(identifier: "en_GB")
        return c
    }()

    /// "2 hours", "1 hour 30 minutes": the same wording `BayText.duration` uses on a bay's own card,
    /// kept here too since the widgets' target doesn't carry `BayText`.
    static func duration(_ minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        let hours = h == 0 ? nil : h == 1 ? "1 hour" : "\(h) hours"
        let mins = m == 0 ? nil : "\(m) minutes"
        return [hours, mins].compactMap { $0 }.joined(separator: " ")
    }

    static func clock(_ date: Date) -> String {
        let p = london.dateComponents([.hour, .minute], from: date)
        let h = p.hour!, m = p.minute!
        if h == 0, m == 0 { return "midnight" }
        return "\(h % 12 == 0 ? 12 : h % 12)" + (m == 0 ? "" : String(format: ":%02d", m)) + (h < 12 ? "am" : "pm")
    }

    /// A time that has gone: "3pm", "3pm yesterday", "3pm on Mon", "3pm on 22 Dec".
    static func past(_ date: Date, now: Date) -> String {
        let gap = london.dateComponents([.day], from: london.startOfDay(for: date), to: london.startOfDay(for: now)).day!
        if gap <= 0 { return clock(date) }
        if gap == 1 { return clock(date) + " yesterday" }
        if gap < 7 { return clock(date) + " on " + london.shortWeekdaySymbols[london.component(.weekday, from: date) - 1] }
        return clock(date) + " on \(london.component(.day, from: date)) " + london.shortMonthSymbols[london.component(.month, from: date) - 1]
    }

    /// "8:30am", "8:30am tomorrow", "8:30am Mon". Midnight belongs to the evening before it.
    static func when(_ date: Date, from now: Date) -> String {
        let isMidnight = clock(date) == "midnight"
        let day = isMidnight ? date.addingTimeInterval(-60) : date
        let gap = london.dateComponents([.day], from: london.startOfDay(for: now), to: london.startOfDay(for: day)).day!
        if gap <= 0 { return isMidnight ? "midnight tonight" : clock(date) }
        if gap == 1 { return isMidnight ? "midnight tomorrow" : clock(date) + " tomorrow" }
        let name = london.shortWeekdaySymbols[london.component(.weekday, from: day) - 1]
        return isMidnight ? "midnight on \(name)" : clock(date) + " " + name
    }
}

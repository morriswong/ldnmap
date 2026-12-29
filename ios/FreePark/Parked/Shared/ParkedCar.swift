import Foundation

/// What parking is like from some moment on. Shared by the app and its widgets.
enum ParkedKind: String, Codable, Sendable {
    case free, pay, permit, noParking, maxStay, check
    /// The driver's own time: when their ticket or session ends.
    case ticket

    /// The stay can't go on past this.
    var endsStay: Bool { self != .free && self != .pay }

    /// "Move by 8:30am tomorrow".
    func title(_ when: String) -> String {
        switch self {
        case .free: return "Pay until \(when)"     // what matters is that it isn’t free yet
        case .pay: return "Pay from \(when)"
        case .permit, .noParking, .maxStay: return "Move by \(when)"
        case .check: return "Check the sign by \(when)"
        case .ticket: return "Ticket ends \(when)"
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
        case .ticket: return "The time you set."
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

/// Where the car is and what happens there next. It stays on this phone.
struct ParkedCar: Codable, Hashable, Sendable {
    var latitude, longitude: Double
    var place: String
    var area: String?
    var parkedAt: Date
    var start: ParkedKind
    /// What the rules do next, in order; stops at the first one that ends the stay.
    var rules: [ParkedStep]
    var ticketEnds: Date?
    var alertsOn = true
    /// Match or event days have other hours here, and the app doesn't know their dates.
    var hasEventDays = false

    /// The rules with the driver's own time: what they've paid for covers the paid hours before it.
    var steps: [ParkedStep] {
        guard let ticketEnds else { return rules }
        let covered: Set<ParkedKind> = [.pay, .free, .maxStay]
        return (rules.filter { $0.date > ticketEnds || !covered.contains($0.kind) } + [ParkedStep(date: ticketEnds, kind: .ticket)])
            .sorted { $0.date < $1.date }
    }
    func next(after now: Date) -> ParkedStep? {
        if mustMove(at: now) { return nil }
        return steps.first { $0.date > now }
    }
    /// A step that ends the stay has passed.
    func mustMove(at now: Date) -> Bool { steps.contains { $0.date <= now && $0.kind.endsStay } }

    /// The state in a few words, before any countdown.
    func nowText(at now: Date) -> String {
        if let over = steps.first(where: { $0.date <= now && $0.kind.endsStay }) {
            switch over.kind {
            case .check: return "Check the sign now"
            case .ticket: return "Your ticket has ended"
            default: return "Time to move your car"
            }
        }
        switch nowKind(at: now) {
        case .free: return "Free now"
        case .pay: return (ticketEnds ?? .distantPast) > now ? "Paid for now" : "Pay to park now"
        case .permit: return "Permit holders only now"
        case .noParking: return "No parking here now"
        default: return "Check the sign"
        }
    }
    func nowKind(at now: Date) -> ParkedKind { steps.last { $0.date <= now }?.kind ?? start }

    /// The one line that matters most: what to do next and by when, or what's true now.
    func headline(at now: Date) -> String {
        guard let next = next(after: now) else { return nowText(at: now) }
        return next.kind.title(ParkedText.when(next.date, from: now))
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

    static func clock(_ date: Date) -> String {
        let p = london.dateComponents([.hour, .minute], from: date)
        let h = p.hour!, m = p.minute!
        if h == 0, m == 0 { return "midnight" }
        return "\(h % 12 == 0 ? 12 : h % 12)" + (m == 0 ? "" : String(format: ":%02d", m)) + (h < 12 ? "am" : "pm")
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

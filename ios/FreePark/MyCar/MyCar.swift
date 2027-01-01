import Foundation

/// The dates a driver gets fined for missing. The lookup knows the first two; the others are the driver's own.
enum CarDate: String, CaseIterable, Identifiable {
    case mot, tax, insurance, permit
    var id: String { rawValue }
    var name: String {
        switch self { case .mot: "MOT"; case .tax: "Car tax"; case .insurance: "Insurance"; case .permit: "Parking permit" }
    }
    /// In the middle of a sentence.
    var inWords: String { self == .mot ? name : name.lowercased() }
    /// Where to sort it out, on GOV.UK.
    var link: (name: String, url: URL)? {
        switch self {
        case .mot: ("MOT rules and history", URL(string: "https://www.gov.uk/getting-an-mot")!)
        case .tax: ("Tax your car", URL(string: "https://www.gov.uk/vehicle-tax")!)
        case .insurance, .permit: nil
        }
    }
    /// What to do about it, for a reminder.
    var advice: String {
        switch self { case .mot: "Book a test to avoid a fine."; case .tax: "Tax it to avoid a fine."; case .insurance, .permit: "Renew it to avoid a fine." }
    }
}

/// A road charge driven through, or a ticket: something to pay by a certain day.
struct Bill: Codable, Equatable, Identifiable {
    /// The rules are from the official pages, checked on 29 Dec 2026. Where they could be read two ways, the earlier day is used.
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case congestion, ulez, tunnels, dartford, heathrow, gatwick, ticket
        static let charges = allCases.filter { $0 != .ticket }
        var id: String { rawValue }
        var name: String {
            switch self {
            case .congestion: "Congestion Charge"
            case .ulez: "ULEZ"
            case .tunnels: "Blackwall or Silvertown Tunnel"
            case .dartford: "Dartford Crossing"
            case .heathrow: "Heathrow drop-off"
            case .gatwick: "Gatwick drop-off"
            case .ticket: "Parking or traffic ticket"
            }
        }
        var url: URL {
            switch self {
            case .congestion, .ulez, .tunnels: URL(string: "https://tfl.gov.uk/modes/driving/pay-to-drive-in-london")!
            case .dartford: URL(string: "https://www.gov.uk/pay-dartford-crossing-charge")!
            case .heathrow: URL(string: "https://www.heathrow.com/dropoff")!
            case .gatwick: URL(string: "https://www.gatwickairport.com/drop-off.html")!
            case .ticket: URL(string: "https://www.gov.uk/pay-parking-fine")!
            }
        }
        /// Pounds, where the official page says.
        var penalty: Int? {
            switch self {
            case .congestion, .ulez, .tunnels: 180
            case .dartford: 70
            case .heathrow: 80
            case .gatwick, .ticket: nil
            }
        }
    }

    var id = UUID()
    let kind: Kind
    /// The day it was driven, or the day the ticket was given or arrived.
    var day: Date

    /// The last days to pay. A ticket's 14 and 28 days count the day itself.
    var lastDays: [Date] {
        let days = switch kind {
        case .congestion, .ulez, .tunnels: [3]
        case .dartford, .heathrow, .gatwick: [1]
        case .ticket: [13, 27]
        }
        return days.map { ParkedText.london.date(byAdding: .day, value: $0, to: ParkedText.london.startOfDay(for: day))! }
    }
    /// What to act on next; nil once every deadline has gone.
    func nextDay(now: Date) -> Date? { lastDays.first { CarText.days(to: $0, from: now) >= 0 } }

    func line(now: Date) -> String {
        guard let next = nextDay(now: now) else {
            return kind == .ticket ? "Past 28 days, so it may go up by half" : "The time to pay has passed. Look out for a letter"
        }
        let when = CarText.day(next, from: now)
        guard kind == .ticket else { return "Pay by midnight \(when)" }
        return next == lastDays[0] ? "Half price until \(when)" : "Full price until \(when)"
    }
}

/// Everything kept about the driver's car, only on this phone.
struct MyCar: Codable, Equatable {
    var record: PlateRecord?
    /// Hatchback or saloon, picked by the driver: the lookup doesn't know.
    var shape: String?
    var checked: Date?
    var ownDates: [String: Date] = [:]
    var bills: [Bill] = []
    /// Missing on a car saved before the lookup gave recalls, the last MOT and the engine.
    var hasAskedForDetails: Bool? = nil
    /// "Remind me tomorrow", by date. Missing on a car saved before a reminder could be put off.
    var putOff: [String: Date]? = nil
    /// Where the parking permit is for. Missing on a car saved before it could be added.
    var permitZone: PermitZone? = nil

    /// The permit's zone, until the permit runs out.
    func validPermit(now: Date) -> PermitZone? { daysLeft(.permit, now: now).map { $0 < 0 } == true ? nil : permitZone }

    /// The lookup's date when it has one, otherwise the driver's own.
    func date(_ which: CarDate) -> Date? {
        switch which {
        case .mot: record?.motExpiry.flatMap(CarText.date) ?? ownDates[which.rawValue]
        case .tax: record?.taxDue.flatMap(CarText.date) ?? ownDates[which.rawValue]
        case .insurance, .permit: ownDates[which.rawValue]
        }
    }
    func isEditable(_ which: CarDate) -> Bool {
        switch which {
        case .mot: record?.motStatus == nil && record?.motExpiry == nil
        case .tax: record?.taxStatus == nil && record?.taxDue == nil
        case .insurance, .permit: true
        }
    }

    /// Its MOT has run out, but it was built or first used over 40 years ago, so it only needs one if it has been changed a lot
    /// (gov.uk/historic-vehicles/mot). No record says whether it has.
    func mayNotNeedMOT(now: Date) -> Bool {
        guard let record, record.motStatus == "Not valid" || (record.motExpiry.flatMap(CarText.date).map { CarText.days(to: $0, from: now) < 0 } ?? false),
              let then = ParkedText.london.date(byAdding: .year, value: -40, to: now) else { return false }
        let day = CarText.dvsa(then)      // "1986-12-30", so any part of a date compares as text
        return [record.year.map(String.init), record.firstUsed].compactMap { $0 }.contains { $0 < day.prefix($0.count) }
    }

    /// What the records say that matters more than the date.
    private func status(_ which: CarDate, now: Date) -> String? {
        if which == .mot, mayNotNeedMOT(now: now) { return "May not need one: it’s over 40 years old" }
        if which == .tax, let status = record?.taxStatus, status != "Taxed" { return status == "SORN" ? "Off the road (SORN)" : "Not taxed" }
        if which == .mot, record?.motStatus == "Not valid" { return "No valid MOT" }
        return nil
    }
    func line(_ which: CarDate, now: Date) -> String {
        if let status = status(which, now: now) { return status }
        guard let date = date(which) else { return isEditable(which) ? "Add the date to be reminded" : "No date on record" }
        let left = CarText.days(to: date, from: now), when = CarText.day(date, from: now)
        if which == .tax { return left < 0 ? "Was due \(when)" : "Due \(when)" }
        return left < 0 ? "Ran out \(when)" : "Runs out \(when)"
    }
    func isUrgent(_ which: CarDate, now: Date) -> Bool {
        if which == .tax, let status = record?.taxStatus, status != "Taxed" { return status != "SORN" }
        if which == .mot, mayNotNeedMOT(now: now) { return false }
        if which == .mot, record?.motStatus == "Not valid" { return true }
        return date(which).map { CarText.days(to: $0, from: now) <= 30 } ?? false
    }

    // MARK: What's next

    /// Below zero once it has run out; nil when there's no date, or the records say something that matters more.
    func daysLeft(_ which: CarDate, now: Date) -> Int? {
        status(which, now: now) == nil ? date(which).map { CarText.days(to: $0, from: now) } : nil
    }
    /// What's wrong already, then the soonest date first, then the ones with nothing to wait for.
    func inOrder(now: Date) -> [CarDate] {
        func rank(_ which: CarDate) -> (Int, Date) {
            if daysLeft(which, now: now) != nil, let date = date(which) { return (1, date) }
            return (isUrgent(which, now: now) ? 0 : 2, .distantPast)
        }
        return CarDate.allCases.enumerated().map { (rank($1), $0, $1) }.sorted { ($0.0.0, $0.0.1, $0.1) < ($1.0.0, $1.0.1, $1.1) }.map { $0.2 }
    }
    /// The one to show large. nil when no date is known yet.
    func next(now: Date) -> CarDate? {
        inOrder(now: now).first.flatMap { daysLeft($0, now: now) != nil || isUrgent($0, now: now) ? $0 : nil }
    }
    /// The earliest day an MOT can be passed and still keep its date next year, until that day comes: a month less a day
    /// before it runs out (gov.uk/getting-an-mot/when-to-get-an-mot, checked on 30 Dec 2026).
    func earlyMOT(now: Date) -> Date? {
        let cal = ParkedText.london
        guard daysLeft(.mot, now: now) != nil, let runsOut = date(.mot), let month = cal.date(byAdding: .month, value: -1, to: runsOut),
              let day = cal.date(byAdding: .day, value: 1, to: month), CarText.days(to: day, from: now) > 0 else { return nil }
        return day
    }
    /// Only the driver's own dates: the lookup sees for itself when an MOT or tax is renewed.
    func canRenew(_ which: CarDate, now: Date) -> Bool { isEditable(which) && (daysLeft(which, now: now).map { $0 <= 30 } ?? false) }
    /// The same day next year, or the first one still to come if it was missed for longer.
    func renewal(of which: CarDate, now: Date) -> Date? {
        guard canRenew(which, now: now), let old = date(which) else { return nil }
        return (1...).lazy.compactMap { ParkedText.london.date(byAdding: .year, value: $0, to: old) }.first { CarText.days(to: $0, from: now) > 0 }
    }
    /// A new date starts with its own reminders.
    mutating func set(_ which: CarDate, to date: Date?) { ownDates[which.rawValue] = date; putOff?[which.rawValue] = nil }

    func needsAttention(now: Date) -> Bool { !bills.isEmpty || record?.recall == true || CarDate.allCases.contains { isUrgent($0, now: now) } }

    /// 30 days, 7 days and a day before each date, and any put off until tomorrow; the evening before and the last evening for a charge;
    /// three days before and the last morning for a ticket.
    func alerts(now: Date) -> [ParkedAlert] {
        var all: [(Date, String, String, CarDate?)] = []
        func add(_ day: Date, _ before: Int, _ hour: Int, _ title: (Date) -> String, _ body: (Date) -> String, about: CarDate? = nil) {
            let cal = ParkedText.london
            let at = cal.date(bySettingHour: hour, minute: 0, second: 0, of: cal.date(byAdding: .day, value: -before, to: day)!)!
            if at > now, !all.contains(where: { $0.0 == at && $0.3 == about && about != nil }) { all.append((at, title(at), body(at), about)) }
        }
        for which in CarDate.allCases {
            guard let day = date(which) else { continue }
            func title(_ at: Date) -> String {
                let left = CarText.days(to: day, from: at)
                return "\(which.name): " + (left > 0 ? CarText.left(left) : line(which, now: at).lowercasedFirst)
            }
            func body(_ at: Date) -> String { CarText.days(to: day, from: at) > 0 ? "\(line(which, now: at)). \(which.advice)" : which.advice }
            for before in [30, 7, 1] { add(day, before, 9, title, body, about: which) }
            // Not once the lookup has seen it renewed.
            if let later = putOff?[which.rawValue], CarText.days(to: day, from: later) <= 30 { add(later, 0, 9, title, body, about: which) }
        }
        for bill in bills {
            for day in bill.lastDays {
                for before in bill.kind == .ticket ? [3, 0] : [1, 0] {
                    add(day, before, bill.kind == .ticket ? 9 : 18, { "\(bill.kind.name): \(bill.line(now: $0).lowercasedFirst)" },
                        { _ in "Already done? Tap “\(bill.kind == .ticket ? "It’s dealt with" : "I’ve paid")” in CanPark." })
                }
            }
        }
        // iOS keeps 64 at most, and parking needs up to 40 of them.
        return all.sorted { $0.0 < $1.0 }.prefix(24).enumerated().map { i, a in
            ParkedAlert(id: "mycar-\(i)", date: a.0, title: a.1, body: a.2, buttons: a.3.map { CarReminder.buttons(isOwn: isEditable($0)) }, about: a.3?.rawValue)
        }
    }
}

enum CarText {
    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.calendar = ParkedText.london; f.timeZone = ParkedText.london.timeZone; f.locale = Locale(identifier: "en_GB"); f.dateFormat = format
        return f
    }
    private static let dvla = formatter("yyyy-MM-dd"), near = formatter("EEE d MMM"), brief = formatter("d MMM"), far = formatter("d MMM yyyy")

    static func date(_ text: String) -> Date? { dvla.date(from: text) }
    static func dvsa(_ date: Date) -> String { dvla.string(from: date) }
    static func short(_ date: Date) -> String { brief.string(from: date) }
    static func full(_ date: Date) -> String { far.string(from: date) }
    static func days(to date: Date, from now: Date) -> Int {
        let cal = ParkedText.london
        return cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: date)).day!
    }
    static func left(_ days: Int) -> String { days == 1 ? "1 day left" : "\(days) days left" }
    /// "today", "tomorrow", "Thu 31 Dec", "14 Feb 2027".
    static func day(_ date: Date, from now: Date) -> String {
        switch days(to: date, from: now) {
        case 0: "today"
        case 1: "tomorrow"
        case 2...30: near.string(from: date)
        default: far.string(from: date)
        }
    }
}

private extension String {
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}

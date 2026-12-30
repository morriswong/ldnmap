import Foundation

/// Turns a stretch of rule statuses into what the driver has to do, and when.
enum ParkedPlan {
    struct Run: Equatable { let start: Date; let kind: ParkedKind }
    /// What it is on arriving, and what it does next.
    typealias Stay = (start: ParkedKind, steps: [ParkedStep])
    static let days = ParkedCar.daysKnown

    static func kind(_ status: ParkingStatus, isLine: Bool) -> ParkedKind {
        switch status {
        case .free: return .free
        case .ctrl: return isLine ? .noParking : .pay
        case .permit: return .permit
        case .tfl, .reserved: return .noParking
        case .unknown: return .check
        }
    }

    /// `runs` are in order, the first from the moment of parking; `end` is how far they were worked out.
    static func steps(_ runs: [Run], end: Date, maxStayMin: Int?) -> [ParkedStep] {
        guard let first = runs.first, !first.kind.endsStay else { return [] }
        var steps: [ParkedStep] = []
        for (i, run) in runs.enumerated() {
            if i > 0 { steps.append(ParkedStep(date: run.start, kind: run.kind)) }
            if run.kind.endsStay { break }
            let runEnd = i + 1 < runs.count ? runs[i + 1].start : end
            if run.kind == .pay, let maxStayMin {
                let limit = run.start.addingTimeInterval(Double(maxStayMin) * 60)
                if limit < runEnd { steps.append(ParkedStep(date: limit, kind: .maxStay)); break }
            }
        }
        return steps
    }

    /// For a bay that's free but only for so long: the limit counts whenever it's free, not only in paid hours.
    static func limitingFree(_ stay: Stay, from start: Date, maxStayMin: Int) -> Stay {
        var kind = stay.start, since = start
        for i in 0...stay.steps.count {
            let next = i < stay.steps.count ? stay.steps[i] : nil, limit = since.addingTimeInterval(Double(maxStayMin) * 60)
            if kind == .free, limit < next?.date ?? .distantFuture {
                return (stay.start, stay.steps.prefix(i) + [ParkedStep(date: limit, kind: .maxStay)])
            }
            if let next { (kind, since) = (next.kind, next.date) }
        }
        return stay
    }

    /// The shortest of the lengths in words that name several ("2 or 4 hours"), which parking-rules.js leaves unread:
    /// nothing says which bay has which, and the shortest is right for all of them.
    static func shortestStay(_ text: String) -> Int? {
        let plain = text.lowercased().replacingOccurrences(of: #"\([^()]*\)"#, with: " ", options: .regularExpression)
        var unit = 0.0, lengths: [Int] = []
        // Backwards, as a number without a unit shares the next one's.
        for found in plain.matches(of: /(\d+(?:\.\d+)?)\s*(hours?|hrs?|h|minutes?|mins?|m)?\b/).reversed() {
            if let word = found.2 { unit = word.hasPrefix("h") ? 60 : 1 }
            if let n = Double(found.1), n * unit >= 1 { lengths.append(Int(n * unit)) }
        }
        return lengths.min()
    }

    /// The car's rules taken on to `wanted`, from the start of the last run known: that's when a limit began to count.
    /// Runs that are over are dropped, so weeks of them don't pile up. nil when the hours are no longer what was saved.
    static func carryOn(_ car: ParkedCar, to wanted: Date, now: Date, stay: (Date) -> Stay) -> (rules: [ParkedStep], until: Date)? {
        let london = ParkedText.london
        var rules = car.rules, until = car.rulesEnd
        var from = rules.last?.date ?? car.parkedAt, kind = rules.last?.kind ?? car.start
        while until < wanted, !kind.endsStay {
            let more = stay(from)
            guard more.start == kind, let end = london.date(byAdding: .day, value: days, to: london.startOfDay(for: from)) else { return nil }
            until = end
            if let last = more.steps.last {
                rules += more.steps
                (from, kind) = (last.date, last.kind)
            } else {      // the same all week
                from = end
                let next = stay(from).start
                if next != kind { rules.append(ParkedStep(date: from, kind: next)); kind = next }
            }
        }
        if let running = rules.lastIndex(where: { $0.date <= now }) { rules.removeFirst(running) }
        return (rules, until)
    }
}

/// A place the car might be: a bay, a street or a zone, with what happens there.
struct ParkedSpot: Identifiable, Equatable, Sendable {
    let id: String
    var name: String        // "Pay or permit bay"
    var place: String       // the street
    var area: String?
    var start: ParkedKind
    var steps: [ParkedStep]
    var hasEventDays: Bool
    /// The place in words that outlast the data, whose numbers can change with every new copy.
    var key = ""
}

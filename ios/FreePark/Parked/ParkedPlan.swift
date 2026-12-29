import Foundation

/// Turns a stretch of rule statuses into what the driver has to do, and when.
enum ParkedPlan {
    struct Run: Equatable { let start: Date; let kind: ParkedKind }
    static let days = 7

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
}

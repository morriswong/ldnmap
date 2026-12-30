import CoreLocation
import MapKit

/// One driving route, with the arithmetic for following it. Distances are metres.
struct RoutePlan: Identifiable, Equatable, @unchecked Sendable {
    /// Apple puts a step's turn at the END of its line: "Turn right onto X" covers the drive up to X.
    struct Step: Equatable, Sendable {
        let instruction: String
        let end: Double          // how far along the route the turn is
    }
    struct Position: Equatable { let along: Double; let offset: Double; let bearing: Double }

    let id = UUID()
    let name: String
    let expectedTime: TimeInterval
    let hasTolls: Bool
    let coordinates: [CLLocationCoordinate2D]
    let steps: [Step]
    let length: Double
    private let points: [MKMapPoint]
    private let marks: [Double]  // distance along the route at each point

    static func == (a: Self, b: Self) -> Bool { a.id == b.id }

    /// `legs`: each step's instruction and length, in order.
    init(name: String, expectedTime: TimeInterval, hasTolls: Bool = false,
         coordinates: [CLLocationCoordinate2D], legs: [(instruction: String, length: Double)]) {
        self.name = name; self.expectedTime = expectedTime; self.hasTolls = hasTolls
        self.coordinates = coordinates
        let pts = coordinates.map { MKMapPoint($0) }
        var marks = pts.isEmpty ? [] : [0.0]
        for i in pts.indices.dropFirst() { marks.append(marks[i - 1] + pts[i - 1].distance(to: pts[i])) }
        points = pts; self.marks = marks
        let length = marks.last ?? 0
        self.length = length
        // The steps' lengths are rounded, so scale them to end exactly where the line does.
        let total = legs.reduce(0) { $0 + $1.length }
        let scale = total > 0 ? length / total : 1
        var end = 0.0
        steps = legs.compactMap { leg in
            end += leg.length * scale
            return leg.instruction.isEmpty ? nil : Step(instruction: leg.instruction, end: end)
        }
    }

    /// Where `c` is on the route. `last` keeps it on the right pass where a route crosses itself.
    func position(of c: CLLocationCoordinate2D, last: Double? = nil) -> Position? {
        guard points.count > 1 else { return nil }
        if let last, let near = nearest(to: c, within: (last - 60)...(last + 400)), near.offset <= 45 { return near }
        return nearest(to: c, within: 0...max(length, 0))
    }

    private func nearest(to c: CLLocationCoordinate2D, within range: ClosedRange<Double>) -> Position? {
        let p = MKMapPoint(c), metres = MKMetersPerMapPointAtLatitude(c.latitude)
        var best: Position?
        for i in 1..<points.count where marks[i] >= range.lowerBound && marks[i - 1] <= range.upperBound {
            let a = points[i - 1], b = points[i]
            let dx = b.x - a.x, dy = b.y - a.y, sq = dx * dx + dy * dy
            guard sq > 0 else { continue }
            let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / sq))
            let off = hypot(a.x + t * dx - p.x, a.y + t * dy - p.y) * metres
            if off < best?.offset ?? .infinity {
                let bearing = atan2(dx, -dy) * 180 / .pi      // map points' y runs south
                best = Position(along: marks[i - 1] + t * (marks[i] - marks[i - 1]), offset: off,
                                bearing: bearing < 0 ? bearing + 360 : bearing)
            }
        }
        return best
    }

    /// The point this far along.
    func coordinate(at along: Double) -> CLLocationCoordinate2D? {
        guard points.count > 1, let i = marks.indices.dropFirst().first(where: { marks[$0] >= along }) else { return coordinates.last }
        let a = points[i - 1], b = points[i], step = marks[i] - marks[i - 1]
        let t = step > 0 ? max(0, (along - marks[i - 1]) / step) : 0
        return MKMapPoint(x: a.x + t * (b.x - a.x), y: a.y + t * (b.y - a.y)).coordinate
    }

    func progress(at along: Double) -> RouteProgress {
        let i = steps.firstIndex { $0.end > along + 3 } ?? max(0, steps.count - 1)
        let left = max(0, length - along)
        return RouteProgress(stepIndex: i,
                             instruction: steps.indices.contains(i) ? steps[i].instruction : "Continue",
                             then: steps.indices.contains(i + 1) ? steps[i + 1].instruction : nil,
                             toTurn: steps.indices.contains(i) ? max(0, steps[i].end - along) : left,
                             isLastStep: i >= steps.count - 1, along: along, remaining: left,
                             remainingTime: length > 0 ? expectedTime * left / length : 0)
    }
}

struct RouteProgress: Equatable {
    var stepIndex: Int
    var instruction: String
    var then: String?
    var toTurn: Double
    var isLastStep: Bool
    var along: Double
    var remaining: Double
    var remainingTime: TimeInterval
}

/// Distances the way UK road signs give them: yards, then miles.
enum RoadDistance {
    static func short(_ metres: Double) -> String {
        if let y = yards(metres) { return "\(y) yd" }
        return "\(miles(metres)) mi"
    }
    static func spoken(_ metres: Double) -> String {
        if let y = yards(metres) { return "\(y) yards" }
        switch miles(metres) {
        case "0.3", "0.2": return "a quarter of a mile"
        case "0.5": return "half a mile"
        case "1.0", "1": return "one mile"
        case let m: return "\(m) miles"
        }
    }
    private static func yards(_ metres: Double) -> Int? {
        let y = metres * 1.09361
        guard y < 375 else { return nil }
        let step = y < 100 ? 10.0 : 50.0
        return max(10, Int((y / step).rounded() * step))
    }
    private static func miles(_ metres: Double) -> String {
        let m = metres / 1609.344
        return m >= 10 ? String(Int(m.rounded())) : String(format: "%.1f", m)
    }
}

/// What to say, and when: once well ahead of a turn and once at it.
struct DriveAnnouncer {
    private var step = -1, saidContinue = false, saidAhead = false, saidNow = false

    mutating func phrase(for p: RouteProgress, speed: Double) -> String? {
        if p.stepIndex != step { self = DriveAnnouncer(); step = p.stepIndex }
        let near = min(250, max(50, speed * 6))     // about six seconds' warning
        if !saidNow, p.toTurn <= near {
            saidNow = true; saidAhead = true; saidContinue = true
            return p.isLastStep ? nil : p.instruction    // arriving is announced on its own
        }
        if !saidAhead, p.toTurn <= 800 {
            saidAhead = true; saidContinue = true
            if p.toTurn < near * 1.8 { saidNow = true }  // too close to say it twice
            let what = p.isLastStep ? "you will arrive" : p.instruction.prefix(1).lowercased() + p.instruction.dropFirst()
            return "In \(RoadDistance.spoken(p.toTurn)), \(what)"
        }
        if !saidContinue { saidContinue = true; return "Continue for \(RoadDistance.spoken(p.toTurn))" }
        return nil
    }
}

enum TurnIcon {
    static func name(for instruction: String) -> String {
        let s = instruction.lowercased()
        if s.contains("arrive") || s.contains("destination") { return "flag.checkered" }
        if s.contains("u-turn") { return "arrow.uturn.down" }
        if s.contains("roundabout") { return "arrow.triangle.2.circlepath" }
        // The first word decides: a road's own name can hold "left" or "right".
        let verb = s.components(separatedBy: " onto ")[0]
        let soft = verb.hasPrefix("keep") || verb.hasPrefix("bear") || verb.contains("slight")
        if verb.contains("left") { return soft ? "arrow.up.left" : "arrow.turn.up.left" }
        if verb.contains("right") { return soft ? "arrow.up.right" : "arrow.turn.up.right" }
        if verb.contains("merge") { return "arrow.triangle.merge" }
        return "arrow.up"
    }
}

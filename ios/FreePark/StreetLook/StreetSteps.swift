import CoreLocation
import MapKit

/// One press of an arrow in street view: where it goes, and which way that is (degrees, 0 for north).
struct StreetStep: Equatable {
    let to: CLLocationCoordinate2D
    let bearing: Double
    /// The street it ends on.
    let street: String?
    static func == (a: Self, b: Self) -> Bool { a.to.latitude == b.to.latitude && a.to.longitude == b.to.longitude && a.bearing == b.bearing }
}

/// Moving along a street a few metres at a time, on the side of the road it started on, and on into the next piece of it.
enum StreetSteps {
    /// About one parked car and a half, so no sign is skipped.
    static let metres = 10.0
    /// From the middle of a wide road to its kerb, and a little more.
    static let ownReach = 15.0
    private static let reach = 30.0, joins = 4.0, sharpest = 60.0

    /// Both ways along the nearest street; only one at a dead end, none away from any street. `along`: the street it's on,
    /// which beats a side road that happens to be nearer.
    static func from(_ spot: CLLocationCoordinate2D, along street: String? = nil, in streets: [StreetFeature]) -> [StreetStep] {
        let perMetre = MKMapPointsPerMeterAtLatitude(spot.latitude), pad = 0.002
        let box = GeoBox(west: spot.longitude - pad, south: spot.latitude - pad, east: spot.longitude + pad, north: spot.latitude + pad)
        let lines = streets.filter { $0.box.intersects(box) }.flatMap { street in
            street.lines.filter { $0.count > 1 }.map { Line(name: street.name, points: $0.map { MKMapPoint($0) }) }
        }
        let p = MKMapPoint(spot)
        let own = street.flatMap { nearest(to: p, in: lines, named: $0) }.flatMap { $0.distance <= ownReach * perMetre ? $0 : nil }
        guard let near = own ?? nearest(to: p, in: lines), near.distance <= reach * perMetre else { return [] }
        return [true, false].compactMap { isAhead in
            guard let (end, offset, name) = walk(from: near, spot: p, isAhead: isAhead, in: lines, perMetre: perMetre) else { return nil }
            let to = MKMapPoint(x: end.x + offset.x, y: end.y + offset.y)
            guard MapGeometry.planarDistance(near.point, end) >= 3 * perMetre else { return nil }
            return StreetStep(to: to.coordinate, bearing: bearing(end.x - near.point.x, end.y - near.point.y), street: name)
        }
    }

    private struct Line { let name: String?; let points: [MKMapPoint] }
    private struct Near { let line, segment: Int; let point: MKMapPoint; let distance: Double }

    private static func nearest(to p: MKMapPoint, in lines: [Line], named name: String? = nil) -> Near? {
        var best: Near?
        for (l, line) in lines.enumerated() where name == nil || line.name == name {
            for s in 0..<(line.points.count - 1) {
                let a = line.points[s], b = line.points[s + 1], dx = b.x - a.x, dy = b.y - a.y, square = dx * dx + dy * dy
                guard square > 0 else { continue }
                let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / square)), at = MKMapPoint(x: a.x + t * dx, y: a.y + t * dy)
                let d = MapGeometry.planarDistance(at, p)
                if d < best?.distance ?? .infinity { best = Near(line: l, segment: s, point: at, distance: d) }
            }
        }
        return best
    }

    /// Where the walk ends on the middle of the road, how far to the side to stay, and the street that's on.
    private static func walk(from near: Near, spot: MKMapPoint, isAhead: Bool, in lines: [Line], perMetre: Double) -> (MKMapPoint, CGPoint, String?)? {
        var points = ahead(lines[near.line].points, from: near.segment, isAhead: isAhead), name = lines[near.line].name
        var at = near.point, left = metres * perMetre, used: Set<Int> = [near.line]
        let a = lines[near.line].points[near.segment], b = lines[near.line].points[near.segment + 1]
        guard var way = isAhead ? unit(a, b) : unit(b, a) else { return nil }
        // To the right of the way it's going, or the left if it's less than nothing.
        let side = max(-15 * perMetre, min(15 * perMetre, -(spot.x - at.x) * way.y + (spot.y - at.y) * way.x))
        while left > 0 {
            guard let next = points.first else {
                let joined = lines.indices.compactMap { i -> (Int, [MKMapPoint], Double)? in
                    guard !used.contains(i) else { return nil }
                    let other = lines[i].points, isStart = MapGeometry.planarDistance(other[0], at) <= joins * perMetre
                    guard isStart || MapGeometry.planarDistance(other[other.count - 1], at) <= joins * perMetre else { return nil }
                    let run = isStart ? other : other.reversed()
                    guard let on = unit(run[0], run[1]) else { return nil }
                    let turn = Double(acos(max(-1, min(1, on.x * way.x + on.y * way.y))) * 180 / .pi)
                    return turn <= sharpest ? (i, Array(run.dropFirst()), turn) : nil
                }
                // The same street if it goes on, or the straightest way.
                guard let best = joined.min(by: { rank($0, lines, name) < rank($1, lines, name) }) else { break }
                used.insert(best.0); points = best.1; name = lines[best.0].name
                continue
            }
            let length = MapGeometry.planarDistance(at, next)
            guard length > 0.01 else { points.removeFirst(); continue }
            way = CGPoint(x: (next.x - at.x) / length, y: (next.y - at.y) / length)
            if length > left {
                at = MKMapPoint(x: at.x + way.x * left, y: at.y + way.y * left)
                left = 0
            } else { at = next; left -= length; points.removeFirst() }
        }
        return (at, CGPoint(x: -way.y * side, y: way.x * side), name)
    }

    private static func rank(_ c: (Int, [MKMapPoint], Double), _ lines: [Line], _ name: String?) -> Double {
        c.2 + (name != nil && lines[c.0].name == name ? 0 : 1000)
    }
    private static func ahead(_ points: [MKMapPoint], from segment: Int, isAhead: Bool) -> [MKMapPoint] {
        isAhead ? Array(points[(segment + 1)...]) : Array(points[...segment].reversed())
    }
    private static func unit(_ a: MKMapPoint, _ b: MKMapPoint) -> CGPoint? {
        let length = MapGeometry.planarDistance(a, b)
        return length > 0 ? CGPoint(x: (b.x - a.x) / length, y: (b.y - a.y) / length) : nil
    }

    /// Map points grow to the south.
    private static func bearing(_ dx: Double, _ dy: Double) -> Double { (atan2(dx, -dy) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360) }
}

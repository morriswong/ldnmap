import MapKit

/// The route: brand yellow on a black casing, so it can't be read as a parking colour.
final class RouteLine: MKPolyline {
    enum Kind { case alternate, casing, line }
    var kind = Kind.line
    static func make(_ c: [CLLocationCoordinate2D], _ kind: Kind) -> RouteLine {
        let l = RouteLine(coordinates: c, count: c.count)
        l.kind = kind
        return l
    }
    func renderer() -> MKPolylineRenderer {
        let r = MKPolylineRenderer(polyline: self)
        r.lineCap = .round; r.lineJoin = .round
        switch kind {
        case .alternate: r.strokeColor = UIColor.systemGray.withAlphaComponent(0.8); r.lineWidth = 6
        case .casing: r.strokeColor = .black; r.lineWidth = 12
        case .line: r.strokeColor = .brandYellow; r.lineWidth = 7
        }
        return r
    }
}

final class DestinationPin: MKPointAnnotation {}

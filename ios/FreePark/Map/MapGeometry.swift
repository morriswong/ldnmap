import CoreLocation
import MapKit

/// Pure hit-testing and zoom-math helpers for the parking map. None of these touch MKMapView, so
/// they're unit-tested directly (FreeParkTests/Map).
enum MapGeometry {

    // MARK: - Point in polygon (with holes)

    /// `point` is inside `ring` by the even-odd rule. The ring need not repeat its first point.
    static func pointInRing(_ point: CLLocationCoordinate2D, _ ring: [CLLocationCoordinate2D]) -> Bool {
        guard ring.count >= 3 else { return false }
        var inside = false
        var j = ring.count - 1
        for i in 0..<ring.count {
            let a = ring[i], b = ring[j]
            if (a.latitude > point.latitude) != (b.latitude > point.latitude) {
                let x = (b.longitude - a.longitude) * (point.latitude - a.latitude)
                    / (b.latitude - a.latitude) + a.longitude
                if point.longitude < x { inside.toggle() }
            }
            j = i
        }
        return inside
    }

    /// `point` is inside `rings[0]` (the outer ring) and in none of `rings[1...]` (its holes).
    static func pointInPolygon(_ point: CLLocationCoordinate2D, rings: [[CLLocationCoordinate2D]]) -> Bool {
        guard let outer = rings.first, pointInRing(point, outer) else { return false }
        for hole in rings.dropFirst() where pointInRing(point, hole) { return false }
        return true
    }

    /// The unsigned area of a ring (shoelace formula), in squared degrees. Only meaningful to
    /// compare rings against each other, as `zone(containing:in:)` does.
    static func ringArea(_ ring: [CLLocationCoordinate2D]) -> Double {
        guard ring.count >= 3 else { return 0 }
        var sum = 0.0
        var j = ring.count - 1
        for i in 0..<ring.count {
            sum += (ring[j].longitude + ring[i].longitude) * (ring[j].latitude - ring[i].latitude)
            j = i
        }
        return abs(sum) / 2
    }

    /// Of the zones that actually contain `point` (holes respected), the one with the smallest
    /// area — so a zone drawn inside a bigger one (or an overlapping borough outline) wins the tap.
    static func zone(containing point: CLLocationCoordinate2D, in zones: [ZoneFeature]) -> ZoneFeature? {
        var best: ZoneFeature?
        var bestArea = Double.greatestFiniteMagnitude
        for candidate in zones {
            guard candidate.box.contains(point) else { continue }
            guard let hit = candidate.polygons.first(where: { pointInPolygon(point, rings: $0) }) else { continue }
            let area = ringArea(hit[0])
            if area < bestArea { bestArea = area; best = candidate }
        }
        return best
    }

    // MARK: - Nearest point on a line

    /// In map points. `MKMapPoint.distance(to:)` answers in metres (about 10 map points each here).
    static func planarDistance(_ a: MKMapPoint, _ b: MKMapPoint) -> Double { hypot(a.x - b.x, a.y - b.y) }

    struct NearestOnLine { let coordinate: CLLocationCoordinate2D; let distance: Double }

    /// The closest point on any of `lines` to `target`, with its distance in MapKit's map-point
    /// units. Map points (not meters) are what a screen-point tolerance converts into, so the two
    /// compare directly at any zoom or latitude — see `nearestStreet`.
    static func nearestPoint(on lines: [[CLLocationCoordinate2D]], to target: CLLocationCoordinate2D) -> NearestOnLine? {
        let p = MKMapPoint(target)
        var best: NearestOnLine?
        for line in lines where line.count >= 2 {
            var a = MKMapPoint(line[0])
            for i in 1..<line.count {
                let b = MKMapPoint(line[i])
                let dx = b.x - a.x, dy = b.y - a.y
                let lenSq = dx * dx + dy * dy
                let t = lenSq > 0 ? max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq)) : 0
                let proj = MKMapPoint(x: a.x + t * dx, y: a.y + t * dy)
                let d = planarDistance(proj, p)
                if best == nil || d < best!.distance {
                    best = NearestOnLine(coordinate: proj.coordinate, distance: d)
                }
                a = b
            }
        }
        return best
    }

    /// The street passing closest to `target`, within `toleranceMapPoints` ("a finger's reach" on
    /// screen, already converted to map points by the caller since that depends on zoom).
    static func nearestStreet(in streets: [StreetFeature], near target: CLLocationCoordinate2D,
                               toleranceMapPoints: Double) -> (StreetFeature, CLLocationCoordinate2D)? {
        // A generous box pre-filter to skip most streets cheaply; the real check is the exact
        // distance below, so this only needs to never exclude a true match.
        let pad = 0.02
        let box = GeoBox(west: target.longitude - pad, south: target.latitude - pad,
                          east: target.longitude + pad, north: target.latitude + pad)
        var best: (StreetFeature, CLLocationCoordinate2D, Double)?
        for street in streets {
            guard street.box.intersects(box) else { continue }
            guard let hit = nearestPoint(on: street.lines, to: target) else { continue }
            if hit.distance <= toleranceMapPoints, best == nil || hit.distance < best!.2 {
                best = (street, hit.coordinate, hit.distance)
            }
        }
        return best.map { ($0.0, $0.1) }
    }

    /// The bay closest to `target` within a finger's reach.
    static func nearestBay(in bays: [BayFeature], near target: CLLocationCoordinate2D, toleranceMapPoints: Double) -> BayFeature? {
        var best: (BayFeature, Double)?
        for bay in bays {
            guard let hit = nearestPoint(on: bay.lines, to: target), hit.distance <= toleranceMapPoints else { continue }
            if best == nil || hit.distance < best!.1 { best = (bay, hit.distance) }
        }
        return best?.0
    }

    // MARK: - Zoom math (mirrors app.js's Mapbox zoom stops)

    /// A Mapbox-style zoom level from the map's visible span, so the thresholds and interpolation
    /// stops copied from app.js (PARKING_STREET_ZOOM, the fill/line-width stops) line up.
    static func zoomLevel(span: MKCoordinateSpan, viewWidthPoints: Double) -> Double {
        guard span.longitudeDelta > 0, viewWidthPoints > 0 else { return 0 }
        return log2(360 * (viewWidthPoints / 256) / span.longitudeDelta)
    }

    /// How wide the map is across its middle, in degrees of longitude. The region's span is the box around everything in
    /// view, so it grows when the map is turned or tilted, and changes as a drive turns corners; this doesn't.
    @MainActor static func width(of mapView: MKMapView) -> Double {
        let b = mapView.bounds
        guard b.width > 0 else { return mapView.region.span.longitudeDelta }
        let left = MKMapPoint(mapView.convert(CGPoint(x: b.minX, y: b.midY), toCoordinateFrom: mapView))
        let right = MKMapPoint(mapView.convert(CGPoint(x: b.maxX, y: b.midY), toCoordinateFrom: mapView))
        return planarDistance(left, right) / MKMapSize.world.width * 360
    }

    /// Mapbox GL's `interpolate` with `linear`, between zoom stops sorted by zoom.
    static func interpolate(_ zoom: Double, _ stops: [(Double, Double)]) -> Double {
        guard var prev = stops.first else { return 0 }
        if zoom <= prev.0 { return prev.1 }
        for stop in stops.dropFirst() {
            if zoom <= stop.0 {
                let t = (zoom - prev.0) / (stop.0 - prev.0)
                return prev.1 + t * (stop.1 - prev.1)
            }
            prev = stop
        }
        return prev.1
    }
}

extension GeoBox {
    /// The box a map region covers, for `AppModel.mapMoved(to:)`.
    init(_ region: MKCoordinateRegion) {
        self.init(west: region.center.longitude - region.span.longitudeDelta / 2,
                   south: region.center.latitude - region.span.latitudeDelta / 2,
                   east: region.center.longitude + region.span.longitudeDelta / 2,
                   north: region.center.latitude + region.span.latitudeDelta / 2)
    }

    func contains(_ o: GeoBox) -> Bool { west <= o.west && east >= o.east && south <= o.south && north >= o.north }
}

extension CLLocationCoordinate2D {
    /// The point `metres` away in the direction `bearing` (degrees). Good enough for street distances.
    func moved(_ metres: Double, towards bearing: Double) -> CLLocationCoordinate2D {
        let r = bearing * .pi / 180
        return CLLocationCoordinate2D(latitude: latitude + metres * cos(r) / 111_320,
                                      longitude: longitude + metres * sin(r) / (111_320 * cos(latitude * .pi / 180)))
    }
}

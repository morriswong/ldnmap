import MapKit

// MARK: - Overlay classes
//
// One overlay per status (not per zone or street) so a dense borough never means thousands of
// MKOverlay objects — grouping is the whole answer to "is MapKit fast enough".

/// A faint fill + outline for every zone sharing one status, drawn as a single shape.
final class ZoneStatusOverlay: MKMultiPolygon {
    let status: ParkingStatus
    init(status: ParkingStatus, polygons: [MKPolygon]) {
        self.status = status
        super.init(polygons)
    }
}

/// Boroughs with no published zone boundaries: a dashed grey outline, never coloured by status.
final class BoroughOutlineOverlay: MKMultiPolygon {}

/// The Congestion Charge zone: a dashed orange outline.
final class CongestionZoneOverlay: MKMultiPolygon {}

/// Every street sharing one status, or (when `isRedRoute`) every TfL red route regardless of its
/// rule's status — red routes override whatever the zone underneath them says.
final class StreetStatusOverlay: MKMultiPolyline {
    let status: ParkingStatus
    let isRedRoute: Bool
    init(status: ParkingStatus, isRedRoute: Bool, polylines: [MKPolyline]) {
        self.status = status
        self.isRedRoute = isRedRoute
        super.init(polylines)
    }
}

/// Every single bay or yellow line sharing one status.
final class BayStatusOverlay: MKMultiPolyline {
    let status: ParkingStatus
    init(status: ParkingStatus, polylines: [MKPolyline]) {
        self.status = status
        super.init(polylines)
    }
}

/// The selected zone or street, drawn on top in a highlight colour.
final class SelectionOverlay: NSObject, MKOverlay {
    enum Shape { case zone(MKMultiPolygon); case street(MKMultiPolyline) }
    let shape: Shape
    let coordinate: CLLocationCoordinate2D
    let boundingMapRect: MKMapRect
    init(_ shape: Shape) {
        self.shape = shape
        switch shape {
        case .zone(let p): coordinate = p.coordinate; boundingMapRect = p.boundingMapRect
        case .street(let p): coordinate = p.coordinate; boundingMapRect = p.boundingMapRect
        }
    }
}

// MARK: - Grouping (pure: no MKMapView)

/// One MKPolygon or MKPolyline group per status, plus the ids that went into each group. The ids
/// are what `ParkingMapView.Coordinator` hashes into a signature to tell whether a group actually
/// changed since last time — so an unaffected status's overlay is left alone, not rebuilt.
struct ZoneGrouping {
    var polysByStatus: [ParkingStatus: [MKPolygon]] = [:]
    var idsByStatus: [ParkingStatus: [Int]] = [:]
    var outlinePolys: [MKPolygon] = []
    var outlineIds: [Int] = []
}

struct StreetGrouping {
    var polysByStatus: [ParkingStatus: [MKPolyline]] = [:]
    var idsByStatus: [ParkingStatus: [String]] = [:]
    var redPolys: [MKPolyline] = []
    var redIds: [String] = []
}

enum ParkingOverlayGrouping {

    static func makePolygon(_ rings: [[CLLocationCoordinate2D]]) -> MKPolygon {
        guard var outer = rings.first, !outer.isEmpty else {
            var p = [CLLocationCoordinate2D(latitude: 0, longitude: 0)]
            return MKPolygon(coordinates: &p, count: 1)
        }
        let holes = rings.dropFirst().filter { !$0.isEmpty }.map { ring -> MKPolygon in
            var coords = ring
            return MKPolygon(coordinates: &coords, count: coords.count)
        }
        return MKPolygon(coordinates: &outer, count: outer.count, interiorPolygons: holes.isEmpty ? nil : holes)
    }

    static func makePolyline(_ line: [CLLocationCoordinate2D]) -> MKPolyline {
        var coords = line
        return MKPolyline(coordinates: &coords, count: coords.count)
    }

    /// Buckets every zone's polygon(s) by its rule's status at the moment the caller resolved
    /// `statuses` for; boroughs with no boundaries (`isOutline`) are kept apart, uncoloured.
    static func groupZones(_ zones: [ZoneFeature], statuses: [String: ParkingStatus]) -> ZoneGrouping {
        var g = ZoneGrouping()
        for zone in zones {
            let polys = zone.polygons.map(makePolygon)
            if zone.isOutline {
                g.outlinePolys.append(contentsOf: polys)
                g.outlineIds.append(zone.id)
            } else {
                let status = zone.ruleKey.flatMap { statuses[$0] } ?? .unknown
                g.polysByStatus[status, default: []].append(contentsOf: polys)
                g.idsByStatus[status, default: []].append(zone.id)
            }
        }
        return g
    }

    /// Buckets every street by its rule's status; a red route (TfL) always goes in `redPolys`,
    /// overriding whatever its rule would otherwise say.
    static func groupStreets(_ streets: [StreetFeature], statuses: [String: ParkingStatus]) -> StreetGrouping {
        var g = StreetGrouping()
        for street in streets {
            let lines = street.lines.map(makePolyline)
            if street.isRedRoute {
                g.redPolys.append(contentsOf: lines)
                g.redIds.append(street.id)
            } else {
                let status = statuses[street.ruleKey] ?? .unknown
                g.polysByStatus[status, default: []].append(contentsOf: lines)
                g.idsByStatus[status, default: []].append(street.id)
            }
        }
        return g
    }

    /// A signature for a set of feature ids, independent of their order: equal signatures mean a
    /// group's membership (so its geometry) is unchanged since last time, and its overlay can be
    /// left alone instead of rebuilt and swapped.
    static func signature<ID: Hashable>(_ ids: [ID]) -> Int {
        var hasher = Hasher()
        for id in ids.sorted(by: { String(describing: $0) < String(describing: $1) }) {
            hasher.combine(id)
        }
        return hasher.finalize()
    }
}

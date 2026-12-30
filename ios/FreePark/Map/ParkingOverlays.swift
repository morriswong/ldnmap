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

/// The ULEZ: a plain outline, as dashes on one this long take over ten times as long to draw close in.
final class ULEZOverlay: MKMultiPolygon {}

/// Every street sharing one status, or (when `isRedRoute`) every TfL red route regardless of its
/// rule's status — red routes override whatever the zone underneath them says.
final class StreetStatusOverlay: MKMultiPolyline {
    let status: ParkingStatus
    let isRedRoute: Bool
    /// Drawn in dashes over another status: the street's bays aren't all alike.
    let isDashed: Bool
    init(status: ParkingStatus, isRedRoute: Bool, isDashed: Bool = false, polylines: [MKPolyline]) {
        self.status = status
        self.isRedRoute = isRedRoute
        self.isDashed = isDashed
        super.init(polylines)
    }
}

/// The streets outside every zone on the map: thin and faint, as there's little to say about them.
final class OutsideStreetsOverlay: MKMultiPolyline {}

/// One group of streets drawn alike: those with a status, or those with bays of that status among others.
struct StreetGroup: Hashable {
    let status: ParkingStatus
    var isDashed = false
}

/// On satellite photos only: one dark line under every street, and one under every bay, a little wider than the colour
/// on top. Without an edge the colours are lost on pale roofs.
final class EdgeOverlay: MKMultiPolyline {}

/// Every single bay or yellow line sharing one status.
final class BayStatusOverlay: MKMultiPolyline {
    let status: ParkingStatus
    init(status: ParkingStatus, polylines: [MKPolyline]) {
        self.status = status
        super.init(polylines)
    }
}

/// One part of the outline around what's selected. A zone gets a plain line round it. A street or a bay gets a dark ring
/// with a pale gap inside it, and its own colour in the middle: a street's from the lines drawn over the ring, a bay's
/// from a line of its own, so the bays around it can't cover the outline.
final class SelectionOverlay: NSObject, MKOverlay {
    enum Shape { case zone(MKMultiPolygon); case street(MKMultiPolyline); case bay(MKMultiPolyline, ParkingStatus) }
    enum Part { case ring, gap, colour }
    let shape: Shape
    let part: Part
    let coordinate: CLLocationCoordinate2D
    let boundingMapRect: MKMapRect
    init(_ shape: Shape, _ part: Part = .ring) {
        self.shape = shape
        self.part = part
        switch shape {
        case .zone(let p): coordinate = p.coordinate; boundingMapRect = p.boundingMapRect
        case .street(let p), .bay(let p, _): coordinate = p.coordinate; boundingMapRect = p.boundingMapRect
        }
    }
    /// Under the streets, so their own colours show inside the outline.
    var isUnderStreets: Bool { if case .street = shape { return true } else { return false } }
}

// MARK: - Grouping (pure: no MKMapView)

/// What's drawn alike, by status. Only the features: shapes are built once
/// `ParkingMapView.Coordinator` has compared a group's signature with last time's and found it changed, because
/// building them for every zone and street is most of the work.
struct ZoneGrouping {
    var byStatus: [ParkingStatus: [ZoneFeature]] = [:]
    var outlines: [ZoneFeature] = []
}

struct StreetGrouping {
    var byStatus: [ParkingStatus: [StreetFeature]] = [:]
    /// Streets whose bays differ, by the second of the two statuses they're drawn in.
    var dashedByStatus: [ParkingStatus: [StreetFeature]] = [:]
    var red: [StreetFeature] = []
    /// Outside every zone on the map, but for those where nobody can park: lines there would only be in the way.
    var outside: [StreetFeature] = []
}

/// What the zones, streets and bays on the map were last drawn from. Most updates (a tap, a new position, a banner) change
/// none of it, and grouping ten thousand streets again to find that out takes longer than a frame.
struct DrawnFrom {
    let zones: [ZoneFeature], streets: [StreetFeature], bays: [BayFeature]
    let statuses: [String: ParkingStatus]
    /// `AppModel.streetsVersion`, which also stands for what `AppModel.bayStatuses(on:)` would say.
    let streetsVersion: Int

    func isSame(as o: DrawnFrom) -> Bool {
        streetsVersion == o.streetsVersion && Self.isSame(zones, o.zones) && Self.isSame(streets, o.streets) && Self.isSame(bays, o.bays)
            && statuses == o.statuses
    }

    /// The very same array, not only an equal one. Both are held here, so neither's memory can have been used again.
    private static func isSame<T>(_ a: [T], _ b: [T]) -> Bool {
        a.count == b.count && a.withUnsafeBufferPointer { x in b.withUnsafeBufferPointer { y in x.baseAddress == y.baseAddress } }
    }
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

    /// Buckets every zone by its rule's status at the moment the caller resolved
    /// `statuses` for; boroughs with no boundaries (`isOutline`) are kept apart, uncoloured.
    static func groupZones(_ zones: [ZoneFeature], statuses: [String: ParkingStatus]) -> ZoneGrouping {
        var g = ZoneGrouping()
        for zone in zones {
            if zone.isOutline { g.outlines.append(zone) }
            else { g.byStatus[zone.ruleKey.flatMap { statuses[$0] } ?? .unknown, default: []].append(zone) }
        }
        return g
    }

    /// What a driver would rather find, first.
    private static let mostUseful: [ParkingStatus] = [.free, .ctrl, .permit, .reserved, .unknown, .tfl]

    /// Buckets every street by its rule's status; a red route (TfL) always goes in `red`,
    /// overriding whatever its rule would otherwise say. Where a street's own bays are known
    /// (`AppModel.bayStatuses(on:)`) they decide instead: one status is drawn like any other, several as
    /// dashes of two colours, so none of them looks certain, and none at all leaves the street out.
    static func groupStreets(_ streets: [StreetFeature], statuses: [String: ParkingStatus],
                             bayStatuses: (StreetFeature) -> Set<ParkingStatus>? = { _ in nil }) -> StreetGrouping {
        var g = StreetGrouping()
        for street in streets {
            if street.isRedRoute { g.red.append(street) } else if let noZone = street.noZone { if noZone != .noParking { g.outside.append(street) } } else {
                var status = statuses[street.ruleKey] ?? .unknown
                if let own = bayStatuses(street) {
                    let found = mostUseful.filter { own.contains($0) }
                    guard let best = found.first, let worst = found.last else { continue }
                    status = worst
                    if best != worst { g.dashedByStatus[best, default: []].append(street) }
                }
                g.byStatus[status, default: []].append(street)
            }
        }
        return g
    }

    /// A signature for a group, whatever order it's in: equal ones mean the group (so its geometry) is unchanged since
    /// last time, and its overlay can be left alone instead of rebuilt and swapped. nil for an empty group.
    /// Adding the hashes up is far quicker than sorting thousands of ids first.
    static func signature<Items: Collection>(_ items: Items) -> Int? where Items.Element: Hashable {
        items.isEmpty ? nil : items.reduce(items.count) { $0 &+ $1.hashValue }
    }

    /// By place as well as id: ids are only numbers in a borough's file, so a newer copy of a tile can use one for another street.
    static func signature(of streets: [StreetFeature]) -> Int? {
        signature(streets.lazy.map { street -> Int in
            var hasher = Hasher()
            hasher.combine(street.id); hasher.combine(street.box)
            return hasher.finalize()
        })
    }
}

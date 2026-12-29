import CoreLocation
import Foundation

/// Plain decoding of the website's GeoJSON and tile JSON (see data/parking/README.md and
/// tools/tile_parking.py). Free functions, not methods, so they can run inside a detached `Task`
/// without capturing `ParkingStore` itself.

struct ParkingTileIndex: Sendable {
    let lngStep: Double
    let latStep: Double
    let boroughKeys: [String: Set<String>]   // borough id -> its tile keys, "x_y"
}

func parseTileIndex(_ data: Data) throws -> ParkingTileIndex {
    guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let lng = obj["lng"] as? Double, let lat = obj["lat"] as? Double,
          let b = obj["b"] as? [String: [String]] else {
        throw ParkingDataError.decode
    }
    var keys: [String: Set<String>] = [:]
    for (borough, list) in b { keys[borough] = Set(list) }
    return ParkingTileIndex(lngStep: lng, latStep: lat, boroughKeys: keys)
}

/// zones.geojson: `Polygon` or `MultiPolygon` features, each `b`/`zone`/`rule`, an `outline: 1`
/// borough-boundary feature standing in for a borough with no published zone boundaries.
func parseZones(_ data: Data) throws -> [ZoneFeature] {
    guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let features = obj["features"] as? [[String: Any]] else {
        throw ParkingDataError.decode
    }
    var zones: [ZoneFeature] = []
    zones.reserveCapacity(features.count)
    for (i, f) in features.enumerated() {
        guard let props = f["properties"] as? [String: Any],
              let geom = f["geometry"] as? [String: Any],
              let type = geom["type"] as? String,
              let coordinates = geom["coordinates"] else { continue }
        let polygons = try polygonsFrom(type: type, coordinates: coordinates)
        let rule = props["rule"] as? String
        var label: CLLocationCoordinate2D?
        if let lx = props["lx"] as? Double, let ly = props["ly"] as? Double {
            label = CLLocationCoordinate2D(latitude: ly, longitude: lx)
        }
        zones.append(ZoneFeature(
            id: i,
            borough: props["b"] as? String ?? "",
            zone: props["zone"] as? String ?? "",
            ruleKey: (rule?.isEmpty == false) ? rule : nil,
            isOutline: isTruthy(props["outline"]),
            label: label,
            polygons: polygons,
            box: box(ofRings: polygons)
        ))
    }
    return zones
}

/// A tile's `"s"` array (`{"s": [...], "k": [...], "m": [...]}`, tools/tile_parking.py); only
/// streets are needed. `borough` comes from the request path, not the JSON, since a tile file
/// never repeats which borough it belongs to.
func parseStreets(_ data: Data, borough: String) throws -> [StreetFeature] {
    guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        throw ParkingDataError.decode
    }
    // A tile can legitimately hold no streets (kerb/machines only); that is not a decode failure.
    guard let features = obj["s"] as? [[String: Any]] else { return [] }
    var out: [StreetFeature] = []
    out.reserveCapacity(features.count)
    for f in features {
        guard let props = f["properties"] as? [String: Any],
              let n = props["n"] as? Int,
              let geom = f["geometry"] as? [String: Any],
              let type = geom["type"] as? String,
              let coordinates = geom["coordinates"] else { continue }
        guard let lines = try? linesFrom(type: type, coordinates: coordinates), !lines.isEmpty else { continue }
        out.append(StreetFeature(
            id: "\(borough):\(n)",
            borough: borough,
            name: props["name"] as? String,
            zone: props["zone"] as? String ?? "",
            ruleKey: props["rule"] as? String ?? "",
            isRedRoute: isTruthy(props["tfl"]),
            roadClass: (props["cls"] as? Int) ?? 5,
            lines: lines,
            box: box(ofLines: lines)
        ))
    }
    return out
}

/// The tile keys ("x_y") that touch `box`, by floor division as tools/tile_parking.py does it
/// (`math.floor`, not truncation, since a tile west of the prime meridian has a negative x).
func tileKeys(for box: GeoBox, index: ParkingTileIndex) -> [String] {
    let x0 = floorDiv(box.west, index.lngStep), x1 = floorDiv(box.east, index.lngStep)
    let y0 = floorDiv(box.south, index.latStep), y1 = floorDiv(box.north, index.latStep)
    guard x0 <= x1, y0 <= y1 else { return [] }
    var keys: [String] = []
    keys.reserveCapacity((x1 - x0 + 1) * (y1 - y0 + 1))
    for x in x0...x1 {
        for y in y0...y1 {
            keys.append("\(x)_\(y)")
        }
    }
    return keys
}

private func floorDiv(_ value: Double, _ step: Double) -> Int { Int(floor(value / step)) }

// MARK: - Geometry

private func isTruthy(_ v: Any?) -> Bool {
    if let i = v as? Int { return i != 0 }
    if let b = v as? Bool { return b }
    return false
}

private func point(_ p: [Double]) -> CLLocationCoordinate2D? {
    guard p.count >= 2 else { return nil }
    return CLLocationCoordinate2D(latitude: p[1], longitude: p[0])
}

private func ring(_ r: [[Double]]) -> [CLLocationCoordinate2D] { r.compactMap(point) }

/// `Polygon` coordinates are rings (outer first, then holes); `MultiPolygon` coordinates are a
/// list of those. Both come back as `[[[CLLocationCoordinate2D]]]` (polygons -> rings -> points),
/// matching `ZoneFeature.polygons` and `AppModel`'s congestion-zone shape alike.
func polygonsFrom(type: String, coordinates: Any) throws -> [[[CLLocationCoordinate2D]]] {
    switch type {
    case "Polygon":
        guard let rings = coordinates as? [[[Double]]] else { throw ParkingDataError.decode }
        return [rings.map(ring)]
    case "MultiPolygon":
        guard let polys = coordinates as? [[[[Double]]]] else { throw ParkingDataError.decode }
        return polys.map { $0.map(ring) }
    default:
        throw ParkingDataError.decode
    }
}

private func linesFrom(type: String, coordinates: Any) throws -> [[CLLocationCoordinate2D]] {
    switch type {
    case "LineString":
        guard let pts = coordinates as? [[Double]] else { throw ParkingDataError.decode }
        return [ring(pts)]
    case "MultiLineString":
        guard let parts = coordinates as? [[[Double]]] else { throw ParkingDataError.decode }
        return parts.map(ring)
    default:
        throw ParkingDataError.decode
    }
}

func box(ofRings polygons: [[[CLLocationCoordinate2D]]]) -> GeoBox {
    box(ofPoints: polygons.flatMap { $0.flatMap { $0 } })
}

func box(ofLines lines: [[CLLocationCoordinate2D]]) -> GeoBox {
    box(ofPoints: lines.flatMap { $0 })
}

private func box(ofPoints points: [CLLocationCoordinate2D]) -> GeoBox {
    guard let first = points.first else { return GeoBox(west: 0, south: 0, east: 0, north: 0) }
    var west = first.longitude, east = first.longitude
    var south = first.latitude, north = first.latitude
    for p in points.dropFirst() {
        west = min(west, p.longitude); east = max(east, p.longitude)
        south = min(south, p.latitude); north = max(north, p.latitude)
    }
    return GeoBox(west: west, south: south, east: east, north: north)
}

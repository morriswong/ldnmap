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
            name: (props["name"] as? String).flatMap { $0.isEmpty ? nil : $0 },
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

/// One tile of the streets no council's data has (tools/build_app_streets.py): a list of
/// [borough, name, class, no parking (1: a red route, 2: on either side), zone, rule, its council has unmapped zones, lines].
/// `key` is the tile's "x_y".
func parseOtherStreets(_ data: Data, key: String) throws -> [StreetFeature] {
    guard let rows = try? JSONSerialization.jsonObject(with: data) as? [NSArray] else { throw ParkingDataError.decode }
    return try rows.enumerated().map { i, row in
        guard row.count == 8, let borough = row[0] as? String, let name = row[1] as? String, let roadClass = row[2] as? Int, let ban = row[3] as? Int,
              let zone = row[4] as? String, let rule = row[5] as? String, let packed = row[7] as? [NSArray] else { throw ParkingDataError.decode }
        let lines = try packed.map(steps)
        return StreetFeature(id: "o:\(key):\(i)", borough: borough, name: name.isEmpty ? nil : name, zone: zone, ruleKey: rule,
                             isRedRoute: ban == 1, roadClass: roadClass, lines: lines, box: box(ofLines: lines),
                             noZone: ban == 2 ? .noParking : !rule.isEmpty ? nil : isTruthy(row[6]) ? .notAllMapped : .noneKnown)
    }
}

/// [x, y, dx, dy, …] in units of 0.00001 degree: the first point, then the steps from each to the next.
private func steps(_ packed: NSArray) throws -> [CLLocationCoordinate2D] {
    var x = 0, y = 0, out: [CLLocationCoordinate2D] = []
    out.reserveCapacity(packed.count / 2)
    for i in stride(from: 0, to: packed.count - 1, by: 2) {
        guard let dx = packed[i] as? Int, let dy = packed[i + 1] as? Int else { throw ParkingDataError.decode }
        x += dx; y += dy
        out.append(CLLocationCoordinate2D(latitude: Double(y) / 100_000, longitude: Double(x) / 100_000))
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

/// One line or ring of [longitude, latitude] pairs. Walked by hand: casting a whole borough to `[[[Double]]]` checks and
/// copies it at every level, which takes several times as long.
private func ring(_ json: Any) throws -> [CLLocationCoordinate2D] {
    guard let pairs = json as? NSArray else { throw ParkingDataError.decode }
    var out: [CLLocationCoordinate2D] = []
    out.reserveCapacity(pairs.count)
    for case let pair as NSArray in pairs where pair.count >= 2 {
        guard let lng = pair[0] as? NSNumber, let lat = pair[1] as? NSNumber else { throw ParkingDataError.decode }
        out.append(CLLocationCoordinate2D(latitude: lat.doubleValue, longitude: lng.doubleValue))
    }
    return out
}

private func each<T>(_ json: Any, _ read: (Any) throws -> T) throws -> [T] {
    guard let list = json as? NSArray else { throw ParkingDataError.decode }
    return try list.map(read)
}

/// `Polygon` coordinates are rings (outer first, then holes); `MultiPolygon` coordinates are a
/// list of those. Both come back as `[[[CLLocationCoordinate2D]]]` (polygons -> rings -> points),
/// matching `ZoneFeature.polygons` and `AppModel`'s congestion-zone shape alike.
func polygonsFrom(type: String, coordinates: Any) throws -> [[[CLLocationCoordinate2D]]] {
    switch type {
    case "Polygon": return [try each(coordinates, ring)]
    case "MultiPolygon": return try each(coordinates) { try each($0, ring) }
    default: throw ParkingDataError.decode
    }
}

private func linesFrom(type: String, coordinates: Any) throws -> [[CLLocationCoordinate2D]] {
    switch type {
    case "LineString": return [try ring(coordinates)]
    case "MultiLineString": return try each(coordinates, ring)
    default: throw ParkingDataError.decode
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

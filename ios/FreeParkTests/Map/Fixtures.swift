import CoreLocation
import Foundation

// Development/measurement fixtures: RulesProviding and ParkingDataProviding that read the real
// files from the repo's data folder directly off disk (not from any app bundle — the rules and
// data targets' own loaders are stubs for now, and project.yml doesn't bundle per-borough street
// files yet). Used to run the real app against real geometry on the simulator while the rules and
// data work lands, and by MapPerformanceTests. Statuses are a simple deterministic hash, not the
// website's actual rules — only the shapes and counts need to be real for this.
//
// `#filePath` points at this file inside the checked-out repo, so walking up from it finds the
// repo root without hardcoding a machine path.
private let repoRoot: URL = {
    URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()   // Fixtures.swift -> Map/
        .deletingLastPathComponent()   // Map/ -> FreeParkTests/
        .deletingLastPathComponent()   // FreeParkTests/ -> ios/
        .deletingLastPathComponent()   // ios/ -> repo root
}()

// MARK: - GeoJSON parsing (shared by zones, streets and the CCZ — all plain [lon, lat] arrays)

private enum GeoJSON {
    static func load(_ relativePath: String) -> [[String: Any]] {
        let url = repoRoot.appendingPathComponent(relativePath)
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let features = json["features"] as? [[String: Any]] else { return [] }
        return features
    }

    static func coordinate(_ pair: [Double]) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: pair.count > 1 ? pair[1] : 0, longitude: pair.first ?? 0)
    }

    static func ring(_ raw: [[Double]]) -> [CLLocationCoordinate2D] { raw.map(coordinate) }

    /// `Polygon` -> one polygon (rings); `MultiPolygon` -> several. Always returned as the latter.
    static func polygons(_ geometry: [String: Any]) -> [[[CLLocationCoordinate2D]]] {
        guard let type = geometry["type"] as? String else { return [] }
        if type == "Polygon", let rings = geometry["coordinates"] as? [[[Double]]] {
            return [rings.map(ring)]
        }
        if type == "MultiPolygon", let polys = geometry["coordinates"] as? [[[[Double]]]] {
            return polys.map { $0.map(ring) }
        }
        return []
    }

    /// `LineString` -> one line; `MultiLineString` -> several.
    static func lines(_ geometry: [String: Any]) -> [[CLLocationCoordinate2D]] {
        guard let type = geometry["type"] as? String else { return [] }
        if type == "LineString", let line = geometry["coordinates"] as? [[Double]] {
            return [ring(line)]
        }
        if type == "MultiLineString", let lines = geometry["coordinates"] as? [[[Double]]] {
            return lines.map(ring)
        }
        return []
    }

    static func box(of polygons: [[[CLLocationCoordinate2D]]]) -> GeoBox {
        box(of: polygons.flatMap { $0 })
    }

    static func box(of lines: [[CLLocationCoordinate2D]]) -> GeoBox {
        var west = Double.greatestFiniteMagnitude, east = -Double.greatestFiniteMagnitude
        var south = Double.greatestFiniteMagnitude, north = -Double.greatestFiniteMagnitude
        for line in lines {
            for p in line {
                west = min(west, p.longitude); east = max(east, p.longitude)
                south = min(south, p.latitude); north = max(north, p.latitude)
            }
        }
        if west > east { return GeoBox(west: 0, south: 0, east: 0, north: 0) }
        return GeoBox(west: west, south: south, east: east, north: north)
    }
}

// MARK: - ParkingDataProviding fixture

final class DevParkingData: ParkingDataProviding, @unchecked Sendable {
    /// Streets are only published for these two boroughs in the repo today; that's enough to
    /// measure a dense street view (Westminster/Soho).
    static let streetBoroughs = ["westminster", "camden"]

    private let zonesCache = Cache<[ZoneFeature]>()
    private let streetsCache = Cache<[StreetFeature]>()

    func loadZones() async throws -> [ZoneFeature] {
        if let cached = zonesCache.value { return cached }
        let features = GeoJSON.load("data/parking/zones.geojson")
        let zones = features.enumerated().map { index, feature -> ZoneFeature in
            let props = feature["properties"] as? [String: Any] ?? [:]
            let polygons = GeoJSON.polygons(feature["geometry"] as? [String: Any] ?? [:])
            let label: CLLocationCoordinate2D?
            if let lx = props["lx"] as? Double, let ly = props["ly"] as? Double {
                label = CLLocationCoordinate2D(latitude: ly, longitude: lx)
            } else { label = nil }
            return ZoneFeature(id: index, borough: props["b"] as? String ?? "", zone: props["zone"] as? String ?? "",
                                ruleKey: props["rule"] as? String, isOutline: props["outline"] != nil,
                                label: label, polygons: polygons, box: GeoJSON.box(of: polygons))
        }
        zonesCache.value = zones
        return zones
    }

    func loadCongestionZone() async throws -> [[[CLLocationCoordinate2D]]] {
        GeoJSON.load("data/ccz.geojson").first.map { GeoJSON.polygons($0["geometry"] as? [String: Any] ?? [:]) } ?? []
    }

    func streets(in box: GeoBox) async throws -> [StreetFeature] {
        if streetsCache.value == nil { streetsCache.value = loadAllStreets() }
        return (streetsCache.value ?? []).filter { $0.box.intersects(box) }
    }

    private func loadAllStreets() -> [StreetFeature] {
        Self.streetBoroughs.flatMap { borough -> [StreetFeature] in
            GeoJSON.load("data/parking/\(borough)/streets.geojson").enumerated().map { index, feature in
                let props = feature["properties"] as? [String: Any] ?? [:]
                let lines = GeoJSON.lines(feature["geometry"] as? [String: Any] ?? [:])
                return StreetFeature(id: "\(borough):\(index)", borough: borough, name: props["name"] as? String,
                                      zone: props["zone"] as? String ?? "", ruleKey: props["rule"] as? String ?? "\(borough):",
                                      isRedRoute: (props["tfl"] as? Int) == 1, roadClass: props["cls"] as? Int ?? 5,
                                      lines: lines, box: GeoJSON.box(of: lines))
            }
        }
    }
}

/// A plain mutable box: these fixtures aren't actors, but `ParkingDataProviding` requires
/// `Sendable`, so the class as a whole is `@unchecked Sendable` — fine for a dev-only fixture that
/// never touches these caches from two threads at once in practice.
private final class Cache<T> { var value: T? }

// MARK: - RulesProviding fixture

@MainActor final class DevRules: RulesProviding {
    private var cczPolygons: [[[CLLocationCoordinate2D]]]?

    func moment(for date: Date) -> ParkingMoment {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/London")!
        let day = (cal.component(.weekday, from: date) - 1) % 7   // Calendar: 1 = Sunday
        let minutes = cal.component(.hour, from: date) * 60 + cal.component(.minute, from: date)
        return ParkingMoment(day: day, minutes: minutes, isEventDay: false, bankHoliday: nil)
    }

    /// Not the website's rules — a deterministic hash per rule key and hour, just so the map has a
    /// believable mix of colours to measure and screenshot against.
    func statuses(at moment: ParkingMoment) -> [String: ParkingStatus] {
        let ruleKeys = DevRules.allRuleKeys()
        let bucket = moment.minutes / 60
        let options: [ParkingStatus] = [.ctrl, .free, .permit, .unknown]
        var result: [String: ParkingStatus] = [:]
        for key in ruleKeys {
            let h = abs(key.hashValue &+ bucket &* 2_654_435_761)
            result[key] = options[h % options.count]
        }
        return result
    }

    func card(for selection: MapSelection, at moment: ParkingMoment) -> ParkingCard {
        switch selection {
        case .zone(let z): return ParkingCard(title: "Zone \(z.zone)", subtitle: z.borough, status: .unknown,
                                               statusText: "Dev fixture", rows: [])
        case .street(let s, _): return ParkingCard(title: s.name ?? "Street", subtitle: s.borough, status: .unknown,
                                                    statusText: "Dev fixture", rows: [])
        }
    }

    func hasEventDays(ruleKey: String) -> Bool { false }

    func congestion(at date: Date) -> CongestionStatus { CongestionStatus(isCharging: false, text: "Dev fixture") }

    func isInCongestionZone(_ c: CLLocationCoordinate2D) -> Bool {
        if cczPolygons == nil {
            cczPolygons = GeoJSON.load("data/ccz.geojson").first.map { GeoJSON.polygons($0["geometry"] as? [String: Any] ?? [:]) } ?? []
        }
        return (cczPolygons ?? []).contains { MapGeometry.pointInPolygon(c, rings: $0) }
    }

    /// Every "<borough>:<zone>" key in rules.json, so `statuses(at:)` covers every real rule.
    static func allRuleKeys() -> [String] {
        let url = repoRoot.appendingPathComponent("data/parking/rules.json")
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rules = json["rules"] as? [String: Any] else { return [] }
        return Array(rules.keys)
    }
}

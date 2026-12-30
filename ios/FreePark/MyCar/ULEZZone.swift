import CoreLocation
import Foundation
import MapKit
import Observation

/// Where the Ultra Low Emission Zone is: nearly all of Greater London, from TfL's own boundary (tools/build_ulez.py).
@MainActor @Observable final class ULEZZone {
    static let shared = ULEZZone()

    /// Polygons, then rings (the outer one first, then holes), then points. Empty until it has loaded.
    private(set) var polygons: [[[CLLocationCoordinate2D]]] = []
    @ObservationIgnored private var loading: Task<[[[CLLocationCoordinate2D]]], Never>?

    init(polygons: [[[CLLocationCoordinate2D]]] = []) { self.polygons = polygons }

    /// Reads the bundled file away from the main thread, once however often it's asked.
    func load() async {
        guard polygons.isEmpty else { return }
        let task = loading ?? Task.detached(priority: .utility) { Self.read() }
        loading = task
        let found = await task.value
        if polygons.isEmpty { polygons = found }
    }

    nonisolated private static func read() -> [[[CLLocationCoordinate2D]]] {
        guard let url = Bundle.freePark.url(forResource: "ulez", withExtension: "geojson"), let data = try? Data(contentsOf: url),
              let file = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let geometry = (file["features"] as? [[String: Any]])?.first?["geometry"] as? [String: Any],
              let type = geometry["type"] as? String, let coordinates = geometry["coordinates"] else { return [] }
        return (try? polygonsFrom(type: type, coordinates: coordinates)) ?? []
    }

    func contains(_ c: CLLocationCoordinate2D) -> Bool { polygons.contains { MapGeometry.pointInPolygon(c, rings: $0) } }

    /// Within about 50 m of the boundary, where the line isn't exact enough to say which side a street or a car is on.
    func isNearEdge(_ c: CLLocationCoordinate2D) -> Bool {
        guard let hit = MapGeometry.nearestPoint(on: polygons.flatMap { $0 }, to: c) else { return false }
        return hit.distance <= 50 * MKMapPointsPerMeterAtLatitude(c.latitude)
    }
}

extension AppModel {
    /// A short line about the ULEZ at a place, for the driver's own car when there is one. nil until the zone has loaded.
    func ulezNote(at c: CLLocationCoordinate2D) -> String? { ulezNote(at: c, zone: .shared, today: Date()) }

    func ulezNote(at c: CLLocationCoordinate2D, zone: ULEZZone, today: Date) -> String? {
        guard !zone.polygons.isEmpty else { return nil }
        if zone.isNearEdge(c) { return "At the edge of the ULEZ: check the signs" }
        guard zone.contains(c) else { return "Outside the ULEZ" }
        let day = ParkedText.london.dateComponents([.month, .day], from: today)
        if isNow, day.month == 12, day.day == 25 { return "In the ULEZ: no charge on Christmas Day" }
        switch car.flatMap({ ULEZ($0, now: today) })?.answer {
        case .noCharge: return "In the ULEZ: probably no charge for your car"
        case .charge: return "In the ULEZ: probably \(ULEZ.price) on any day you drive"
        default: return "In the ULEZ: \(ULEZ.price) on any day you drive, unless your car meets the standard"
        }
    }
}

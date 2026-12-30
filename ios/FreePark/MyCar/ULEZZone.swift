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

    enum Side { case inside, edge, outside }
    func side(_ c: CLLocationCoordinate2D) -> Side { isNearEdge(c) ? .edge : contains(c) ? .inside : .outside }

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
        zone.polygons.isEmpty ? nil : ulezNote(zone.side(c), today: today)
    }
    private func ulezNote(_ side: ULEZZone.Side, today: Date) -> String {
        switch side {
        case .inside: return "In the ULEZ: \(ulezCost(today: today))"
        case .edge: return "At the edge of the ULEZ: check the signs"
        case .outside: return "Outside the ULEZ"
        }
    }

    private func ulezCost(today: Date) -> String {
        let day = ParkedText.london.dateComponents([.month, .day], from: today)
        if isNow, day.month == 12, day.day == 25 { return "no charge on Christmas Day" }
        switch car.flatMap({ ULEZ($0, now: today) })?.answer {
        case .noCharge: return "probably no charge for your car"
        case .charge: return "probably \(ULEZ.price) on any day you drive"
        default: return "\(ULEZ.price) on any day you drive, unless your car meets the standard"
        }
    }

    /// One line for a list of streets, by their ids. It goes by the streets themselves: a list can reach over the boundary from
    /// where it was asked for. When they aren't all alike, `marks` has a word for each one the line is about.
    func ulezNotes(for streets: [String: CLLocationCoordinate2D]) -> (line: String, marks: [String: String])? {
        ulezNotes(for: streets, zone: .shared, today: Date())
    }

    func ulezNotes(for streets: [String: CLLocationCoordinate2D], zone: ULEZZone, today: Date) -> (line: String, marks: [String: String])? {
        guard !zone.polygons.isEmpty, !streets.isEmpty else { return nil }
        let sides = streets.mapValues(zone.side), found = Set(sides.values)
        if found.count == 1, let side = found.first { return (ulezNote(side, today: today), [:]) }
        let marks = sides.compactMapValues { side -> String? in
            switch side { case .inside: return "in the ULEZ"; case .edge: return "at the edge of the ULEZ"; case .outside: return nil }
        }
        return (found.contains(.inside) ? "Some of these streets are in the ULEZ: \(ulezCost(today: today))"
                : "Some of these streets are at the edge of the ULEZ: check the signs", marks)
    }
}

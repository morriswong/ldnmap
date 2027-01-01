import CoreLocation
import Foundation

/// What people call each part of London: Apple says "City of Westminster" for Soho. From data/places.json.
enum PlaceNames {
    private struct Place { let name: String, at: CLLocationCoordinate2D, weight: Double }
    private static let all: [Place] = {
        guard let url = Bundle.freePark.url(forResource: "places", withExtension: "json"), let data = try? Data(contentsOf: url),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[Any]] else { return [] }
        return rows.compactMap { row in
            guard row.count == 4, let name = row[0] as? String, let lat = row[1] as? Double, let lng = row[2] as? Double, let weight = row[3] as? Double else { return nil }
            return Place(name: name, at: .init(latitude: lat, longitude: lng), weight: weight)
        }
    }()
    /// Further than this, as a big park is from any of them, the name would mislead.
    private static let reach = 1100.0

    /// The nearest one, and a town counts as nearer than a hamlet.
    static func near(_ c: CLLocationCoordinate2D) -> String? {
        let up = 111_300.0, across = up * cos(c.latitude * .pi / 180)
        let best = all.lazy.map { ($0.name, hypot(($0.at.latitude - c.latitude) * up, ($0.at.longitude - c.longitude) * across) * $0.weight) }.min { $0.1 < $1.1 }
        return best.flatMap { $0.1 < reach ? $0.0 : nil }
    }
}

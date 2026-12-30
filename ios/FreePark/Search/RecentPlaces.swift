import CoreLocation
import Foundation

/// A place chosen before, with where it is: choosing it again needs no look-up and no connection.
struct RecentPlace: Codable, Equatable, Identifiable, Sendable {
    let title: String
    let subtitle: String?
    let latitude, longitude: Double

    var id: String { title + "\n" + (subtitle ?? "") }
    var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
    var isUsable: Bool { !title.isEmpty && CLLocationCoordinate2DIsValid(coordinate) }
}

/// The last few places chosen from search. They say where someone goes, so they're kept on this phone and nowhere
/// else, and never logged.
struct RecentPlaces {
    static let key = "recentPlaces"
    static let most = 5
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// Newest first.
    func load() -> [RecentPlace] {
        guard let data = defaults.data(forKey: Self.key),
              let entries = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
        return Array(entries.compactMap(\.place).filter(\.isUsable).prefix(Self.most))
    }

    func save(_ places: [RecentPlace]) {
        guard !places.isEmpty, let data = try? JSONEncoder().encode(places) else { defaults.removeObject(forKey: Self.key); return }
        defaults.set(data, forKey: Self.key)
    }

    /// One that can't be read doesn't lose the others.
    private struct Entry: Decodable {
        let place: RecentPlace?
        init(from decoder: Decoder) throws { place = try? RecentPlace(from: decoder) }
    }
}

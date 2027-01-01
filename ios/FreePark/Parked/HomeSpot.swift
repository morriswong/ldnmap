import CoreLocation
import Foundation

/// Where the driver lives, because they said so: they have a permit or a space there, so the car can stay.
struct HomeSpot: Codable, Equatable, Sendable {
    let latitude, longitude: Double

    /// As near as a phone can tell that it's the very same space.
    static let sameSpace = 30.0
    /// The streets a driver with a permit parks on when the usual space is taken.
    static let closeBy = 100.0

    var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
    /// Whether the phone is there, rather than out: indoors it can be off by a street.
    func isNear(_ c: CLLocationCoordinate2D?) -> Bool {
        guard let c else { return false }
        return CLLocation(latitude: latitude, longitude: longitude).distance(from: CLLocation(latitude: c.latitude, longitude: c.longitude)) <= 150
    }

    /// Whether a car left here is at home. Beyond the same space, only where parking is known to be allowed at all.
    func covers(_ car: ParkedCar, spot: ParkedSpot?) -> Bool {
        let metres = CLLocation(latitude: latitude, longitude: longitude).distance(from: CLLocation(latitude: car.latitude, longitude: car.longitude))
        if metres <= Self.sameSpace { return true }
        guard metres <= Self.closeBy, let spot else { return false }
        return spot.start != .noParking && spot.start != .check
    }
}

protocol HomeStoring: Sendable {
    func load() -> HomeSpot?
    /// false when it couldn't be saved.
    func save(_ home: HomeSpot?) -> Bool
}

/// Kept like the parked car: encrypted, and only on this phone.
struct HomeStore: HomeStoring {
    private let item = KeychainItem<HomeSpot>(service: "home-spot")
    func load() -> HomeSpot? { item.load() }
    func save(_ home: HomeSpot?) -> Bool { item.save(home) }
}

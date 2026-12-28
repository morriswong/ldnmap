import CoreLocation
import Foundation

// Stub: replaced by the data work.
final class ParkingStore: ParkingDataProviding, @unchecked Sendable {
    func loadZones() async throws -> [ZoneFeature] { [] }
    func loadCongestionZone() async throws -> [[[CLLocationCoordinate2D]]] { [] }
    func streets(in box: GeoBox) async throws -> [StreetFeature] { [] }
}

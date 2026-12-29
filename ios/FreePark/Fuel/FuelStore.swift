import Foundation

/// The real `FuelDataProviding`.
final class FuelStore: FuelDataProviding, @unchecked Sendable {
    func prices(_ kind: FuelKind) async throws -> FuelPrices { throw ParkingDataError.badResponse }
    func weeks() async throws -> [FuelWeek] { throw ParkingDataError.badResponse }
}

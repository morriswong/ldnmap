import Foundation

/// What parking prices and the ULEZ estimate need to know about the driver's car, just as DVSA or DVLA wrote it.
/// Every part can be missing: nil means not known, never "no".
struct CarFacts: Equatable, Sendable {
    /// "Petrol", "Diesel", "HEAVY OIL" (DVLA's word for diesel), "Hybrid Electric (Clean)"…
    var fuel: String?
    /// In cc.
    var engineSize: Int?
    /// "2019-03-14", or "2019-03" when only the month is known.
    var firstUsed: String?
    /// In g/km.
    var co2: Int?
    /// "EURO 6 AD", as DVLA writes it.
    var euro: String?
    /// The year it was built, or first used when that's all that's known.
    var made: Int?
}

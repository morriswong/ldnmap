import CoreLocation
import Foundation

/// The website's rules (parking-rules.js, congestion.js) run in JavaScriptCore.
@MainActor protocol RulesProviding: AnyObject {
    /// `date` as a London day and time, with the bank holiday filled in.
    func moment(for date: Date) -> ParkingMoment
    /// Every rule's status at once, keyed "<borough>:<zone>". A key that's missing is `.unknown`.
    func statuses(at moment: ParkingMoment) -> [String: ParkingStatus]
    func card(for selection: MapSelection, at moment: ParkingMoment) -> ParkingCard
    /// Paying to park under a rule; nil when the price isn't in the data.
    func rate(ruleKey: String) -> HourlyRate?
    func hasEventDays(ruleKey: String) -> Bool
    func congestion(at date: Date) -> CongestionStatus
    func isInCongestionZone(_ c: CLLocationCoordinate2D) -> Bool
    /// What happens under a rule from `start`, for a week. No rule: a kind of bay that's never for ordinary parking.
    func stay(ruleKey: String?, isLine: Bool, maxStayMin: Int?, usesRuleMaxStay: Bool, from start: Date) -> (start: ParkedKind, steps: [ParkedStep])
}

/// Zones from the bundle; street tiles from the website, cached on the phone.
protocol ParkingDataProviding: AnyObject, Sendable {
    func loadZones() async throws -> [ZoneFeature]
    func loadCongestionZone() async throws -> [[[CLLocationCoordinate2D]]]
    /// All streets in the tiles touching `box`, each street once.
    func streets(in box: GeoBox) async throws -> [StreetFeature]
    /// Single bays and yellow lines, where a council's data has them.
    func bays(in box: GeoBox) async -> [BayFeature]
}

extension RulesProviding {
    func rate(ruleKey: String) -> HourlyRate? { nil }
}

extension ParkingDataProviding {
    func bays(in box: GeoBox) async -> [BayFeature] { [] }
}

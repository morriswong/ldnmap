import CoreLocation
import Foundation

/// The website's rules (parking-rules.js, congestion.js) run in JavaScriptCore.
@MainActor protocol RulesProviding: AnyObject {
    /// `date` as a London day and time, with the bank holiday filled in.
    func moment(for date: Date) -> ParkingMoment
    /// Every rule's status at once, keyed "<borough>:<zone>". A key that's missing is `.unknown`.
    func statuses(at moment: ParkingMoment) -> [String: ParkingStatus]
    func card(for selection: MapSelection, at moment: ParkingMoment) -> ParkingCard
    /// The same card with its price worked out for the driver's own car, where the council's prices allow it.
    func card(for selection: MapSelection, at moment: ParkingMoment, car: CarFacts?) -> ParkingCard
    /// Paying to park under a rule; nil when the price isn't in the data.
    func rate(ruleKey: String) -> HourlyRate?
    func tariff(ruleKey: String, car: CarFacts?) -> Tariff?
    /// A rule's whole day, midnight to midnight; only `moment`'s day counts, not its time.
    func day(ruleKey: String, on moment: ParkingMoment) -> [DaySpan]
    /// The hours differ on match or event days, or the council says they do without saying how.
    func hasEventDays(ruleKey: String) -> Bool
    func congestion(at date: Date) -> CongestionStatus
    /// Whether driving into the charge zone costs anything at a day and time; nil when that can't be told.
    func congestionStatus(for moment: ParkingMoment) -> CongestionStatus?
    /// A council's name, from how the data has it.
    func councilName(_ borough: String) -> String?
    /// The same in words: "+ £18 Congestion Charge", "No Congestion Charge until 7am Thu".
    func congestionLine(for moment: ParkingMoment) -> String?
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
    /// The same streets as they arrive, so the map can show the ones it has while the rest load.
    func streetUpdates(in box: GeoBox) -> AsyncThrowingStream<StreetsUpdate, Error>
    /// Single bays and yellow lines, where a council's data has them.
    func bays(in box: GeoBox) async -> [BayFeature]
}

extension RulesProviding {
    func rate(ruleKey: String) -> HourlyRate? { nil }
    func day(ruleKey: String, on moment: ParkingMoment) -> [DaySpan] { [] }
    func tariff(ruleKey: String, car: CarFacts?) -> Tariff? {
        rate(ruleKey: ruleKey).map { Tariff(min: $0.min, max: $0.max, exact: $0.min == $0.max) }
    }
    func card(for selection: MapSelection, at moment: ParkingMoment, car: CarFacts?) -> ParkingCard { card(for: selection, at: moment) }
    func congestionStatus(for moment: ParkingMoment) -> CongestionStatus? { nil }
    func councilName(_ borough: String) -> String? { nil }
    func congestionLine(for moment: ParkingMoment) -> String? { nil }
}

extension ParkingDataProviding {
    func bays(in box: GeoBox) async -> [BayFeature] { [] }
    /// For data that comes all at once: one update.
    func streetUpdates(in box: GeoBox) -> AsyncThrowingStream<StreetsUpdate, Error> {
        AsyncThrowingStream { continuation in
            let work = Task {
                do {
                    continuation.yield(StreetsUpdate(streets: try await self.streets(in: box), missing: 0, isComplete: true))
                    continuation.finish()
                } catch let some as StreetsIncomplete {
                    continuation.yield(StreetsUpdate(streets: some.streets, missing: some.missing, isComplete: true))
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in work.cancel() }
        }
    }
}

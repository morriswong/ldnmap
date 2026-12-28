import CoreLocation
import Foundation

// Stub: replaced by the rules work.
@MainActor final class RulesEngine: RulesProviding {
    func moment(for date: Date) -> ParkingMoment { ParkingMoment(day: 2, minutes: 840) }
    func statuses(at moment: ParkingMoment) -> [String: ParkingStatus] { [:] }
    func card(for selection: MapSelection, at moment: ParkingMoment) -> ParkingCard {
        ParkingCard(title: "Stub", status: .unknown, statusText: "Hours unknown", rows: [])
    }
    func hasEventDays(ruleKey: String) -> Bool { false }
    func congestion(at date: Date) -> CongestionStatus { CongestionStatus(isCharging: false, text: "") }
    func isInCongestionZone(_ c: CLLocationCoordinate2D) -> Bool { false }
}

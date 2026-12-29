import Foundation
import UIKit

enum FuelText {
    /// "142.9p"
    static func pence(_ p: Double) -> String { String(format: "%.1fp", p) }
}

extension FuelLevel {
    /// Data colours, like ParkingStatus's: always with the price beside them.
    var uiColor: UIColor {
        switch self {
        case .low: return .themed(0x15803d, 0x4ade80)
        case .typical: return .themed(0x374151, 0xd1d5db)
        case .high: return .themed(0xb45309, 0xfbbf24)
        }
    }
    var name: String {
        switch self {
        case .low: return "Cheaper"
        case .typical: return "Typical"
        case .high: return "Dearer"
        }
    }
}

/// Wording for the dock and station sheet that goes beyond the plain "142.9p" above.
/// Pure functions, so the comparison and date wording can be tested with an injected clock
/// instead of the real one.
enum FuelUIText {
    /// Treat anything closer than this as "about the same": the source rounds to a tenth of a penny.
    private static let sameMargin = 0.05

    /// "5.0p cheaper than typical in London" / "about the same as typical in London".
    static func comparison(_ pence: Double, typical: Double?) -> String? {
        guard let typical else { return nil }
        let diff = pence - typical
        if abs(diff) < sameMargin { return "About the same as typical in London" }
        let word = diff < 0 ? "cheaper" : "dearer"
        return "\(FuelText.pence(abs(diff))) \(word) than typical in London"
    }

    /// What the difference comes to on a fill: "That’s about £2.50 less on a 50-litre fill."
    /// nil when the difference is too small to be worth a pounds-and-pence line.
    static func fillSense(_ pence: Double, typical: Double?, litres: Double = 50) -> String? {
        guard let typical else { return nil }
        let diffPounds = (pence - typical) * litres / 100
        guard abs(diffPounds) >= 0.05 else { return nil }
        let word = diffPounds < 0 ? "less" : "more"
        return String(format: "That’s about £%.2f %@ on a %.0f-litre fill.", abs(diffPounds), word, litres)
    }

    /// "Price reported 2 hours ago" from when the station reported its price, read against `now`.
    static func updated(_ date: Date?, now: Date) -> String? {
        guard let date else { return nil }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.unitsStyle = .full
        return "Price reported " + formatter.localizedString(for: date, relativeTo: now)
    }

    /// "143.9 pence per litre", for VoiceOver (FuelText.pence's "143.9p" doesn't read well aloud).
    static func spokenPence(_ pence: Double) -> String {
        "\(FuelText.pence(pence).dropLast()) pence per litre"
    }

    /// What a colour tag means, for VoiceOver: "Cheaper than typical in London".
    /// FuelLevel (FuelModel's contract) has no Equatable, so a switch rather than `==`.
    static func spokenLevel(_ level: FuelLevel) -> String {
        switch level {
        case .typical: return "Typical for London"
        case .low, .high: return "\(level.name) than typical in London"
        }
    }
}

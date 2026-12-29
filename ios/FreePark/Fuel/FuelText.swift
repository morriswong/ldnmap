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

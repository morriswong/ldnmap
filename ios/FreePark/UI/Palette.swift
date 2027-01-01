import UIKit

/// Blue to pay, green for free, red for anywhere you can't park, whoever it's kept for. Every one comes with a sign or
/// words as well, and on the map with a thick or a thin line, so it never rests on telling red from green. They are data
/// colours: never for buttons.
extension ParkingStatus {
    var uiColor: UIColor {
        switch self {
        case .ctrl: return .themed(0x1d4ed8, 0x60a5fa)
        case .free: return .themed(0x15803d, 0x4ade80)
        case .permit: return .themed(0xdc2626, 0xf87171)
        case .unknown: return .themed(0x6b7280, 0x9ca3af)
        case .tfl: return .themed(0xdc2626, 0xf87171)
        case .reserved: return .themed(0x92400e, 0xd9a066)
        }
    }
    /// An ordinary driver could park here now, or it isn't known that they can't.
    var canPark: Bool { self == .free || self == .ctrl || self == .unknown }
}

extension UIColor {
    /// Text on a status colour: those are deep in light mode and pale in dark.
    static let onStatus = UIColor.themed(0xffffff, 0x000000)
    static let signBlue = UIColor(hex: 0x1d4ed8)
    static let congestion = UIColor.themed(0xea580c, 0xfb923c)
    /// The C on the road signs is red.
    static let chargeSign = UIColor.themed(0xb91c1c, 0xdc2626)
    static let brandYellow = UIColor(hex: 0xffd100)

    convenience init(hex: UInt32) {
        self.init(red: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255,
                  blue: CGFloat(hex & 0xff) / 255, alpha: 1)
    }
    static func themed(_ light: UInt32, _ dark: UInt32) -> UIColor {
        UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) }
    }
}

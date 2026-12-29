import SwiftUI

extension FuelFamily {
    /// Indigo and teal: apart for colour-blind readers in both themes (validated with the dataviz
    /// skill's palette checker), and neither one is FuelLevel's green/orange or a parking status colour.
    var uiColor: UIColor {
        switch self {
        case .petrol: return .themed(0x4338ca, 0x818cf8)
        case .diesel: return .themed(0x14b8c4, 0x0d9488)
        }
    }
    /// For ordinary SwiftUI views: resolves against the trait collection, like every other status colour.
    var color: Color { Color(uiColor) }

    /// Swift Charts resolves a mark's `.foregroundStyle(Color(UIColor))` once, against a fixed
    /// environment, rather than per-draw like an ordinary view — so a trait-collection-dependent
    /// dynamic colour collapses to one branch for every mark. Marks need a colour already literal
    /// for the active appearance; read it from `colorScheme` instead of handing Charts a dynamic one.
    func lineColor(for scheme: ColorScheme) -> Color {
        let hex: UInt32
        switch (self, scheme) {
        case (.petrol, .dark): hex = 0x818cf8
        case (.petrol, _): hex = 0x4338ca
        case (.diesel, .dark): hex = 0x0d9488
        case (.diesel, _): hex = 0x14b8c4
        }
        return Color(UIColor(hex: hex))
    }
}

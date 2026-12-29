import SwiftUI

/// Light, dark, or whatever the iPhone is set to. Remembered between launches.
enum Appearance: String, CaseIterable, Identifiable {
    case automatic, light, dark
    static let key = "appearance"

    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    var style: UIUserInterfaceStyle {
        switch self {
        case .automatic: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// Sets the look on the whole window, so the map and an open sheet change together.
/// (`preferredColorScheme` can leave an open sheet behind when it goes back to automatic.)
struct WindowAppearance: UIViewRepresentable {
    let appearance: Appearance

    func makeUIView(context: Context) -> Probe { Probe() }
    func updateUIView(_ view: Probe, context: Context) { view.style = appearance.style }

    final class Probe: UIView {
        var style = UIUserInterfaceStyle.unspecified { didSet { window?.overrideUserInterfaceStyle = style } }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            window?.overrideUserInterfaceStyle = style
        }
    }
}

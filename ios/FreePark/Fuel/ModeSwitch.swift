import SwiftUI

/// Between parking and fuel prices: one button that always says where it goes. The app starts on parking (FuelModel's
/// own default) and only leaves it when this is tapped.
struct ModeSwitch: View {
    let model: AppModel
    let fuel: FuelModel

    var body: some View {
        Button {
            model.selection = nil
            let next: MapMode = fuel.isOn ? .parking : .fuel
            Task { await fuel.show(next) }
        } label: {
            if fuel.isOn { Label("Back to parking", systemImage: "parkingsign") } else { Label("Fuel prices", systemImage: "fuelpump.fill") }
        }
        .buttonStyle(.quiet)
        .accessibilityHint("Changes what the map shows")
    }
}

import SwiftUI

/// Parking, fuel or the driver’s own car, at the top of the dock: unmistakable and one tap. Starts on Parking at launch
/// (FuelModel's own default) and never changes that without the user tapping here.
struct ModeSwitch: View {
    let model: AppModel
    let fuel: FuelModel
    let mine: MyCarModel

    var body: some View {
        Picker("Show on the map", selection: Binding(get: { fuel.mode }, set: { mode in
            model.selection = nil
            Task { await fuel.show(mode) }
        })) {
            Text("Parking").tag(MapMode.parking)
            Text("Fuel").tag(MapMode.fuel)
            Text(mine.needsAttention ? "My car •" : "My car").tag(MapMode.car)
                .accessibilityLabel(mine.needsAttention ? "My car, needs attention" : "My car")
        }
        .pickerStyle(.segmented)
        // UISegmentedControl (what .segmented bridges to) stretches to fill a given height, so this
        // is a real 44pt target, not just padding around a smaller one.
        .frame(height: 44)
        .accessibilityHint("Switches what the map and dock below show")
    }
}

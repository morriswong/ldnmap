import SwiftUI

/// Parking or fuel, at the top of the dock.
struct ModeSwitch: View {
    let model: AppModel
    let fuel: FuelModel
    var body: some View {
        Picker("Show on the map", selection: Binding(get: { fuel.mode }, set: { mode in
            model.selection = nil
            Task { await fuel.show(mode) }
        })) {
            Text("Parking").tag(MapMode.parking)
            Text("Fuel").tag(MapMode.fuel)
        }
        .pickerStyle(.segmented)
    }
}

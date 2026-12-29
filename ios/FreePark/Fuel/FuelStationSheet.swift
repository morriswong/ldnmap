import SwiftUI

/// The sheet for a tapped station.
struct FuelStationSheet: View {
    let fuel: FuelModel
    let navigator: Navigator
    var body: some View { Text(fuel.selected?.name ?? "") }
}

import SwiftUI

/// The way back from fuel prices. The app starts on parking (FuelModel's own default), and the home page's petrol tile
/// leaves it.
struct BackToParking: View {
    let model: AppModel
    let fuel: FuelModel

    var body: some View {
        Button {
            model.selection = nil
            Task { await fuel.show(.parking) }
        } label: { Label("Back to parking", systemImage: "parkingsign") }
        .buttonStyle(.quiet)
        .accessibilityHint("Changes what the map shows")
    }
}

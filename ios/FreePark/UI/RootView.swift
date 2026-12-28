import SwiftUI

// Stub: replaced by the UI work.
struct RootView: View {
    let model: AppModel
    var body: some View { ParkingMapView(model: model).ignoresSafeArea().task { await model.start() } }
}

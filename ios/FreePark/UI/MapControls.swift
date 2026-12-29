import SwiftUI

/// On the map itself: the Congestion Charge sign, what's loading or wrong, and Locate. All at the top, clear of the sheet.
struct MapControls: View {
    let model: AppModel
    let navigator: Navigator
    let fuel: FuelModel
    let location: LocationPermission
    @State private var needsSettings = false

    var body: some View {
        if !navigator.isDriving {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 8) {
                    CongestionSignView(model: model)
                    if !fuel.isOn { LoadingErrorBanner(model: model) }
                }
                Spacer()
                Button { if location.state == .denied { needsSettings = true } else { location.locate { model.cameraTarget = $0 } } } label: {
                    Image(systemName: location.isLocating ? "location.fill" : "location").font(.title3.weight(.semibold))
                        .frame(width: 48, height: 48).background(.regularMaterial, in: Circle())
                }
                .buttonStyle(.plain).accessibilityLabel("Use my location")
            }
            .padding(.horizontal, Space.edge).padding(.top, 8)
            .alert("Location is off", isPresented: $needsSettings) {
                SettingsButton(); Button("Cancel", role: .cancel) {}
            } message: { Text("Turn on location for CanPark in Settings to find yourself on the map.") }
        }
    }
}

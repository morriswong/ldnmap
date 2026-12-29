import SwiftUI

/// Layers and Locate, bottom-trailing so they sit under a thumb and clear of Apple's Legal link,
/// which MapKit draws bottom-leading inside the map itself.
struct MapFloatingButtons: View {
    let model: AppModel
    let location: LocationPermission
    @Binding var showsLayers: Bool
    @State private var showsDeniedAlert = false

    var body: some View {
        VStack(spacing: 12) {
            fab(systemName: "square.3.layers.3d", label: "Map layers") { showsLayers = true }
            fab(systemName: location.isLocating ? "location.fill" : "location",
                label: "Use my location", action: tapLocate)
        }
        .padding(.trailing, 16)
        .padding(.bottom, 24)
        .alert("Location access needed", isPresented: $showsDeniedAlert) {
            Button("Settings") { openSettings() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Turn on location for FreePark LDN in Settings to find yourself on the map.")
        }
    }

    private func tapLocate() {
        if location.state == .denied {
            showsDeniedAlert = true
            return
        }
        location.locate { coordinate in model.cameraTarget = coordinate }
    }

    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    private func fab(systemName: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 20, weight: .semibold))
                .frame(width: 48, height: 48)
        }
        .background(Circle().fill(Color(UIColor.brandYellow)))
        .foregroundStyle(.black)
        .accessibilityLabel(label)
    }
}

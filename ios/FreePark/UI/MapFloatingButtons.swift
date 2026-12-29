import SwiftUI

/// Layers and Locate, above the dock on the trailing side: under a thumb, and clear of Apple's Legal
/// link, which MapKit draws on the leading side.
struct MapFloatingButtons: View {
    let model: AppModel
    let location: LocationPermission
    @Binding var showsLayers: Bool
    @State private var showsDeniedAlert = false

    var body: some View {
        VStack(spacing: 0) {
            button(systemName: "square.3.layers.3d", label: "Map layers") { showsLayers = true }
            Divider().frame(width: 48)
            button(systemName: location.isLocating ? "location.fill" : "location", label: "Use my location", action: tapLocate)
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
        .alert("Location access needed", isPresented: $showsDeniedAlert) {
            Button("Settings") { openSettings() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Turn on location for CanPark in Settings to find yourself on the map.")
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

    private func button(systemName: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName).font(.system(size: 19, weight: .semibold))
                .frame(width: 48, height: 48).contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
        .accessibilityLabel(label)
    }
}

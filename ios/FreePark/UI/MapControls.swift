import SwiftUI

/// On the map itself: the Congestion Charge sign, what's loading or wrong, satellite view, and Locate. All at the
/// top, clear of the sheet, sharing one look with everything else floating over the map.
struct MapControls: View {
    let model: AppModel
    let navigator: Navigator
    let fuel: FuelModel
    let location: LocationPermission
    @Binding var isSatellite: Bool
    @State private var needsSettings = false

    var body: some View {
        if !navigator.isDriving {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: Space.item) {
                    CongestionSignView(model: model)
                    if !fuel.isOn { LoadingErrorBanner(model: model) }
                }
                Spacer()
                VStack(spacing: 0) { satelliteButton; locateButton }
                    .background(.thinMaterial, in: Capsule())
            }
            .padding(.horizontal, Space.edge).padding(.top, 8)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)     // the map stays in view; the sheet says it all at any size
            .alert("Location is off", isPresented: $needsSettings) {
                Button("Open Settings") { URL(string: UIApplication.openSettingsURLString).map { UIApplication.shared.open($0) } }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Turn on location for CanPark in Settings to find yourself on the map.") }
        }
    }

    /// Shows what a tap switches to: the globe for photos, the map to go back.
    private var satelliteButton: some View {
        Button { isSatellite.toggle() } label: {
            Image(systemName: isSatellite ? "map" : "globe.europe.africa.fill").font(.title3.weight(.semibold))
                .frame(width: 48, height: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(isSatellite ? "Map view" : "Satellite view")
    }

    private var locateButton: some View {
        Button {
            if location.state == .denied { needsSettings = true } else { location.locate { model.cameraTarget = $0 } }
        } label: {
            Image(systemName: location.isLocating ? "location.fill" : "location").font(.title3.weight(.semibold))
                .frame(width: 48, height: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("Use my location")
    }
}

/// The look every floating note and sign on the map shares: frosted glass, the app's own corner
/// radius, and nothing else. `TurnBanner` uses it too, for the same reason. A rounded rectangle,
/// not a capsule: at the largest Dynamic Type sizes the text can wrap, and a capsule's corner
/// (half the height) would then clip it.
struct MapChrome: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(10).background(.thinMaterial, in: RoundedRectangle(cornerRadius: Space.radius, style: .continuous))
    }
}
extension View {
    func mapChrome() -> some View { modifier(MapChrome()) }
}

import SwiftUI

/// On the map itself: the Congestion Charge sign, what's loading or wrong, satellite view, Locate and the key. All at the
/// top, clear of the sheet, sharing one look with everything else floating over the map.
struct MapControls: View {
    let model: AppModel
    let navigator: Navigator
    let fuel: FuelModel
    let location: LocationPermission
    @Binding var isSatellite: Bool
    @State private var showsKey = false

    var body: some View {
        if !navigator.isDriving {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: Space.item) {
                    if !navigator.isGuiding {
                        CongestionSignView(model: model)
                        if !fuel.isOn { LoadingErrorBanner(model: model) }
                    }
                    if showsKey, hasKey { key.transition(.opacity) }
                }
                Spacer()
                VStack(spacing: 0) { satelliteButton; locateButton; if hasKey { keyButton } }
                    .background(.thinMaterial, in: Capsule())
            }
            .padding(.horizontal, Space.edge).padding(.top, 8)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)     // the map stays in view; the sheet says it all at any size
        }
    }

    /// There are parking colours on the map to explain.
    private var hasKey: Bool { model.showsParking && !fuel.isOn && !navigator.isGuiding }

    /// Here rather than only in the sheet, so the colours can be looked up with the sheet right down.
    private var keyButton: some View {
        Button { withAnimation(.easeOut(duration: 0.15)) { showsKey.toggle() } } label: {
            Text("Key").font(.subheadline.weight(.semibold)).minimumScaleFactor(0.7).lineLimit(1)
                .frame(width: 48, height: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(showsKey ? "Hide the colour key" : "Colour key")
    }

    private var key: some View {
        VStack(alignment: .leading, spacing: 8) {
            ParkingKey(model: model)
            if model.hasMixedStreets {
                Text("Two colours on a street: its bays differ. Zoom in to see each one.").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .mapChrome()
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
            if location.state == .denied { location.needsSettings = true } else { locate() }
        } label: {
            Image(systemName: location.isLocating ? "location.fill" : "location").font(.title3.weight(.semibold))
                .frame(width: 48, height: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("Use my location")
    }

    /// Finding the phone can take ten seconds, and the map may be wanted elsewhere by then.
    private func locate() {
        let asked = Date.now, place = navigator.place?.coordinate, selection = model.selection
        location.locate { here in
            let hasNewPlace = navigator.place.map { $0.coordinate.latitude != place?.latitude || $0.coordinate.longitude != place?.longitude } ?? false
            let hasNewSelection = model.selection != nil && model.selection != selection
            guard LocationPermission.isStillWanted(asked: asked, touched: model.mapTouchedAt, hasNewPick: hasNewPlace || hasNewSelection,
                                                   isDriving: navigator.isDriving) else { return }
            model.cameraTarget = here
        }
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

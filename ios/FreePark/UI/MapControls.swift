import SwiftUI

/// On the map itself: the Congestion Charge sign, what's loading or wrong, and the map
/// buttons: what it shows, street view, and where you are. All at the top, clear of the sheet.
struct MapControls: View {
    let model: AppModel
    let navigator: Navigator
    let fuel: FuelModel
    let location: LocationPermission
    let pages: SheetPages
    let look: StreetLook

    var body: some View {
        if !navigator.isDriving, !look.isOpen {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: Space.item) {
                    if !navigator.isGuiding {
                        CongestionSignView(model: model)
                        if !fuel.isOn { LoadingErrorBanner(model: model) }
                    }
                }
                Spacer()
                VStack(spacing: 0) { if !navigator.isGuiding { layersButton; lookButton }; locateButton }
                    .background(Color.card, in: Capsule()).shadow(color: .black.opacity(0.15), radius: 6, y: 2)
            }
            .padding(.horizontal, Space.edge).padding(.top, 8)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)     // the map stays in view; the sheet says it all at any size
        }
    }

    private var layersButton: some View {
        Button { pages.page == .map ? pages.close() : pages.open(.map) } label: {
            Image(systemName: "square.3.layers.3d").font(.title3.weight(.semibold)).frame(width: 48, height: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("What the map shows")
    }

    private var lookButton: some View {
        Button { look.open() } label: {
            Image(systemName: "binoculars").font(.title3.weight(.semibold)).frame(width: 48, height: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("Street view")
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

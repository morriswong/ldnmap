import CoreLocation
import MapKit
import SwiftUI

/// What the map shows: one of three pictures of it, and the two charge zones. From the map's layers button.
struct MapPage: View {
    let model: AppModel
    let fuel: FuelModel
    let pages: SheetPages
    @Binding var isSatellite: Bool
    @State private var prefs = LayerPreferences()
    @Environment(\.dynamicTypeSize) private var typeSize

    enum Look: String, CaseIterable, Identifiable {
        case parking, fuel, satellite
        var id: String { rawValue }
    }

    var body: some View {
        SheetPage(title: "Map", close: pages.close) {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: Space.item)) : AnyLayout(HStackLayout(spacing: Space.item))
            layout { ForEach(Look.allCases) { picture($0) } }
            RowGroup {
                zone("Congestion Charge zone", isOn: Binding(get: { model.showsCongestion }, set: { model.showsCongestion = $0; prefs.showsCongestion = $0 })) { ChargeSign() }
                zone("Ultra Low Emission Zone", isOn: Binding(get: { model.showsULEZ }, set: { model.showsULEZ = $0; prefs.showsULEZ = $0 })) {
                    Text("ULEZ").font(.caption2.weight(.heavy)).foregroundStyle(.white).padding(.horizontal, 5).padding(.vertical, 4)
                        .background(Color(UIColor(hex: 0x15703a)), in: RoundedRectangle(cornerRadius: 4))
                }
            }
        }
    }

    private var look: Look { fuel.isOn ? .fuel : isSatellite ? .satellite : .parking }

    private func show(_ new: Look) {
        isSatellite = new == .satellite
        let mode: MapMode = new == .fuel ? .fuel : .parking
        if fuel.mode != mode { Task { await fuel.show(mode) } }
    }

    private func picture(_ which: Look) -> some View {
        let isOn = which == look
        return Button { show(which) } label: {
            VStack(spacing: 6) {
                MapPicture(model: model, look: which)
                    .frame(maxWidth: .infinity).frame(height: 84).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(3)
                    .overlay { RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(isOn ? Color.primary : .clear, lineWidth: 2.5) }
                Text(which.rawValue.capitalized).font(.subheadline.weight(isOn ? .semibold : .regular))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore).accessibilityLabel(which.rawValue.capitalized)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }

    private func zone<Sign: View>(_ name: String, isOn: Binding<Bool>, @ViewBuilder sign: () -> Sign) -> some View {
        Toggle(isOn: isOn) { HStack(spacing: Space.item) { sign().frame(width: 42).dynamicTypeSize(...DynamicTypeSize.xxxLarge).accessibilityHidden(true); Text(name) } }
            .tint(Color(UIColor.signBlue))
    }
}

/// The red C of the road signs.
struct ChargeSign: View {
    var body: some View {
        Text("C").font(.footnote.bold()).foregroundStyle(.white).frame(width: 26, height: 26).background(Color(UIColor.chargeSign), in: Circle())
    }
}

/// A small picture of the map as it would look here.
private struct MapPicture: View {
    let model: AppModel
    let look: MapPage.Look
    @State private var image: UIImage?
    @State private var size = CGSize.zero
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Color(.tertiarySystemFill)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } }
            .overlay { if look == .fuel { Image(systemName: "fuelpump.fill").font(.title3).foregroundStyle(.white).padding(9).background(Color(UIColor.signBlue), in: Circle()) } }
            .clipped()
            .task(id: Key(size: size, isDark: scheme == .dark, streets: model.streetsVersion)) { await draw() }
            .accessibilityHidden(true)
    }

    private struct Key: Equatable { let size: CGSize, isDark: Bool, streets: Int }

    private func draw() async {
        guard size.width > 0 else { return }
        let options = MKMapSnapshotter.Options()
        let c = model.focus?.coordinate ?? CLLocationCoordinate2D(latitude: 51.5074, longitude: -0.1278)
        options.region = MKCoordinateRegion(center: c, latitudinalMeters: 420, longitudinalMeters: 420)
        options.size = size
        if look == .satellite { options.preferredConfiguration = MKImageryMapConfiguration() }
        else {
            let plain = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
            plain.pointOfInterestFilter = .excludingAll
            options.preferredConfiguration = plain
        }
        let traits = UITraitCollection(userInterfaceStyle: look == .satellite || scheme == .dark ? .dark : .light)
        options.traitCollection = traits
        guard let shot = try? await MKMapSnapshotter(options: options).start(), !Task.isCancelled else { return }
        guard look != .fuel else { image = shot.image; return }
        let bounds = CGRect(origin: .zero, size: size)
        image = UIGraphicsImageRenderer(size: size).image { context in
            shot.image.draw(in: bounds)
            context.cgContext.setLineCap(.round); context.cgContext.setLineJoin(.round)
            for (street, status) in model.colouredStreets(in: GeoBox(options.region)) {
                context.cgContext.setStrokeColor(status.uiColor.resolvedColor(with: traits).cgColor)
                context.cgContext.setLineWidth(status.canPark ? 3.5 : 1.2)
                for line in street.lines where line.count > 1 { context.cgContext.addLines(between: line.map { shot.point(for: $0) }); context.cgContext.strokePath() }
            }
        }
    }
}

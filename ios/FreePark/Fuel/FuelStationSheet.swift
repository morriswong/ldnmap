import CoreLocation
import SwiftUI

/// The sheet for a tapped station: its price first, what that means against London's typical
/// price, then the way there. Laid out like DetailsSheetView so fuel mode feels like the same app.
struct FuelStationSheet: View {
    let fuel: FuelModel
    let navigator: Navigator
    @State private var detent = Self.firstDetent
    // The price is a custom size, not a text style, so it needs its own scaling to grow with
    // Dynamic Type (SignPlateView's big "P" tile does the same for the same reason).
    @ScaledMetric(relativeTo: .largeTitle) private var priceSize = 44.0
    private static let half = PresentationDetent.fraction(0.46)
    private static var firstDetent: PresentationDetent {
        #if DEBUG
        if ProcessInfo.processInfo.environment["UI_PREVIEW_TALL"] != nil { return .large }
        #endif
        return half
    }

    var body: some View {
        Group {
            if let station = fuel.selected {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        header(station)
                        priceCard(station)
                        if let address = addressText(station) { addressRow(address) }
                        directions(to: station)
                        StreetPhotoView(coordinate: station.coordinate)
                        otherApps(to: station.coordinate)
                        footer
                    }
                    .padding(.horizontal, 20).padding(.top, 24).padding(.bottom, 20)
                }
            } else {
                // fuel.selectedID can go nil out from under this sheet (another tap, mode switch):
                // never leave a blank sheet standing in its place.
                EmptyView()
            }
        }
        .presentationDetents([Self.half, .large], selection: $detent)
        .presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(.enabled)
        .presentationBackground(Color(.systemBackground))
    }

    private func header(_ s: FuelStation) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(s.name).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                if let brand = s.brand, !brand.isEmpty, !s.name.localizedCaseInsensitiveContains(brand) {
                    Text(FuelDataNaming.tidyStationName(brand)).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button { fuel.selectedID = nil } label: {
                Image(systemName: "xmark").font(.footnote.bold()).foregroundStyle(.secondary)
                    .frame(width: 30, height: 30).background(Circle().fill(Color(.secondarySystemBackground)))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, -6).padding(.trailing, -8)
            .accessibilityLabel("Close")
        }
    }

    private func priceCard(_ s: FuelStation) -> some View {
        let level = fuel.level(s)
        let typical = fuel.prices?.typical
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(FuelText.pence(s.pence)).font(.system(size: priceSize, weight: .bold)).monospacedDigit()
                Text(fuel.kind.pumpLabel).font(.headline).foregroundStyle(.secondary)
            }
            if let compare = FuelUIText.comparison(s.pence, typical: typical) {
                Text(compare).font(.subheadline.weight(.semibold)).foregroundStyle(Color(level.uiColor))
            }
            if let fill = FuelUIText.fillSense(s.pence, typical: typical) {
                Text(fill).font(.footnote).foregroundStyle(.secondary)
            }
            if let updated = FuelUIText.updated(s.updated, now: Date()) {
                Text(updated).font(.footnote).foregroundStyle(.secondary)
            }
            if fuel.prices?.isStale == true {
                Label("These prices may be out of date", systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel([FuelUIText.spokenPence(s.pence), FuelUIText.comparison(s.pence, typical: typical),
                              FuelUIText.updated(s.updated, now: Date())].compactMap { $0 }.joined(separator: ". "))
    }

    private func addressText(_ s: FuelStation) -> String? {
        var parts: [String] = []
        if let address = s.address, !address.isEmpty { parts.append(address) }
        if let postcode = s.postcode, !postcode.isEmpty, !(s.address?.localizedCaseInsensitiveContains(postcode) ?? false) {
            parts.append(postcode)
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    private func addressRow(_ address: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "mappin.and.ellipse").foregroundStyle(.secondary)
            Text(address)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }

    private func directions(to s: FuelStation) -> some View {
        Button {
            let title = s.name
            Task { await navigator.pick(s.coordinate, title: title); fuel.selectedID = nil; await navigator.findRoutes() }
        } label: { Label("Directions", systemImage: "arrow.triangle.turn.up.right.diamond.fill").modifier(MainButton()) }
    }

    // Duplicated from DetailsSheetView's otherApps/appButtons rather than editing that file: ask
    // before sharing if this grows.
    private func otherApps(to c: CLLocationCoordinate2D) -> some View {
        let links = DriveLinks.rows(to: c) { scheme in URL(string: scheme).map(UIApplication.shared.canOpenURL) ?? false }
        return VStack(alignment: .leading, spacing: 10) {
            Text("Open in another app").font(.headline)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { appButtons(links) }
                VStack(alignment: .leading, spacing: 8) { appButtons(links) }
            }
        }
    }

    private func appButtons(_ links: [DriveLink]) -> some View {
        ForEach(links) { link in
            Button { UIApplication.shared.open(link.url) } label: {
                Text(link.label).font(.subheadline.weight(.medium)).lineLimit(1).fixedSize()
                    .padding(.horizontal, 14).frame(minHeight: 44)
                    .background(Capsule().fill(Color(.secondarySystemBackground)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Drive here with \(link.label)")
        }
    }

    private var footer: some View {
        Text("This is the price the station reported. It can differ at the pump.")
            .font(.footnote).foregroundStyle(.secondary)
    }
}

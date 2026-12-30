import SwiftUI

/// The sheet for a tapped station: its price first, what that means against London's typical
/// price, then the way there.
struct StationPage: View {
    let fuel: FuelModel
    let navigator: Navigator
    let pages: SheetPages
    // The price is a custom size, not a text style, so it needs its own scaling to grow with
    // Dynamic Type (SignPlateView's big "P" tile does the same for the same reason).
    @ScaledMetric(relativeTo: .largeTitle) private var priceSize = 44.0

    var body: some View {
        // fuel.selectedID can go nil out from under this sheet (another tap, mode switch); with
        // no `else` this leaves nothing standing in its place.
        if let station = fuel.selected {
            SheetPage(title: station.name, subtitle: brand(station), close: pages.close) {
                StreetPhotoCard(coordinate: station.coordinate, title: station.name, note: StreetPhotoNote.station) { isUnderPhoto in
                    if isUnderPhoto {
                        priceCard(station).padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(.quaternarySystemFill), in: .cardUnder(photo: true))
                    } else { priceCard(station) }
                } actions: { leave in directions(to: station, leave) }
                directions(to: station) { $0() }
                if let address = addressText(station) { addressRow(address) }
                if let updated = FuelUIText.updated(station.updated, now: Date()) {
                    Text(updated).font(.footnote).foregroundStyle(.secondary)
                }
                OtherMapApps(coordinate: station.coordinate)
                footer
            }
        }
    }

    private func brand(_ s: FuelStation) -> String? {
        guard let brand = s.brand, !brand.isEmpty, !s.name.localizedCaseInsensitiveContains(brand) else { return nil }
        return FuelDataNaming.tidyStationName(brand)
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
            if fuel.prices?.isStale == true {
                Label("These prices may be out of date", systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel([FuelUIText.spokenPence(s.pence), FuelUIText.comparison(s.pence, typical: typical)]
            .compactMap { $0 }.joined(separator: ". "))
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

    private func directions(to s: FuelStation, _ leave: @escaping Leave) -> some View {
        Button {
            let title = s.name
            leave { Task { await navigator.pick(s.coordinate, title: title); fuel.selectedID = nil; await navigator.findRoutes() } }
        } label: { Label("Directions", systemImage: "arrow.triangle.turn.up.right.diamond.fill") }
        .buttonStyle(.main)
    }

    private var footer: some View {
        Text("This is the price the station reported. It can differ at the pump.")
            .font(.footnote).foregroundStyle(.secondary)
    }
}

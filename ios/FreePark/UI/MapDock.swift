import SwiftUI

/// The bottom of the map: which time the colours are for, and what they mean.
struct MapDock: View {
    let model: AppModel
    let fuel: FuelModel
    let pages: SheetPages
    @Binding var showsLayers: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ModeSwitch(model: model, fuel: fuel)
            if fuel.isOn { FuelHome(fuel: fuel, pages: pages) } else { parking }
        }
        // Kept from covering the map; Map options, one tap away, has the same key at any size.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
    }

    @ViewBuilder private var parking: some View {
        HStack(spacing: 10) {
            Button { showsLayers = true } label: {
                HStack(spacing: 10) {
                    Image(systemName: "clock.fill").font(.title3)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(model.isNow ? "Parking now" : "Parking at a set time").font(.headline)
                        Text(ClockText.moment(model.moment) + (model.isZoomedOut ? ", zoom in for streets" : ""))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if model.isNow { Image(systemName: "chevron.up").font(.footnote.bold()).foregroundStyle(.secondary) }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Change the day or time")
            if !model.isNow {
                Button("Now") { model.useNow() }
                    .font(.headline).foregroundStyle(.black)
                    .padding(.horizontal, 16).frame(minHeight: 44)
                    .background(Capsule().fill(Color(UIColor.brandYellow)))
                    .accessibilityLabel("Back to now")
            }
        }
        if model.showsParking {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { key }
                LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],
                          alignment: .leading, spacing: 6) { key }
            }
            .font(.footnote.weight(.medium))
        }
    }

    @ViewBuilder private var key: some View {
        item(.ctrl, "Pay"); item(.free, "Free"); item(.permit, "Permit"); item(.tfl, "No parking")
        if !model.bays.isEmpty { item(.reserved, "Special") }
    }

    private func item(_ status: ParkingStatus, _ text: String) -> some View {
        HStack(spacing: 5) { StatusDot(status: status); Text(text).lineLimit(1).fixedSize() }.accessibilityElement(children: .combine)
    }
}

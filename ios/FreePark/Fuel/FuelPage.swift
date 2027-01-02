import CoreLocation
import SwiftUI

/// Fuel prices, while the map shows them: the way back and the fuel in the header, then the cheapest stations on the map
/// now, the colour key, and the way into the price trends. No search: moving the map moves the list.
struct FuelPage: View {
    let fuel: FuelModel
    let parked: ParkedModel
    let pages: SheetPages
    private static let maxRows = 5
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        SheetScroll {
            if CarCard.isNeeded(parked) { CarCard(parked: parked, pages: pages) }
            if typeSize.isAccessibilitySize { typical }
            content
        } header: {
            HStack(alignment: .top, spacing: Space.item) {
                BackButton { pages.close() }
                VStack(alignment: .leading, spacing: 2) {
                    kindMenu
                    if !typeSize.isAccessibilitySize { typical }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.edge).padding(.top, 22).padding(.bottom, Space.item)
        }
    }

    @ViewBuilder private var typical: some View {
        if let typical = fuel.prices?.typical {
            Text("Typical in London: \(FuelText.pence(typical))").font(.subheadline).foregroundStyle(.secondary)
        }
    }

    /// The page's title, and a menu of the other fuels.
    private var kindMenu: some View {
        Menu {
            ForEach(FuelKind.allCases) { kind in
                Button {
                    UserDefaults.standard.set(kind.rawValue, forKey: FuelKind.key)
                    Task { await fuel.choose(kind) }
                } label: {
                    if kind == fuel.kind { Label(kind.name, systemImage: "checkmark") } else { Text(kind.name) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(fuel.kind.name).font(.title2.bold()).lineLimit(2).multilineTextAlignment(.leading)
                Image(systemName: "chevron.down").font(.footnote.bold()).foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .contentShape(Rectangle().inset(by: -8))
        }
        .buttonStyle(.plain)     // the menu's own style drops the arrows
        .tint(.primary)
        .accessibilityLabel("Fuel: \(fuel.kind.name)")
        .accessibilityHint("Choose a different fuel")
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var content: some View {
        if fuel.isLoading && fuel.prices == nil {
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Loading fuel prices…") }
                .font(.subheadline).foregroundStyle(.secondary)
                .frame(minHeight: 44)
        } else if fuel.prices == nil, let error = fuel.error {
            VStack(alignment: .leading, spacing: Space.item) {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(.subheadline)
                Button("Retry") { Task { await fuel.load() } }.buttonStyle(.main)
            }
        } else if !fuel.inView.isEmpty {
            VStack(alignment: .leading, spacing: Space.item) {
                RowGroup { ForEach(fuel.inView.prefix(Self.maxRows)) { stationRow($0) } }
                if fuel.isLoading, fuel.prices?.isSaved == true {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Updating prices…") }
                        .font(.footnote).foregroundStyle(.secondary)
                } else if fuel.prices?.isStale == true {
                    Label("These prices may be out of date", systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                key
                trendsButton
            }
        } else if fuel.prices != nil {
            Text("No fuel stations here. Try moving the map.")
                .font(.subheadline).foregroundStyle(.secondary)
                .frame(minHeight: 44, alignment: .leading)
                .modifier(FadeIn(after: 1))     // the map may still be on its way to some
        }
    }

    private func stationRow(_ s: FuelStation) -> some View {
        let level = fuel.level(s), isLarge = typeSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        return Button { fuel.selectedID = s.id } label: {
            HStack(spacing: 12) {
                layout {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.name).font(.subheadline.weight(.semibold)).lineLimit(isLarge ? nil : 1)
                        if let distance = distance(to: s) {
                            Text(RoadDistance.short(distance)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // In words too, not only by colour.
                    VStack(alignment: isLarge ? .leading : .trailing, spacing: 1) {
                        Text(FuelText.pence(s.pence)).font(.headline).monospacedDigit()
                        Text(level.name).font(.caption)
                    }
                    .foregroundStyle(Color(level.uiColor))
                }
                Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel(s))
        .accessibilityHint("Opens this station")
    }

    private func distance(to s: FuelStation) -> CLLocationDistance? {
        guard let here = fuel.userCoordinate else { return nil }
        return CLLocation(latitude: here.latitude, longitude: here.longitude)
            .distance(from: CLLocation(latitude: s.latitude, longitude: s.longitude))
    }

    private func accessibilityLabel(_ s: FuelStation) -> String {
        var parts = [s.name, FuelUIText.spokenPence(s.pence), FuelUIText.spokenLevel(fuel.level(s))]
        if let distance = distance(to: s) { parts.append("\(RoadDistance.short(distance)) away") }
        return parts.joined(separator: ". ")
    }

    private var trendsButton: some View {
        Button { pages.open(.trends) } label: {
            Label("Price trends", systemImage: "chart.line.uptrend.xyaxis")
        }
        .buttonStyle(.quiet)
        .accessibilityHint("Shows how prices have moved over recent weeks")
    }

    private var key: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { levelItems }
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],
                      alignment: .leading, spacing: 6) { levelItems }
        }
        .font(.footnote.weight(.medium))
    }

    @ViewBuilder private var levelItems: some View {
        // FuelLevel (FuelModel's contract) isn't Hashable, so index rather than id: \.self.
        ForEach(Array(FuelLevel.allCases.enumerated()), id: \.offset) { _, level in
            HStack(spacing: 5) {
                Circle().fill(Color(level.uiColor)).frame(width: 10, height: 10)
                Text(level.name).lineLimit(1).fixedSize()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(FuelUIText.spokenLevel(level))
        }
    }
}

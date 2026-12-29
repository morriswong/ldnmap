import SwiftUI

/// The bottom of the map in fuel mode: pick a fuel, see the cheapest station in view against what's
/// typical, and a way into the trend chart. Mirrors MapDock's parking rows so the dock stays the
/// same rough height switching modes.
struct FuelHome: View {
    let fuel: FuelModel
    let pages: SheetPages

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            content
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            kindMenu
            Spacer(minLength: 8)
            trendsButton
        }
    }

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
                Image(systemName: "fuelpump.fill").font(.title3)
                Text(fuel.kind.name).font(.headline)
                Image(systemName: "chevron.up.chevron.down").font(.caption2.bold())
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 14).frame(minHeight: 44)
            .background(Capsule().fill(Color(.tertiarySystemFill)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)     // the menu's own style drops the arrows
        .tint(.primary)
        .accessibilityLabel("Fuel: \(fuel.kind.name)")
        .accessibilityHint("Choose a different fuel")
    }

    private var trendsButton: some View {
        Button { pages.open(.trends) } label: {
            Label("Trends", systemImage: "chart.line.uptrend.xyaxis")
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 14).frame(minHeight: 44)
                .background(Capsule().fill(Color(.secondarySystemBackground)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Fuel price trends")
        .accessibilityHint("Shows how prices have moved over recent weeks")
    }

    @ViewBuilder private var content: some View {
        if fuel.isLoading && fuel.prices == nil {
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Loading fuel prices…") }
                .font(.subheadline).foregroundStyle(.secondary)
                .frame(minHeight: 44)
        } else if let error = fuel.error {
            HStack {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                Text(error).font(.subheadline)
                Spacer(minLength: 8)
                Button("Retry") { Task { await fuel.load() } }
                    .buttonStyle(.borderedProminent).tint(Color(UIColor.brandYellow)).foregroundStyle(.black)
            }
        } else if let cheapest = fuel.inView.first {
            stationRow(cheapest)
            key
        } else if fuel.prices != nil {
            Text("No fuel stations in view.")
                .font(.subheadline).foregroundStyle(.secondary)
                .frame(minHeight: 44, alignment: .leading)
        }
    }

    private func stationRow(_ s: FuelStation) -> some View {
        let level = fuel.level(s)
        return Button { fuel.selectedID = s.id } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(s.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    HStack(spacing: 4) {
                        if let typical = fuel.prices?.typical {
                            Text("Cheapest on this map. London typical: \(FuelText.pence(typical))").minimumScaleFactor(0.8).lineLimit(1)
                        }
                        if fuel.prices?.isStale == true {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .accessibilityLabel("Prices may be out of date")
                        }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text(FuelText.pence(s.pence))
                    .font(.title3.weight(.bold)).monospacedDigit()
                    .foregroundStyle(Color(level.uiColor))
                Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(.secondary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(s.name), cheapest on this map, \(FuelUIText.spokenPence(s.pence))")
        .accessibilityHint("Opens this station")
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

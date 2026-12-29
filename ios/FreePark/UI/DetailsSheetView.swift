import CoreLocation
import SwiftUI

/// The sheet that shows when model.selection is set: a zone or street's parking card, plus a
/// "Drive here" row for a street. Reads model.card / model.selection directly so retapping
/// another street on the map (left visible behind this sheet) updates it in place.
struct DetailsSheetView: View {
    let model: AppModel
    let navigator: Navigator

    var body: some View {
        Group {
            if let card = model.card {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        header(card)
                        statusRow(card)
                        if let headline = card.headline {
                            Text(headline)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        if !card.rows.isEmpty { factRows(card) }
                        if let c = streetCoordinate { driveSection(to: c) }
                        footer(card)
                    }
                    .padding()
                }
            } else {
                EmptyView()
            }
        }
        .presentationDetents([.fraction(0.38), .large])   // short enough to keep the tapped street in view
        .presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(.enabled)
        .presentationBackground(Color(.systemBackground))   // the street lines would show through glass
    }

    private var streetCoordinate: CLLocationCoordinate2D? {
        if case let .street(_, at: c) = model.selection { return c }
        if case let .bay(bay) = model.selection { return bay.centre }
        return nil
    }

    @ViewBuilder private func header(_ card: ParkingCard) -> some View {
        Text(card.title)
            .font(.title2.bold())
            .accessibilityAddTraits(.isHeader)
        if let subtitle = card.subtitle {
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func statusRow(_ card: ParkingCard) -> some View {
        HStack(spacing: 8) {
            Circle()
                .fill(Color(card.status.uiColor))
                .frame(width: 12, height: 12)
            Text(card.statusText)
                .font(.headline)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func factRows(_ card: ParkingCard) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(card.rows.enumerated()), id: \.offset) { _, row in
                LabeledContent(row.label) { Text(row.value) }
                    .font(.callout)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private func driveSection(to c: CLLocationCoordinate2D) -> some View {
        let links = DriveLinks.rows(to: c) { scheme in
            guard let url = URL(string: scheme) else { return false }
            return UIApplication.shared.canOpenURL(url)
        }
        VStack(alignment: .leading, spacing: 8) {
            Button {
                let title = model.card?.title
                Task { await navigator.pick(c, title: title); model.selection = nil; await navigator.findRoutes() }
            } label: { Label("Directions", systemImage: "arrow.triangle.turn.up.right.diamond.fill").modifier(MainButton()) }
            StreetPhotoView(coordinate: c).padding(.top, 8)
            Text("Or drive with another app").font(.headline).padding(.top, 8)
            ForEach(links) { link in
                Button {
                    UIApplication.shared.open(link.url)
                } label: {
                    HStack {
                        Image(systemName: "arrow.triangle.turn.up.right.diamond.fill")
                        Text(link.label)
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                    }
                }
                .accessibilityLabel("Drive here with \(link.label)")
            }
        }
    }

    @ViewBuilder private func footer(_ card: ParkingCard) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let url = card.sourceURL {
                Link(destination: url) {
                    Label("Council page", systemImage: "link")
                }
                .font(.footnote)
            }
            if let checked = card.checked {
                Text("Checked \(checked)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text("The signs on the street are what count. The map comes from council data and can be out of date.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 4)
    }
}

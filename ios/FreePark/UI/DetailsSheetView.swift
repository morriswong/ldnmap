import CoreLocation
import SwiftUI

/// The sheet for a tapped bay, street or zone. The answer comes first (can I park here, and until when),
/// then the way there, then the rules. Reads the model directly, so tapping another street on the map
/// behind it updates it in place.
struct DetailsSheetView: View {
    let model: AppModel
    let navigator: Navigator
    let parked: ParkedModel
    @State private var detent = Self.firstDetent
    private static let half = PresentationDetent.fraction(0.46)   // the answer and Directions, with the street still in view
    private static var firstDetent: PresentationDetent {
        #if DEBUG
        if ProcessInfo.processInfo.environment["UI_PREVIEW_TALL"] != nil { return .large }
        #endif
        return half
    }

    var body: some View {
        Group {
            if let card = model.card {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        header(card)
                        AnswerView(card: card)
                        if !card.day.isEmpty { DayBarView(spans: card.day, moment: model.moment) }
                        if let c = coordinate { VStack(spacing: 10) { directions(to: c); parkHere } }
                        if let sign = card.sign { SignPlateView(sign: sign) }
                        if !card.bayCounts.isEmpty { BayStripView(counts: card.bayCounts) }
                        if !card.otherRows.isEmpty { facts(card.otherRows) }
                        if let c = coordinate { StreetPhotoView(coordinate: c); otherApps(to: c) }
                        footer(card)
                    }
                    .padding(.horizontal, 20).padding(.top, 24).padding(.bottom, 20)
                }
            } else {
                EmptyView()
            }
        }
        .presentationDetents([Self.half, .large], selection: $detent)
        .presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(.enabled)
        .presentationBackground(Color(.systemBackground))   // the street lines would show through glass
    }

    private var coordinate: CLLocationCoordinate2D? {
        switch model.selection {
        case let .street(_, at: c): return c
        case let .bay(bay): return bay.centre
        default: return nil
        }
    }

    private func header(_ card: ParkingCard) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(card.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                if let subtitle = card.subtitle {
                    Text(subtitle.replacingOccurrences(of: " · ", with: ", ")).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button { model.selection = nil } label: {
                Image(systemName: "xmark").font(.footnote.bold()).foregroundStyle(.secondary)
                    .frame(width: 30, height: 30).background(Circle().fill(Color(.secondarySystemBackground)))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, -6).padding(.trailing, -8)
            .accessibilityLabel("Close")
        }
    }

    private func directions(to c: CLLocationCoordinate2D) -> some View {
        Button {
            let title = model.card?.title
            Task { await navigator.pick(c, title: title); model.selection = nil; await navigator.findRoutes() }
        } label: { Label("Directions", systemImage: "arrow.triangle.turn.up.right.diamond.fill").modifier(MainButton()) }
    }

    private var parkHere: some View {
        Button {
            guard let selection = model.selection else { return }
            Task { await parked.park(in: selection); model.selection = nil }
        } label: {
            Label("I parked here", systemImage: "parkingsign.circle.fill").font(.headline).frame(maxWidth: .infinity, minHeight: 48)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(.secondarySystemBackground)))
        }
        .buttonStyle(.plain)
    }

    private func facts(_ rows: [ParkingCard.Row]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                if i > 0 { Divider() }
                // A long value gets the full width under its label.
                let isLong = row.value.count > 26 || row.value.contains("\n")
                let layout = isLong ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
                layout {
                    Text(row.label).foregroundStyle(.secondary)
                    if !isLong { Spacer(minLength: 12) }
                    Text(row.value).multilineTextAlignment(isLong ? .leading : .trailing).fixedSize(horizontal: false, vertical: true)
                }
                .font(.callout)
                .padding(.vertical, 11)
                .accessibilityElement(children: .combine)
            }
        }
    }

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

    private func footer(_ card: ParkingCard) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let url = card.sourceURL { Link("Council source", destination: url).font(.footnote).frame(minHeight: 44) }
            if card.sign == nil {
                Text("The signs on the street are what count. This comes from council data and can be out of date.")
            }
            if let checked = card.checked { Text("Checked \(checked)") }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}

/// "Can I park here?", answered in the colour the map uses.
struct AnswerView: View {
    let card: ParkingCard

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: card.status.symbolName).font(.title.weight(.semibold)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(card.statusText).font(.title3.bold())
                if let headline = card.headline { Text(headline.replacingOccurrences(of: " · ", with: ", ")).font(.subheadline.weight(.medium)) }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(Color(UIColor.onStatus))
        .padding(.horizontal, 16).padding(.vertical, 14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(card.status.uiColor)))
        .accessibilityElement(children: .combine)
    }
}

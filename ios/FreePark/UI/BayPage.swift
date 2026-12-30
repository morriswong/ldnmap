import CoreLocation
import SwiftUI

/// The sheet for a tapped bay, street or zone. The answer comes first (can I park here, and until when),
/// then the way there, then the rules. Reads the model directly, so tapping another street on the map
/// behind it updates it in place.
struct BayPage: View {
    let model: AppModel
    let navigator: Navigator
    let parked: ParkedModel
    let pages: SheetPages

    var body: some View {
        if let card = model.card {
            SheetPage(title: card.title, subtitle: card.subtitle?.asSentence, close: pages.close) {
                VStack(alignment: .leading, spacing: Space.item) {
                    StreetPhotoCard(coordinate: coordinate, title: card.title, note: StreetPhotoNote.street(hours: card.sign?.hours), height: StreetPhoto.aboveCharges) { isUnderPhoto in
                        StatusCard(status: card.status, title: card.statusText, detail: card.headline?.asSentence, isUnderPhoto: isUnderPhoto)
                    } actions: { leave in
                        if let c = coordinate { actions(at: c, leave) }
                    }
                    if let c = chargePoint { ChargeNotes(model: model, coordinate: c) }
                }
                if let c = coordinate { actions(at: c) { $0() } }
                if !card.day.isEmpty { DayBarView(spans: card.day, moment: model.moment) }
                if let sign = card.sign { SignPlateView(sign: sign) }
                if !card.bayCounts.isEmpty { BayStripView(counts: card.bayCounts, areDrawn: !model.bays.isEmpty) }
                if !card.otherRows.isEmpty {
                    RowGroup { ForEach(Array(card.otherRows.enumerated()), id: \.offset) { _, row in factRow(row) } }
                }
                if let c = coordinate { OtherMapApps(coordinate: c) }
                footer(card)
            }
        }
    }

    private var coordinate: CLLocationCoordinate2D? {
        switch model.selection {
        case let .street(_, at: c): return c
        case let .bay(bay): return bay.centre
        default: return nil
        }
    }

    /// Where to ask whether a charge zone covers this. A zone has no one spot to drive to, but its label will do here.
    private var chargePoint: CLLocationCoordinate2D? {
        if case let .zone(zone) = model.selection { return zone.label ?? zone.polygons.first?.first?.first }
        return coordinate
    }

    private func actions(at c: CLLocationCoordinate2D, _ leave: @escaping Leave) -> some View {
        ActionPair { directions(to: c, leave); parkHere(leave) }
    }

    private func directions(to c: CLLocationCoordinate2D, _ leave: @escaping Leave) -> some View {
        Button {
            let title = model.card?.title
            leave { Task { await navigator.pick(c, title: title); model.selection = nil; await navigator.findRoutes() } }
        } label: { Label("Directions", systemImage: "arrow.triangle.turn.up.right.diamond.fill") }
        .buttonStyle(.main)
    }

    private func parkHere(_ leave: @escaping Leave) -> some View {
        Button {
            guard let selection = model.selection else { return }
            leave { Task { pages.open(.car); await parked.park(in: selection) } }
        } label: { Label("I parked here", systemImage: "parkingsign.circle.fill") }
        .buttonStyle(.quiet)
    }

    private func factRow(_ row: ParkingCard.Row) -> some View {
        // A long value gets the full width under its label.
        let isLong = row.value.count > 26 || row.value.contains("\n")
        let layout = isLong ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
        return layout {
            Text(row.label).foregroundStyle(.secondary)
            if !isLong { Spacer(minLength: 12) }
            Text(row.value).multilineTextAlignment(isLong ? .leading : .trailing).fixedSize(horizontal: false, vertical: true)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }

    private func footer(_ card: ParkingCard) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let url = card.sourceURL { Link(destination: url) { Text("Council source").foregroundStyle(Color.action).tapTarget() } }
            if card.sign == nil {
                Text("The signs on the street are what count. This comes from council data and can be out of date.")
            }
            if let checked = card.checked { Text("Checked \(checked)") }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}

/// What driving somewhere can cost on top of the parking.
struct ChargeNotes: View {
    let model: AppModel
    let coordinate: CLLocationCoordinate2D
    var body: some View {
        let congestion = model.congestionNote(at: coordinate), ulez = model.ulezNote(at: coordinate)
        if congestion != nil || ulez != nil {
            VStack(alignment: .leading, spacing: 4) {
                if let congestion { Label(congestion, systemImage: "c.circle.fill") }
                if let ulez { Label(ulez, systemImage: "leaf.circle.fill") }
            }
            .font(.subheadline.weight(.medium))
        }
    }
}

/// The model's " · " separators, read the way a sentence is.
extension String {
    var asSentence: String { replacingOccurrences(of: " · ", with: ", ") }
}

import CoreLocation
import SwiftUI

/// The sheet for a tapped bay, street or zone. A picture of it, the answer (can I park here, and until when), the day, and
/// the way there, or to somewhere else when it's not for you: all of it at half height. The rules are further up. Reads the
/// model directly, so tapping another street on the map behind it updates it in place.
struct BayPage: View {
    let model: AppModel
    let navigator: Navigator
    let nearby: NearbyModel
    let pages: SheetPages

    var body: some View {
        if let card = model.card {
            let answer = ShortAnswer(card: card, day: model.moment.day)
            SheetPage(title: card.title, subtitle: card.subtitle?.asSentence, close: pages.close) {
                VStack(alignment: .leading, spacing: Space.item) {
                    StreetPhotoCard(coordinate: coordinate, title: card.title, note: StreetPhotoNote.street, height: StreetPhoto.height(above: answer)) {
                        ShortAnswerCard(answer: answer, isUnderPhoto: $0)
                    } actions: { action(card, $0) }
                    ParkingDay(card: card, model: model)
                    action(card) { $0() }.padding(.top, 4)
                }
                if let sign = card.sign { SignPlateView(sign: sign) }
                if !card.bayCounts.isEmpty { BayStripView(counts: card.bayCounts, areDrawn: !model.bays.isEmpty) }
                if !card.otherRows.isEmpty {
                    RowGroup { ForEach(Array(card.otherRows.enumerated()), id: \.offset) { _, row in factRow(row) } }
                }
                if let c = chargePoint { ChargeNotes(model: model, coordinate: c) }
                footer(card)
            }
        }
    }

    /// Permit holders only, or no parking at all: directions there would be no help, so it's somewhere near instead.
    @ViewBuilder private func action(_ card: ParkingCard, _ leave: @escaping Leave) -> some View {
        if let c = coordinate {
            if card.status == .permit || card.status == .tfl {
                ParkNearButton { leave { pages.openNearby(nearby, around: c, title: card.title) } }
            } else {
                DirectionsButton(coordinate: c) { leave { Task { await navigator.directions(to: c, title: card.title) } } }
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

/// What driving somewhere can cost on top of the parking. Only with the sheet all the way up: at half height there's just
/// what it takes to choose a street, and the Congestion Charge is on the map.
struct ChargeNotes: View {
    let model: AppModel
    let coordinate: CLLocationCoordinate2D
    @Environment(\.sheetIsFull) private var isFull
    var body: some View {
        let congestion = model.congestionNote(at: coordinate), ulez = model.ulezNote(at: coordinate)
        if isFull, congestion != nil || ulez != nil {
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

import CoreLocation
import SwiftUI

/// A long-pressed place or search result: what parking there is like, the streets around it to park on, then the ways
/// to drive to it, the route choice, its steps and Start, all in the one sheet.
struct PlacePage: View {
    let model: AppModel
    let navigator: Navigator
    let nearby: NearbyModel
    let pages: SheetPages
    @State private var showsSteps = false

    var body: some View {
        if let place = navigator.place {
            SheetPage(title: place.title, subtitle: place.subtitle, close: pages.close) {
                VStack(alignment: .leading, spacing: Space.item) {
                    parking(at: place)
                    ChargeNotes(model: model, coordinate: place.coordinate)
                    if !model.isNow {
                        Text("For \(ClockText.moment(model.moment)), the time set for the map.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if navigator.phase == .routes { routes; parkNear(place) } else {
                    actions(for: place) { $0() }
                }
                if let error = navigator.error { errorNote(error) }
                OtherMapApps(coordinate: place.coordinate)
            }
        }
    }

    /// Choosing a route needs the room, so the photo is only there before that.
    private func parking(at place: Navigator.Place) -> some View {
        let card = model.card(near: place.coordinate)
        return StreetPhotoCard(coordinate: navigator.phase == .routes ? nil : place.coordinate, title: place.title,
                               note: StreetPhotoNote.place(parking: card.flatMap(ParkingThere.street)), height: StreetPhoto.aboveCharges) { isUnderPhoto in
            ParkingThere(card: card, place: place.title, isUnderPhoto: isUnderPhoto)
        } actions: { leave in actions(for: place, leave) }
    }

    private func actions(for place: Navigator.Place, _ leave: @escaping Leave) -> some View {
        ActionPair { parkNear(place, leave); directionsButton(leave) }
    }

    /// The page's main action, until there's a route to start.
    private func parkNear(_ place: Navigator.Place, _ leave: @escaping Leave = { $0() }) -> some View {
        Button { leave { findParking(near: place) } } label: { Label("Park near here", systemImage: "parkingsign") }
            .buttonStyle(ActionStyle(role: navigator.phase == .routes ? .quiet : .main))
    }

    /// Opening the list lets go of the place, so what the list needs is taken first.
    private func findParking(near place: Navigator.Place) {
        nearby.startAfresh(near: .init(coordinate: place.coordinate, title: place.title == "Dropped pin" ? "your pin" : place.title))
        // Looking at another time on the map: the list starts at the next time it's that.
        if !model.isNow { nearby.arrive(at: ArrivalTime.next(model.moment, after: Date())) }
        pages.open(.nearby)
        model.cameraTarget = place.coordinate
    }

    private func directionsButton(_ leave: @escaping Leave) -> some View {
        Button { leave { Task { await navigator.findRoutes() } } } label: {
            HStack {
                if navigator.isBusy { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.triangle.turn.up.right.diamond.fill") }
                Text(navigator.isBusy ? "Finding routes…" : "Directions")
            }
        }
        .buttonStyle(.quiet)
        .disabled(navigator.isBusy)
    }

    @ViewBuilder private var routes: some View {
        RowGroup { ForEach(navigator.routes, content: routeRow) }
        Button { navigator.start() } label: { Label("Start", systemImage: "location.north.fill") }.buttonStyle(.main)
        if let plan = navigator.selected { steps(plan) }
    }

    private func routeRow(_ r: RoutePlan) -> some View {
        let isOn = r.id == navigator.selectedID
        return Button { navigator.choose(r.id) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(DriveText.duration(r.expectedTime)).font(.headline)
                    Text("\(RoadDistance.short(r.length)) \(r.name.isEmpty ? "" : "via " + r.name)" + (r.hasTolls ? ", tolls" : ""))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                if isOn { Image(systemName: "checkmark.circle.fill").foregroundStyle(.primary) }
            }
            .fillsRow()
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func steps(_ plan: RoutePlan) -> some View {
        DisclosureGroup("Steps", isExpanded: $showsSteps) {
            ForEach(Array(plan.steps.enumerated()), id: \.offset) { _, step in
                Label(step.instruction, systemImage: TurnIcon.name(for: step.instruction))
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
            }
        }
        .tint(.primary)
    }

    @ViewBuilder private func errorNote(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle.fill").font(.callout)
        if navigator.isDenied { SettingsButton() }
    }
}

/// What parking is like at a place: its nearest bay, street or zone.
struct ParkingThere: View {
    let card: ParkingCard?
    /// The page's title. "Parking on Wardour Street" adds nothing under "98 Wardour Street".
    var place = ""
    var isUnderPhoto = false

    /// Some bays have no street name in the council's data.
    static func street(_ card: ParkingCard) -> String? {
        card.title.isEmpty ? nil : "Parking \(card.title.hasPrefix("Zone") ? "in" : "on") \(card.title)"
    }

    var body: some View {
        if let card {
            VStack(alignment: .leading, spacing: 4) {
                StatusCard(status: card.status, title: card.statusText, detail: card.headline?.asSentence, isUnderPhoto: isUnderPhoto)
                if !place.hasSuffix(card.title), let street = Self.street(card) { Text(street).font(.footnote).foregroundStyle(.secondary) }
            }
        } else {
            Text("No parking details for this spot. Check the signs.").font(.subheadline).foregroundStyle(.secondary)
                .padding(.top, isUnderPhoto ? Space.item : 0)
        }
    }
}

enum DriveText {
    static func duration(_ t: TimeInterval) -> String {
        let m = max(1, Int((t / 60).rounded()))
        return m < 60 ? "\(m) min" : m % 60 == 0 ? "\(m / 60) hr" : "\(m / 60) hr \(m % 60) min"
    }
}

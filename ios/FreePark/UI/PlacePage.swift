import CoreLocation
import SwiftUI

/// A long-pressed place or search result: what parking there is like, the streets around it to park on, then the ways
/// to drive to it. Choosing a route is this page too, wherever it was asked for: only the routes, their steps and Start.
struct PlacePage: View {
    let model: AppModel
    let navigator: Navigator
    let nearby: NearbyModel
    let pages: SheetPages
    @State private var showsSteps = false
    @State private var wasAway = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        if let place = navigator.place {
            if navigator.isGuiding { guiding(to: place) } else { page(for: place) }
        }
    }

    private func page(for place: Navigator.Place) -> some View {
        let card = model.card(near: place.coordinate)
        return SheetPage(title: place.title, subtitle: place.subtitle, close: pages.close) {
            VStack(alignment: .leading, spacing: Space.item) {
                StreetPhotoCard(coordinate: place.coordinate, title: place.title, note: StreetPhotoNote.place(parking: card.flatMap(ParkingThere.street)),
                                height: card.map { StreetPhoto.height(above: ShortAnswer(card: $0, day: model.moment.day), isPlace: true) } ?? 132) {
                    ParkingThere(card: card, day: model.moment.day, place: place.title, isUnderPhoto: $0)
                } actions: { actions(for: place, $0) }
                if let card { ParkingDay(card: card, model: model) }
                actions(for: place) { $0() }
            }
            ChargeNotes(model: model, coordinate: place.coordinate)
        }
    }

    private func actions(for place: Navigator.Place, _ leave: @escaping Leave) -> some View {
        ActionPair {
            ParkNearButton {
                leave { pages.openNearby(nearby, around: place.coordinate, title: place.title == "Dropped pin" ? "your pin" : place.title) }
            }
            DirectionsButton(coordinate: place.coordinate, role: .quiet) { leave { Task { await navigator.findRoutes() } } }
        }
    }

    /// The map has only the routes on it now, and so does the page.
    private func guiding(to place: Navigator.Place) -> some View {
        SheetPage(title: place.title, subtitle: navigator.phase == .routes ? "Choose a route" : nil, close: pages.close) {
            if navigator.phase == .routes { routes }
            else if let error = navigator.error {
                VStack(alignment: .leading, spacing: Space.item) {
                    Label(error, systemImage: "exclamationmark.triangle.fill").font(.callout)
                    if navigator.isDenied { SettingsButton() } else { Button("Try again") { Task { await navigator.findRoutes() } }.buttonStyle(.main) }
                }
            } else {
                HStack(spacing: 10) { ProgressView(); Text("Finding routes…") }.font(.headline).frame(minHeight: 60)
            }
        }
        // Back from turning location on in Settings: the routes, without asking again. Only after leaving the app, as iOS's
        // own question about location makes it inactive too.
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { wasAway = true }
            guard phase == .active, wasAway else { return }
            wasAway = false
            if navigator.isDenied { Task { await navigator.findRoutes() } }
        }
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
}

/// What parking is like at a place: its nearest bay, street or zone.
struct ParkingThere: View {
    let card: ParkingCard?
    /// The day it's for, 0 for Sunday.
    let day: Int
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
                ShortAnswerCard(answer: ShortAnswer(card: card, day: day), isUnderPhoto: isUnderPhoto)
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

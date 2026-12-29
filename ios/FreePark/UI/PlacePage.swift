import CoreLocation
import SwiftUI

/// A long-pressed place or search result: what parking there is like, then the ways to drive to it,
/// the route choice, its steps and Start, all in the one sheet.
struct PlacePage: View {
    let model: AppModel
    let navigator: Navigator
    let pages: SheetPages
    @State private var showsSteps = false

    var body: some View {
        if let place = navigator.place {
            SheetPage(title: place.title, subtitle: place.subtitle, close: pages.close) {
                parking(near: place.coordinate)
                if navigator.phase == .routes { routes } else { directionsButton }
                if let error = navigator.error { errorNote(error) }
                StreetPhotoView(coordinate: place.coordinate)
                OtherMapApps(coordinate: place.coordinate)
            }
        }
    }

    @ViewBuilder private func parking(near c: CLLocationCoordinate2D) -> some View {
        if let card = model.card(near: c) {
            VStack(alignment: .leading, spacing: 4) {
                StatusCard(status: card.status, title: card.statusText, detail: card.headline?.asSentence)
                Text("Parking \(card.title.hasPrefix("Zone") ? "in" : "on") \(card.title)").font(.footnote).foregroundStyle(.secondary)
            }
        } else {
            ParkingLine(card: nil)
        }
    }

    private var directionsButton: some View {
        Button { Task { await navigator.findRoutes() } } label: {
            HStack {
                if navigator.isBusy { ProgressView().tint(.black) } else { Image(systemName: "arrow.triangle.turn.up.right.diamond.fill") }
                Text(navigator.isBusy ? "Finding routes…" : "Directions")
            }
        }
        .buttonStyle(.main)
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
                if isOn { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(UIColor.brandYellow)) }
            }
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

struct MainButton: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.headline)
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(UIColor.brandYellow)))
    }
}

/// "Pay to park, up to 4 hours", with the zone or street it's about. For when there's no status to
/// put in a `StatusCard`: a compact line beside something smaller, like the arrived screen.
struct ParkingLine: View {
    let card: ParkingCard?
    var body: some View {
        if let card {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                StatusDot(status: card.status)
                VStack(alignment: .leading, spacing: 2) {
                    Text(card.statusText).font(.headline)
                    Text([card.title, card.headline?.asSentence].compactMap { $0 }.joined(separator: ": "))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
        } else {
            Text("No parking details for this spot. Check the signs.").font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

enum DriveText {
    static func duration(_ t: TimeInterval) -> String {
        let m = max(1, Int((t / 60).rounded()))
        return m < 60 ? "\(m) min" : m % 60 == 0 ? "\(m / 60) hr" : "\(m / 60) hr \(m % 60) min"
    }
}

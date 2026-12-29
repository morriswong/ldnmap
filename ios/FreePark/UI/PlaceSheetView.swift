import SwiftUI

/// A long-pressed place: what parking there is like, then the ways to drive to it.
struct PlaceSheetView: View {
    let model: AppModel
    let navigator: Navigator
    @State private var showsSteps = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let place = navigator.place {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(place.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                        if let s = place.subtitle { Text(s).font(.subheadline).foregroundStyle(.secondary) }
                    }
                    ParkingLine(card: model.card(near: place.coordinate))
                }
                if navigator.phase == .routes { routes } else { directionsButton }
                if let error = navigator.error {
                    Label(error, systemImage: "exclamationmark.triangle.fill").font(.callout)
                    if navigator.isDenied {
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                    }
                }
                if let place = navigator.place { StreetPhotoView(coordinate: place.coordinate) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .padding(.top, 8)
        }
        .presentationDetents([.fraction(0.45), .large])
        .presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(.enabled)
        .presentationBackground(Color(.systemBackground))
    }

    private var directionsButton: some View {
        Button { Task { await navigator.findRoutes() } } label: {
            HStack {
                if navigator.isBusy { ProgressView().tint(.black) } else { Image(systemName: "arrow.triangle.turn.up.right.diamond.fill") }
                Text(navigator.isBusy ? "Finding routes…" : "Directions")
            }
            .modifier(MainButton())
        }
        .disabled(navigator.isBusy)
    }

    @ViewBuilder private var routes: some View {
        VStack(spacing: 8) {
            ForEach(navigator.routes) { r in
                let isOn = r.id == navigator.selectedID
                Button { navigator.choose(r.id) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(DriveText.duration(r.expectedTime)).font(.headline)
                            Text("\(RoadDistance.short(r.length)) via \(r.name)" + (r.hasTolls ? " · tolls" : ""))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if isOn { Image(systemName: "checkmark.circle.fill") }
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemBackground)))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary, lineWidth: isOn ? 2 : 0))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        Button { navigator.start() } label: {
            Label("Start", systemImage: "location.north.fill").modifier(MainButton())
        }
        if let plan = navigator.selected {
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
}

struct MainButton: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.headline)
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color(UIColor.brandYellow)))
    }
}

/// "Pay to park · Up to 4 hours", with the zone or street it's about.
struct ParkingLine: View {
    let card: ParkingCard?
    var body: some View {
        if let card {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle().fill(Color(card.status.uiColor)).frame(width: 12, height: 12)
                VStack(alignment: .leading, spacing: 2) {
                    Text(card.statusText).font(.headline)
                    Text([card.title, card.headline].compactMap { $0 }.joined(separator: " · "))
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

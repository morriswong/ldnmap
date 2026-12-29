import SwiftUI

/// The closest places to park right now. One tap on a street starts the drive to it; coming back finds the next.
struct NearbyPage: View {
    let model: AppModel
    let navigator: Navigator
    let nearby: NearbyModel
    let pages: SheetPages

    var body: some View {
        SheetPage(title: "Parking near you", subtitle: "Nearest first. Tap one to drive there.", close: pages.close) {
            if let error = nearby.error {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(.callout)
                if nearby.isDenied { SettingsButton() } else { Button("Try again") { Task { await find() } }.buttonStyle(.main) }
            } else if nearby.spots.isEmpty {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Finding parking…") }
                    .font(.subheadline).foregroundStyle(.secondary).frame(minHeight: 44)
            } else {
                RowGroup { ForEach(nearby.spots, content: row) }
                Text(note).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .task { await find() }     // each time it's shown, a drive just ended included
    }

    private var note: String {
        ["CanPark can’t see which bays are taken. Check the sign before you leave the car.",
         nearby.spots.contains { $0.bays == 0 } ? "Where no number of bays is shown, only the zone’s hours are known, so look for a marked bay." : nil,
         nearby.spots.contains(where: \.hasEventDays) ? "Hours can differ on event days." : nil].compactMap { $0 }.joined(separator: " ")
    }

    private func find() async { if let here = await nearby.find(), pages.page == .nearby { model.cameraTarget = here } }

    private func row(_ spot: NearbySpot) -> some View {
        Button {
            nearby.driving(to: spot)
            Task { await navigator.drive(to: spot.coordinate, title: spot.street) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: spot.status.symbolName).font(.title2).foregroundStyle(Color(spot.status.uiColor)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(spot.street).font(.headline)
                    Text(spot.stay).font(.subheadline)
                    Text(details(spot)).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.triangle.turn.up.right.diamond.fill").font(.title3).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Starts directions")
    }

    private func details(_ spot: NearbySpot) -> String {
        [RoadDistance.short(spot.distance) + " away", spot.bays == 0 ? nil : spot.bays == 1 ? "1 bay" : "\(spot.bays) bays",
         nearby.tried.contains(spot.id) ? "already tried" : nil].compactMap { $0 }.joined(separator: ", ")
    }
}

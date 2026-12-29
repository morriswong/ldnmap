import SwiftUI

/// Where to park right now, free places first. One tap on a street starts the drive to it; coming back finds the next.
struct NearbyPage: View {
    let model: AppModel
    let navigator: Navigator
    let nearby: NearbyModel
    let pages: SheetPages
    @AppStorage("nearbyMinutes") private var minutes = 120
    @AppStorage(DriveApp.key) private var app = ""      // empty: CanPark's own directions
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        SheetPage(title: "Parking near you", subtitle: "Tap a street to drive there.", close: pages.close) {
            Picker("How long to stay", selection: $minutes) {
                ForEach([60, 120, 240, 480], id: \.self) { Text(BayText.duration($0)).tag($0) }
            }
            .pickerStyle(.segmented).frame(height: 44)
            if let error = nearby.error {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(.callout)
                if nearby.isDenied { SettingsButton() } else { Button("Try again") { Task { await find() } }.buttonStyle(.main) }
            } else if nearby.free.isEmpty, nearby.paid.isEmpty {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Finding parking…") }
                    .font(.subheadline).foregroundStyle(.secondary).frame(minHeight: 44)
            } else {
                if nearby.free.isEmpty {
                    Text("Nothing free for \(BayText.duration(minutes)) within a mile.").font(.subheadline).foregroundStyle(.secondary)
                } else {
                    RowGroup(title: "Free, nearest first") { ForEach(nearby.free, content: row) }
                }
                if !nearby.paid.isEmpty { RowGroup(title: "Paid, cheapest first") { ForEach(nearby.paid, content: row) } }
                RowGroup {
                    Picker("Directions with", selection: $app) {
                        Text("CanPark").tag("")
                        ForEach(DriveApp.installed, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
                    }
                    .pickerStyle(.menu)
                }
                Text(note).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .task(id: minutes) { await find() }     // each time it's shown, a drive just ended included
        .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await find() } } }     // back from another map app
    }

    private var note: String {
        let all = nearby.free + nearby.paid
        return ["CanPark can’t see which bays are taken. Check the sign before you leave the car.",
                nearby.paid.isEmpty ? nil : "Prices are a guide for the whole stay, from the cleanest cars to the most polluting. Some councils charge diesels more.",
                all.contains { $0.bays == 0 } ? "Where no number of bays is shown, only the zone’s hours are known, so look for a marked bay." : nil,
                all.contains(where: \.hasEventDays) ? "Hours can differ on event days." : nil].compactMap { $0 }.joined(separator: " ")
    }

    private func find() async { if let here = await nearby.find(minutes: minutes), pages.page == .nearby { model.cameraTarget = here } }

    private func drive(to spot: NearbySpot) {
        nearby.driving(to: spot)
        if let other = DriveApp.installed.first(where: { $0.rawValue == app }) { UIApplication.shared.open(other.url(to: spot.coordinate)) }
        else { Task { await navigator.drive(to: spot.coordinate, title: spot.street) } }
    }

    private func row(_ spot: NearbySpot) -> some View {
        Button { drive(to: spot) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(spot.street).font(.headline)
                    Text(spot.stay).font(.subheadline)
                    Text(details(spot)).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Text(spot.isFree ? "Free" : spot.cost.map(NearbyParking.text) ?? "See sign").font(.headline).monospacedDigit()
                    .foregroundStyle(Color((spot.isFree ? ParkingStatus.free : .ctrl).uiColor)).multilineTextAlignment(.trailing)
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

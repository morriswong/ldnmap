import SwiftUI

/// Where to park, free places first: near the phone right now, or around a picked place for when the car would get there.
/// One tap on a street starts the drive to it; coming back finds the next. For later, a tap shows the street instead.
struct NearbyPage: View {
    let model: AppModel
    let navigator: Navigator
    let nearby: NearbyModel
    let pages: SheetPages
    @AppStorage("nearbyMinutes") private var minutes = 120
    @AppStorage(DriveApp.key) private var app = ""      // empty: CanPark's own directions
    @Environment(\.scenePhase) private var scenePhase

    /// What the list answers. When it changes, the list is worked out again.
    private struct Question: Equatable { let hunt, minutes: Int; let arrival: Date? }

    var body: some View {
        SheetPage(title: nearby.destination.map { "Parking near \($0.title)" } ?? "Parking near you", subtitle: subtitle, close: close) {
            times
            if let error = nearby.error {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(.callout)
                if nearby.isDenied { SettingsButton() } else { Button("Try again") { Task { await find() } }.buttonStyle(.main) }
            } else if nearby.free.isEmpty, nearby.paid.isEmpty {
                FindingParking()
            } else {
                let ulez = model.ulezNotes(for: Dictionary((nearby.free + nearby.paid).map { ($0.id, $0.coordinate) }, uniquingKeysWith: { a, _ in a }))
                charges(ulez: ulez?.line)
                if nearby.isMissingStreets { missingStreets }     // first, so the list never looks complete when it isn't
                list(ulez: ulez?.marks ?? [:])
                if nearby.arrival == nil {
                    RowGroup {
                        Picker("Directions with", selection: $app) {
                            Text("CanPark").tag("")
                            ForEach(DriveApp.installed, id: \.rawValue) { Text($0.label).tag($0.rawValue) }
                        }
                        .pickerStyle(.menu)
                    }
                }
                Text(note).font(.footnote).foregroundStyle(.secondary)
            }
        }
        // Each time it's shown, a drive just ended included.
        .task(id: Question(hunt: nearby.hunt, minutes: minutes, arrival: nearby.arrival)) {
            if nearby.arrival != nil {     // the time wheel stops first
                try? await Task.sleep(for: .milliseconds(300))
                if Task.isCancelled { return }
            }
            await find()
        }
        .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await find() } } }     // back from another map app
    }

    /// Around a place, the time it's for: the driver isn't there yet, and it may be days off.
    private var subtitle: String {
        guard nearby.destination != nil else { return "Tap a street to drive there." }
        let when = nearby.arrival.map { ArrivalTime.words($0, now: nearby.arrivals.lowerBound) } ?? "now"
        return "If you arrive \(when) and stay \(BayText.duration(minutes))."
    }

    private var times: some View {
        VStack(spacing: 4) {
            if nearby.destination != nil {
                Picker("When you’d arrive", selection: isLater) {
                    Text("Arrive now").tag(false)
                    Text("Later").tag(true)
                }
                .pickerStyle(.segmented).frame(height: 44)
                if let arrival = nearby.arrival {
                    DatePicker("Arrive", selection: Binding(get: { arrival }, set: { nearby.arrive(at: $0) }), in: nearby.arrivals)
                        .environment(\.timeZone, ParkedText.london.timeZone).frame(minHeight: 44)
                }
            }
            Text("How long are you staying?").font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
            Picker("How long are you staying?", selection: $minutes) {
                ForEach([60, 120, 240, 480], id: \.self) { Text(BayText.duration($0)).tag($0) }
            }
            .pickerStyle(.segmented).frame(height: 44)
        }
    }

    private var isLater: Binding<Bool> {
        Binding(get: { nearby.arrival != nil },
                set: { nearby.arrive(at: $0 ? ArrivalTime.later(than: nearby.arrivals.lowerBound) : nil) })
    }

    /// What driving there can cost on top. The ULEZ is said once, and on the rows only when they differ: nearly every list is all inside it.
    @ViewBuilder private func charges(ulez: String?) -> some View {
        if let line = nearby.congestion {
            Label(line + (nearby.inCharge.isEmpty ? "" : ", on the streets marked"), systemImage: "c.circle.fill").font(.subheadline.weight(.medium))
        }
        if let ulez {
            Label(ulez, systemImage: "leaf.circle.fill").font(.subheadline.weight(.medium))
        }
    }

    private func list(ulez: [String: String]) -> some View {
        VStack(alignment: .leading, spacing: Space.section) {
            if nearby.free.isEmpty {
                Text("Nothing free for \(BayText.duration(minutes)) \(nearby.isMissingStreets ? "on the streets that loaded" : "within a mile").").font(.subheadline).foregroundStyle(.secondary)
            } else {
                RowGroup(title: "Free, nearest first") { ForEach(nearby.free) { row($0, ulez: ulez[$0.id]) } }
            }
            if !nearby.paid.isEmpty {
                RowGroup(title: nearby.destination == nil ? "Paid, cheapest first" : "Paid, nearest first") { ForEach(nearby.paid) { row($0, ulez: ulez[$0.id]) } }
            }
        }
        .allowsHitTesting(!nearby.isSettling)
    }

    private var missingStreets: some View {
        VStack(alignment: .leading, spacing: Space.item) {
            Label("Some streets couldn’t load, so there may be more than this. Check your connection.", systemImage: "wifi.exclamationmark").font(.subheadline.weight(.medium))
            Button("Try again") { Task { await find() } }.buttonStyle(.quiet)
        }
    }

    private var note: String {
        let all = nearby.free + nearby.paid
        return [nearby.destination == nil ? nil : nearby.arrival == nil ? "Tap a street to drive there." : "Tap a street to see it on the map and get directions.",
                "CanPark can’t see which bays are taken. Check the sign before you leave the car.",
                "It doesn’t know every council’s longest stay, so the sign may allow less time.",
                nearby.paid.isEmpty ? nil : nearby.paid.contains(where: \.isForCar)
                    ? "Prices are a guide for the whole stay, worked out for your car where the council’s prices depend on it."
                    : "Prices are a guide for the whole stay, from the cleanest cars to the most polluting. Some councils charge diesels more.",
                all.contains { $0.bays == 0 } ? "Where no number of bays is shown, only the zone’s hours are known, so look for a marked bay." : nil,
                all.contains(where: \.hasEventDays) ? "CanPark doesn’t know when match and event days are, so check the sign for them." : nil]
            .compactMap { $0 }.joined(separator: " ")
    }

    private func find() async {
        // The map's colours are for the same time as the list.
        if let arrival = nearby.arrival { model.pick(model.rules.moment(for: arrival)) } else { model.useNow() }
        let began = Date()
        guard let middle = await nearby.find(minutes: minutes, car: model.car), pages.page == .nearby, nearby.shouldShow(middle) else { return }
        if let touched = model.mapTouchedAt, touched > began { return }     // being looked at by hand
        model.cameraTarget = middle
    }

    private func close() {
        if nearby.arrival != nil { model.useNow() }
        let wasAroundPlace = nearby.destination != nil
        pages.close()
        if wasAroundPlace { nearby.startAfresh() }     // the next list is near the phone unless it's asked for from a place
    }

    private func choose(_ spot: NearbySpot) {
        guard nearby.arrival == nil else {     // not leaving yet: its page has directions
            model.cameraTarget = spot.coordinate
            model.selection = spot.selection
            return
        }
        nearby.driving(to: spot)
        if let other = DriveApp.installed.first(where: { $0.rawValue == app }) { UIApplication.shared.open(other.url(to: spot.coordinate)) }
        else { Task { await navigator.drive(to: spot.coordinate, title: spot.street) } }
    }

    /// The map's blue for paying, but paler in the dark: small text needs more contrast than a line on the map.
    private static let paid = UIColor.themed(0x1e3a8a, 0x60a5fa)

    private func row(_ spot: NearbySpot, ulez: String?) -> some View {
        Button { choose(spot) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(spot.street).font(.headline)
                    Text(spot.stay).font(.subheadline)
                    if spot.hasEventDays { Label("Hours can differ on event days", systemImage: "sportscourt.fill").font(.footnote.weight(.medium)) }
                    Text(details(spot, ulez: ulez)).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Text(spot.isFree ? "Free" : spot.cost.map(NearbyParking.text) ?? "See sign").font(.headline).monospacedDigit()
                    .foregroundStyle(Color(spot.isFree ? ParkingStatus.free.uiColor : Self.paid)).multilineTextAlignment(.trailing)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(nearby.arrival == nil ? "Starts directions" : "Shows it on the map")
    }

    private func details(_ spot: NearbySpot, ulez: String?) -> String {
        [RoadDistance.short(spot.distance) + " away", spot.bays == 0 ? nil : spot.bays == 1 ? "1 bay" : "\(spot.bays) bays",
         nearby.inCharge.contains(spot.id) ? "Congestion Charge" : nil, ulez,
         nearby.tried.contains(spot.id) ? "already tried" : nil].compactMap { $0 }.joined(separator: ", ")
    }
}

/// While the list is worked out. On a poor connection that can take a while, so it says what it's waiting for.
private struct FindingParking: View {
    @State private var isSlow = false
    var body: some View {
        HStack(spacing: 8) { ProgressView().controlSize(.small); Text(isSlow ? "Still loading the streets…" : "Finding parking…") }
            .font(.subheadline).foregroundStyle(.secondary).frame(minHeight: 44)
            .task {
                try? await Task.sleep(for: .seconds(5))
                if !Task.isCancelled { isSlow = true }
            }
    }
}

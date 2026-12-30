import SwiftUI

/// Driving: a low sheet with the arrival time, voice and End, so the map does the talking. The next turn is in
/// `TurnBanner`, over the map. On arrival it grows to say what parking is like,
/// as the page the drive was planned from did, and to find somewhere else if that won't do.
struct DrivePage: View {
    let model: AppModel
    let navigator: Navigator
    let pages: SheetPages
    let findParking: () -> Void

    var body: some View {
        if navigator.phase == .arrived { arrived } else { driving }
    }

    private var driving: some View {
        HStack(spacing: Space.item) {
            if let p = navigator.progress { trip(p) }
            Spacer(minLength: 0)
            if !navigator.isFollowing {
                round("location.north.fill", "Re-centre") { navigator.isFollowing = true }
            } else if let p = navigator.progress, p.remaining < 1600 {     // about there: time to look for a space
                round("parkingsign", "Find parking near me", action: findParking)
            }
            round(navigator.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill", navigator.isMuted ? "Turn voice on" : "Mute voice") {
                navigator.isMuted.toggle()
            }
            Button("End", action: pages.close).buttonStyle(.quiet).fixedSize().accessibilityLabel("End navigation")
        }
        .padding(.horizontal, Space.edge).padding(.top, Space.item)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)     // the sheet keeps to one row so the map stays in view
    }

    private func round(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.headline).frame(width: 46, height: 46).background(Circle().fill(Color(.tertiarySystemFill)))
        }
        .buttonStyle(.plain).accessibilityLabel(label)
    }

    private func trip(_ p: RouteProgress) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(Date().addingTimeInterval(p.remainingTime), style: .time).font(.title2.bold())
                .accessibilityHint("Arrival time")
            Text("\(DriveText.duration(p.remainingTime)) left, \(RoadDistance.short(p.remaining))")
                .font(.subheadline).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var arrived: some View {
        SheetPage(title: "You’ve arrived", subtitle: navigator.place?.title, close: pages.close) {
            if let place = navigator.place {
                // A street or bay that's still picked under the drive gives the same answer as before it.
                let card = (navigator.isDirect ? model.card : nil) ?? model.card(near: place.coordinate)
                VStack(alignment: .leading, spacing: Space.item) {
                    ParkingThere(card: card, day: model.moment.day, place: place.title)
                    if let card { ParkingDay(card: card, model: model) }
                }
            }
            VStack(spacing: Space.item) {
                FindParkingButton(action: findParking).buttonStyle(.main)
                Button("Done", action: pages.close).buttonStyle(.quiet)
            }
        }
    }
}

/// The next turn, and anything that needs attention right now, floating over the map while
/// driving: visible whatever the sheet beneath is showing, and clear of the Dynamic Island.
struct TurnBanner: View {
    let navigator: Navigator

    var body: some View {
        if navigator.phase == .driving {
            VStack(spacing: Space.item) {
                if let p = navigator.progress { turn(p) }
                if let note { Text(note).font(.footnote).frame(maxWidth: .infinity, alignment: .leading).mapChrome() }
            }
            .padding(.horizontal, Space.edge)
            .padding(.top, 8)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)     // already large, and the road must stay in view
        }
    }

    private var note: String? {
        if navigator.isRerouting { return "Finding a new route…" }
        if let e = navigator.error { return e }
        if navigator.hasWeakSignal { return "Waiting for a better GPS signal…" }
        return navigator.fix == nil ? "Finding you…" : nil
    }

    private func turn(_ p: RouteProgress) -> some View {
        HStack(spacing: 16) {
            Image(systemName: TurnIcon.name(for: p.instruction)).font(.largeTitle.bold()).frame(minWidth: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(RoadDistance.short(p.toTurn)).font(.title.bold()).monospacedDigit()
                Text(p.instruction).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                if let then = p.then { Text("Then: \(then)").font(.footnote).opacity(0.8).lineLimit(1) }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: Space.radius, style: .continuous).fill(Color(white: 0.1)))
        .accessibilityElement(children: .combine)
    }
}

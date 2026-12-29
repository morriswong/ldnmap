import SwiftUI

/// Driving: a fixed, low sheet so the map does the talking. The next turn, reroutes and signal
/// trouble live in `TurnBanner`, over the map; this sheet carries only what needs the fixed bottom
/// spot: arrival, voice, re-centre and End. On arrival, the sheet grows to show what came next.
struct DrivePage: View {
    let model: AppModel
    let navigator: Navigator
    let parked: ParkedModel
    let pages: SheetPages

    var body: some View {
        VStack(alignment: .leading, spacing: Space.item) {
            if navigator.phase == .arrived { arrived } else { driving }
        }
        .padding(.horizontal, Space.item)
        .padding(.vertical, Space.item)
    }

    @ViewBuilder private var driving: some View {
        HStack {
            if !navigator.isFollowing { recentreButton }
            Spacer(minLength: 0)
            muteButton
        }
        HStack {
            if let p = navigator.progress { trip(p) }
            Spacer(minLength: 0)
            endButton
        }
    }

    private var recentreButton: some View {
        Button { navigator.isFollowing = true } label: {
            Label("Re-centre", systemImage: "location.north.fill").font(.subheadline.weight(.semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, 16).frame(minHeight: 44)
                .background(Capsule().fill(Color(UIColor.brandYellow)))
        }
        .buttonStyle(.plain)
    }

    private var muteButton: some View {
        Button { navigator.isMuted.toggle() } label: {
            Image(systemName: navigator.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: 18, weight: .semibold))
                .frame(width: 44, height: 44)
                .background(Circle().fill(Color(.tertiarySystemFill)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(navigator.isMuted ? "Turn voice on" : "Mute voice")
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

    private var endButton: some View {
        Button { navigator.end() } label: {
            Text("End").font(.headline)
                .padding(.horizontal, 20).frame(minHeight: 44)
                .background(Capsule().fill(Color(.tertiarySystemFill)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("End navigation")
    }

    private var arrived: some View {
        VStack(alignment: .leading, spacing: Space.item) {
            Text("You’ve arrived").font(.title3.bold()).accessibilityAddTraits(.isHeader)
            if let c = navigator.place?.coordinate { ParkingLine(card: model.card(near: c)) }
            Button {
                navigator.end()
                pages.open(.car)
                Task { await parked.parkHere() }
            } label: { Label("I parked here", systemImage: "parkingsign.circle.fill") }
            .buttonStyle(.main)
            Button("Done") { navigator.end() }.buttonStyle(.quiet)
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
            .padding(.top, 59)   // the Dynamic Island's own safe height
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
            Image(systemName: TurnIcon.name(for: p.instruction)).font(.system(size: 38, weight: .bold)).frame(width: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(RoadDistance.short(p.toTurn)).font(.title.bold()).monospacedDigit()
                Text(p.instruction).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                if let then = p.then { Text("Then: \(then)").font(.footnote).opacity(0.8).lineLimit(1) }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: Space.radius + 2, style: .continuous).fill(Color(white: 0.1)))
        .accessibilityElement(children: .combine)
    }
}

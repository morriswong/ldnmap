import SwiftUI

/// Over the map while driving: the next turn at the top, the arrival time and End at the bottom.
struct DrivePage: View {
    let model: AppModel
    let navigator: Navigator
    let parked: ParkedModel
    let pages: SheetPages

    var body: some View {
        VStack(spacing: 10) {
            if navigator.phase == .arrived { Spacer(); arrived } else {
                turn
                if let note { Text(note).font(.footnote).padding(10).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12)) }
                Spacer()
                HStack {
                    if !navigator.isFollowing {
                        Button { navigator.isFollowing = true } label: {
                            Label("Re-centre", systemImage: "location.north.fill")
                                .font(.headline).foregroundStyle(.black)
                                .padding(.horizontal, 16).frame(minHeight: 48)
                                .background(Capsule().fill(Color(UIColor.brandYellow)))
                        }
                    }
                    Spacer()
                    Button { navigator.isMuted.toggle() } label: {
                        Image(systemName: navigator.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 20, weight: .semibold)).foregroundStyle(.black)
                            .frame(width: 48, height: 48)
                            .background(Circle().fill(Color(UIColor.brandYellow)))
                    }
                    .accessibilityLabel(navigator.isMuted ? "Turn voice on" : "Mute voice")
                }
                trip
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var note: String? {
        if navigator.isRerouting { return "Finding a new route…" }
        if let e = navigator.error { return e }
        if navigator.hasWeakSignal { return "Waiting for a better GPS signal…" }
        return navigator.fix == nil ? "Finding you…" : nil
    }

    @ViewBuilder private var turn: some View {
        if let p = navigator.progress {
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
            .background(RoundedRectangle(cornerRadius: 18).fill(Color(white: 0.1)))
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private var trip: some View {
        HStack {
            if let p = navigator.progress {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Date().addingTimeInterval(p.remainingTime), style: .time).font(.title2.bold())
                        .accessibilityHint("Arrival time")
                    Text("\(DriveText.duration(p.remainingTime)) · \(RoadDistance.short(p.remaining))")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            Spacer()
            endButton("End")
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 18).fill(Color(.systemBackground)))
    }

    private var arrived: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("You’ve arrived").font(.title2.bold())
            if let c = navigator.place?.coordinate { ParkingLine(card: model.card(near: c)) }
            Text("Check the signs before you leave the car.").font(.footnote).foregroundStyle(.secondary)
            Button { navigator.end() } label: { Text("Done").modifier(MainButton()) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 18).fill(Color(.systemBackground)))
    }

    private func endButton(_ title: String) -> some View {
        Button { navigator.end() } label: {
            Text(title).font(.headline).foregroundStyle(.white)
                .padding(.horizontal, 22).frame(minHeight: 48)
                .background(Capsule().fill(Color(UIColor(hex: 0xc81e1e))))
        }
        .accessibilityLabel("End navigation")
    }
}

/// The next turn, over the top of the map while driving.
struct TurnBanner: View {
    let navigator: Navigator
    var body: some View { EmptyView() }
}

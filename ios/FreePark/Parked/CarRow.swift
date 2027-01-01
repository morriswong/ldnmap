import SwiftUI

/// Where the car is, when there's nothing to do about it. At home it's the permit's line instead.
struct CarLine: View {
    let parked: ParkedModel
    let pages: SheetPages
    var body: some View {
        if let car = parked.car, !car.isSettledAtHome, !CarCard.isNeeded(parked) {
            SlimLine(icon: "car.fill", title: "Your car", detail: (car.place == "Your car" ? "" : car.place + ", ") + ParkedText.past(car.parkedAt, now: parked.now)) { pages.open(.car) }
                .accessibilityHint("Opens your parked car")
        }
    }
}

/// The parked car on the home page while it's being watched: how long is left, in the same words as the car's own page.
struct CarCard: View {
    let parked: ParkedModel
    let pages: SheetPages
    @State private var confirmsMoved = false
    @Environment(\.dynamicTypeSize) private var typeSize

    static func isNeeded(_ parked: ParkedModel) -> Bool { parked.car.map { !$0.isSettledAtHome && $0.reminder != .off } ?? false }

    var body: some View {
        if let car = parked.car, Self.isNeeded(parked) {
            Button { pages.open(.car) } label: {
                if let left = TimeLeft(car, now: parked.now) { TimeLeftCard(left: left) }
                else {
                    StatusCard(status: car.mustMove(at: parked.now) ? .tfl : car.nowKind(at: parked.now).status,
                               title: car.headline(at: parked.now), detail: detail(car), opens: true)
                }
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens your parked car")
            // The two ways that's wrong, a tap away: the car isn't there any more, or it can stay.
            if car.mustMove(at: parked.now) {
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
                layout {
                    if !car.isHome { ThisIsHomeButton(parked: parked) }
                    Button { confirmsMoved = true } label: { Label("I’ve moved it", systemImage: "car.side") }
                }
                .buttonStyle(.quiet)
                .asksIfMoved(isPresented: $confirmsMoved) { Task { await parked.moved() } }
            }
        }
    }

    private func name(_ car: ParkedCar) -> String { car.place == "Your car" ? car.place : "Your car: \(car.place)" }     // or saved with no street name known
    private func detail(_ car: ParkedCar) -> String {
        let place = name(car)
        if let overdue = car.overdue(at: parked.now) {
            return place + ", parked at \(ParkedText.past(car.parkedAt, now: parked.now)). " + overdue
        }
        return car.hasEventDays ? place + ". Hours can differ on match or event days." : place
    }
}

/// "42 min left", and what to do by when.
struct TimeLeft: Equatable {
    let title, detail: String

    /// nil when nothing ends in the next twelve hours: a day or a date says that better.
    init?(_ car: ParkedCar, now: Date) {
        guard let end = car.deadline(after: now)?.date else { return nil }
        let minutes = Int((end.timeIntervalSince(now) / 60).rounded(.up))
        guard minutes <= 12 * 60 else { return nil }
        let hours = minutes / 60, rest = minutes % 60
        title = (hours == 0 ? "\(rest) min" : rest == 0 ? "\(hours) hr" : "\(hours) hr \(rest) min") + " left"
        detail = car.headline(at: now) + (car.place == "Your car" ? "" : ", " + car.place)
    }
}

private struct TimeLeftCard: View {
    let left: TimeLeft
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "timer").font(.title.weight(.semibold)).foregroundStyle(Color(UIColor.brandYellow)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) { Text(left.title).font(.title3.bold()).monospacedDigit(); Text(left.detail).font(.subheadline).opacity(0.8) }
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.bold()).opacity(0.7).accessibilityHidden(true)
        }
        .foregroundStyle(.white).padding(.horizontal, 16).padding(.vertical, 14)
        .background(Color(UIColor.themed(0x111111, 0x000000)), in: RoundedRectangle(cornerRadius: Space.radius, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// The parked car when there's nothing to do: no parking colour.
struct QuietCard: View {
    let icon: String
    let title: String
    let detail: String
    var opens = false

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.title.weight(.semibold)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title3.bold())
                Text(detail).font(.subheadline)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if opens { Image(systemName: "chevron.right").font(.footnote.bold()).accessibilityHidden(true) }
        }
        .padding(Space.edge - 4).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: Space.radius, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct ThisIsHomeButton: View {
    let parked: ParkedModel
    var body: some View {
        Button { Task { await parked.setHome() } } label: { Label("This is home", systemImage: "house") }
            .accessibilityHint("You won’t be asked to move your car here")
    }
}

extension View {
    /// Asked the same way wherever the saved spot can be cleared.
    func asksIfMoved(isPresented: Binding<Bool>, moved: @escaping () -> Void) -> some View {
        confirmationDialog("Have you moved your car?", isPresented: isPresented, titleVisibility: .visible) {
            Button("I’ve moved it", role: .destructive, action: moved)
        } message: { Text("This clears the saved spot and its reminder.") }
    }
}

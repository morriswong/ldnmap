import SwiftUI

/// The parked car on the home page: what to do next and by when, in the same colour and words as the car's own page.
/// There only when a car is saved, and never cut short.
struct CarCard: View {
    let parked: ParkedModel
    let pages: SheetPages
    @State private var confirmsMoved = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if let car = parked.car {
            Button { pages.open(.car) } label: {
                if car.isSettledAtHome {
                    QuietCard(icon: "house.fill", title: car.headline(at: parked.now), detail: "No reminders while your car is here.", opens: true)
                } else if car.reminder == .off {     // nothing asked for, so just where it is
                    QuietCard(icon: "car.fill", title: name(car), detail: "Parked at \(ParkedText.past(car.parkedAt, now: parked.now)). Tap for the parking hours.", opens: true)
                } else {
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

/// "I parked here", from the home page: saves the spot and opens its page.
struct ParkHereButton: View {
    let parked: ParkedModel
    let pages: SheetPages

    /// With no car saved, or one at home: nothing asks for that one to be moved, so it's often still saved after driving off.
    static func isOffered(for car: ParkedCar?) -> Bool { car?.isHome ?? true }

    var body: some View {
        Button {
            pages.open(.car)
            Task { await parked.parkHere() }
        } label: { Label("I parked here", systemImage: "parkingsign.circle.fill") }
        .buttonStyle(.quiet)
    }
}

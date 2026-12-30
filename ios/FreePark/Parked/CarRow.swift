import SwiftUI

/// The parked car on the home page: what to do next and by when, in the same colour and words as the car's own page.
/// There only when a car is saved, and never cut short.
struct CarCard: View {
    let parked: ParkedModel
    let pages: SheetPages
    @State private var confirmsMoved = false

    var body: some View {
        if let car = parked.car {
            Button { pages.open(.car) } label: {
                StatusCard(status: car.mustMove(at: parked.now) ? .tfl : car.nowKind(at: parked.now).status,
                           title: car.headline(at: parked.now), detail: detail(car), opens: true)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens your parked car")
            // An old spot is often one that was never cleared, so that's one tap from here.
            if car.mustMove(at: parked.now) {
                Button { confirmsMoved = true } label: { Label("I’ve moved it", systemImage: "car.side") }
                    .buttonStyle(.quiet)
                    .asksIfMoved(isPresented: $confirmsMoved) { Task { await parked.moved() } }
            }
        }
    }

    private func detail(_ car: ParkedCar) -> String {
        let place = car.place == "Your car" ? car.place : "Your car: \(car.place)"     // saved with no street name known
        if let overdue = car.overdue(at: parked.now) {
            return place + ", parked at \(ParkedText.past(car.parkedAt, now: parked.now)). " + overdue
        }
        return car.hasEventDays ? place + ". Hours can differ on match or event days." : place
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

    var body: some View {
        Button {
            pages.open(.car)
            Task { await parked.parkHere() }
        } label: { Label("I parked here", systemImage: "parkingsign.circle.fill") }
        .buttonStyle(.quiet)
    }
}

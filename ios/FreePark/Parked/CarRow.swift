import SwiftUI

/// The parked car on the home page: what to do next and by when, in the same colour and words as the car's own page.
/// There only when a car is saved, and never cut short.
struct CarCard: View {
    let parked: ParkedModel
    let pages: SheetPages

    var body: some View {
        if let car = parked.car {
            Button { pages.open(.car) } label: {
                StatusCard(status: car.mustMove(at: parked.now) ? .tfl : car.nowKind(at: parked.now).status,
                           title: car.headline(at: parked.now), detail: detail(car), opens: true)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens your parked car")
        }
    }

    private func detail(_ car: ParkedCar) -> String {
        let place = car.place == "Your car" ? car.place : "Your car: \(car.place)"     // saved with no street name known
        return car.hasEventDays ? place + ". Hours can differ on match or event days." : place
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

import SwiftUI

/// The parked car on the home page: "I parked here", or where it is and what's next, in one glance.
struct CarRow: View {
    let parked: ParkedModel
    let pages: SheetPages

    var body: some View {
        Button {
            pages.open(.car)
            if parked.car == nil { Task { await parked.parkHere() } }
        } label: {
            if let car = parked.car {
                HStack(spacing: 12) {
                    Image(systemName: "car.fill").accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(car.place).lineLimit(1)
                        Text(car.headline(at: parked.now)).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .accessibilityElement(children: .combine)
            } else {
                Label("I parked here", systemImage: "parkingsign.circle.fill")
            }
        }
        .buttonStyle(.quiet)
    }
}

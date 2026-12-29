import SwiftUI

/// The parked car on the home page: "I parked here", or where it is and what's next.
struct CarRow: View {
    let parked: ParkedModel
    let pages: SheetPages
    var body: some View {
        Button {
            pages.open(.car)
            if parked.car == nil { Task { await parked.parkHere() } }
        } label: { Label(parked.car?.headline(at: parked.now) ?? "I parked here", systemImage: "parkingsign.circle.fill") }
        .buttonStyle(.quiet)
    }
}

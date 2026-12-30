import SwiftUI

/// How to use the app, in the words on its own buttons. Shown the first time it opens, then from the home page.
struct WelcomePage: View {
    let model: AppModel
    let pages: SheetPages

    var body: some View {
        SheetPage(title: "How CanPark works", subtitle: "See where you can park in London, and for how long.", close: pages.close) {
            RowGroup {
                VStack(alignment: .leading, spacing: 10) {
                    InfoRow(icon: "map.fill", title: "The colours are for now", text: "Tap a street to see its hours, price and longest stay.")
                    ParkingKey(model: model).padding(.leading, InfoRow.indent)
                }
                InfoRow(icon: "parkingsign", title: "Need a space? Tap “Find parking near me”",
                        text: "It lists the closest places you can park now, with the price and the walk. Going somewhere else? Search for it first.")
                InfoRow(icon: "parkingsign.circle.fill", title: "Parked? Tap “I parked here”",
                        text: "It saves the spot and tells you if there’s a time you need to move by. Tap “I’ve moved it” when you leave.")
                InfoRow(icon: "car.fill", title: "Tap “Add car” if you like",
                        text: "Your number plate gives you prices for your car, its MOT date and any safety recall.")
            }
            Button("Got it", action: pages.close).buttonStyle(.main)
            Text("Always check the sign on the street. It’s the one that counts.").font(.footnote).foregroundStyle(.secondary)
        }
    }
}

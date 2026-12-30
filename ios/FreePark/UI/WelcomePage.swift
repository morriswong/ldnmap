import SwiftUI

/// How to use the app, in the words on its own buttons. Shown the first time it opens, then from the home page.
struct WelcomePage: View {
    let model: AppModel
    let pages: SheetPages

    var body: some View {
        SheetPage(title: "How CanPark works", subtitle: "See where you can park in London, and for how long.", close: pages.close) {
            RowGroup {
                InfoRow(icon: "parkingsign", title: "Need a space?", text: "Tap “Find parking near me”, or search for where you’re going.")
                InfoRow(icon: "parkingsign.circle.fill", title: "Just parked?", text: "Tap “I parked here”. CanPark tells you if you need to move, and when.")
                InfoRow(icon: "house.fill", title: "Parked at home?", text: "Save your spot, then tap “This is home”. It won’t ask you to move from there.")
                VStack(alignment: .leading, spacing: 10) {
                    InfoRow(icon: "map.fill", title: "The colours are for right now", text: "Tap a street for its hours and price.")
                    ParkingKey(model: model).padding(.leading, InfoRow.indent)
                }
            }
            Button("Got it", action: pages.close).buttonStyle(.main)
            Text("Always check the sign on the street. It’s the one that counts.").font(.footnote).foregroundStyle(.secondary)
        }
    }
}

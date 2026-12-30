import SwiftUI

/// What being an iPhone app, rather than a website in a wrapper, does for the driver. Shown once, then from Map options.
struct AboutPage: View {
    let pages: SheetPages

    var body: some View {
        SheetPage(title: "Made for iPhone", subtitle: "CanPark is a native iOS app. Tap “I parked here” and your iPhone does the rest.",
                  close: pages.close) {
            RowGroup {
                row("lock.iphone", "On your Lock Screen",
                    "A countdown to the time you need to move, when there is one, in the Dynamic Island too if your iPhone has one. While you’re just paying, it shows where your car is instead.")
                row("bell.badge.fill", "Alerts that work offline",
                    "Set on your iPhone, 30 and 10 minutes before a time you need to move. They need no signal.")
                row("exclamationmark.shield.fill", "Reminders before a fine",
                    "Tap the car button beside the search box and add your number plate for MOT reminders and any outstanding safety recall, and tap when you drive through a charge so you don’t forget to pay.")
                row("mic.fill", "Ask Siri",
                    "“Find parking with CanPark”, “I’ve parked with CanPark”, or “When do I move my car with CanPark”. The Action button can do them too: choose one in Settings, Action Button.")
                row("square.grid.2x2.fill", "Widgets", "Touch and hold your Home or Lock Screen, tap Edit or Customise, and add CanPark: one shows your parked car, one finds parking in a tap.")
                row("hand.raised.fill", "Private", "Your parking spot, your car and the last five places you searched for are saved only on this iPhone. Your number plate is sent only to look it up with DVSA and DVLA. No account, and no tracking in the background.")
            }
            Button("Got it", action: pages.close).buttonStyle(.main)
        }
    }

    private func row(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).font(.headline).foregroundStyle(Color(UIColor.themed(0x1d4ed8, 0x60a5fa))).frame(width: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(text).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

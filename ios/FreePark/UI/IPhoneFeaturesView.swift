import SwiftUI

/// What being an iPhone app, rather than a website in a wrapper, does for the driver. Shown once, then from Map options.
struct IPhoneFeaturesView: View {
    static let seenKey = "hasSeenIPhoneFeatures"
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Made for iPhone").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    Text("CanPark is a native iOS app. Tap “I parked here” and your iPhone does the rest.").font(.title3).foregroundStyle(.secondary)
                }
                row("lock.iphone", "On your Lock Screen", "A countdown to when you need to move, in the Dynamic Island too if your iPhone has one. It shows when that’s under 8 hours away.")
                row("bell.badge.fill", "Alerts that work offline", "Set on your iPhone, 30 and 10 minutes before. They need no signal.")
                row("mic.fill", "Ask Siri", "“I’ve parked with CanPark”, or “When do I move my car with CanPark”. The Action button can do it too: choose it in Settings, Action Button.")
                row("square.grid.2x2.fill", "Widgets", "Touch and hold your Home or Lock Screen, tap Edit or Customise, and add CanPark.")
                row("hand.raised.fill", "Private", "Your parking spot is saved only on this iPhone. No account, and no tracking in the background.")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24).padding(.top, 36).padding(.bottom, 12)
        }
        .safeAreaInset(edge: .bottom) {
            Button { dismiss() } label: { Text("Got it").modifier(MainButton()) }.padding(.horizontal, 24).padding(.vertical, 12).background(.bar)
        }
        .presentationDragIndicator(.visible)
        .presentationBackground(Color(.systemBackground))
    }

    private func row(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: icon).font(.title2.weight(.semibold)).foregroundStyle(Color(UIColor.themed(0x1d4ed8, 0x60a5fa))).frame(width: 36).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

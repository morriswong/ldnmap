import SwiftUI

/// Above the dock: "I parked here", or where the car is and what's next.
struct ParkedButton: View {
    let parked: ParkedModel

    var body: some View {
        Button { if parked.car == nil { Task { await parked.parkHere() } } else { parked.showsSheet = true } } label: {
            HStack(spacing: 10) {
                Image(systemName: parked.car == nil ? "parkingsign.circle.fill" : "car.fill").font(.title3)
                if let car = parked.car {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(car.headline(at: parked.now)).font(.headline)
                        Text(car.place).font(.subheadline).lineLimit(1)
                    }
                } else { Text("I parked here").font(.headline) }
            }
            .multilineTextAlignment(.leading)
            .foregroundStyle(.black)
            .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 48)
            .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color(UIColor.brandYellow)))
            .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityHint(parked.car == nil ? "Saves where your car is and tells you when to move it" : "Shows your parked car")
    }
}

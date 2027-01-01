import SwiftUI

/// What the signs on the map mean. For the welcome cards: after that the map speaks for itself.
struct ParkingKey: View {
    private static let signs: [(status: ParkingStatus, words: String)] = [(.ctrl, "Pay"), (.free, "Free"), (.permit, "Not for you"), (.unknown, "Check the sign")]

    var body: some View {
        // Two columns; one at the largest text sizes, where the words may wrap.
        ViewThatFits(in: .horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 28, verticalSpacing: 12) {
                ForEach([0, 2], id: \.self) { i in GridRow { item(Self.signs[i]).fixedSize(); item(Self.signs[i + 1]).fixedSize() } }
            }
            VStack(alignment: .leading, spacing: 10) { ForEach(Self.signs, id: \.words) { item($0) } }
        }
        .font(.body.weight(.medium))
    }

    /// A bit of street with its sign on it, as thick or thin as on the map.
    private func item(_ sign: (status: ParkingStatus, words: String)) -> some View {
        let colour = Color(sign.status.uiColor), can = sign.status.canPark
        return HStack(spacing: 10) {
            ZStack {
                Capsule().fill(colour).frame(width: 54, height: can ? 7 : 3)
                Group {
                    if can { Text(sign.status == .free ? "£0" : sign.status == .ctrl ? "£" : "?").font(.system(size: 14, weight: .heavy)) }
                    else { Capsule().frame(width: 9, height: 3) }
                }
                .foregroundStyle(Color(UIColor.onStatus))
                .frame(width: sign.status == .free ? 30 : can ? 23 : 18, height: can ? 23 : 18)
                .background(colour, in: Capsule()).padding(1.5).background(Color.sheet, in: Capsule())
            }
            .accessibilityHidden(true)
            Text(sign.words)
        }
        .accessibilityElement(children: .combine)
    }
}

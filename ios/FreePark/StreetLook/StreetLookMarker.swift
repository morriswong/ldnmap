import SwiftUI

/// What sits on the map under a street photo: the spot it's of, whether you can park there, and an arrow each way along
/// the street. The map moves under it.
struct StreetLookMarker: View {
    let look: StreetLook
    let model: AppModel
    @State private var pillHeight = 0.0

    var body: some View {
        GeometryReader { screen in
            let middle = CGPoint(x: screen.size.width / 2, y: screen.size.height * StreetLook.spotHeight)
            ZStack {
                dot.position(middle)
                if let answer = look.answer {
                    pill(answer)
                        .onGeometryChange(for: Double.self) { $0.size.height } action: { pillHeight = $0 }
                        .position(x: middle.x, y: middle.y + StreetLookLayout.answer(height: pillHeight, arrows: look.steps.map { $0.bearing - look.heading }))
                        .transition(.opacity)
                }
                ForEach(Array(look.steps.enumerated()), id: \.offset) { _, step in
                    if look.spot != nil { arrow(step, from: middle) }
                }
            }
        }
        .ignoresSafeArea()
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .animation(.easeOut(duration: 0.15), value: look.spot == nil)
    }

    private var dot: some View {
        Image(systemName: "binoculars.fill").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
            .frame(width: 34, height: 34).background(Color(UIColor.systemBlue), in: .circle)
            .overlay { Circle().strokeBorder(.white, lineWidth: 2.5) }
            .shadow(color: .black.opacity(0.3), radius: look.spot == nil ? 8 : 3, y: look.spot == nil ? 6 : 1)
            .allowsHitTesting(false).accessibilityHidden(true)
    }

    /// The street card's own words. A tap opens the card.
    private func pill(_ answer: StreetLook.Answer) -> some View {
        var card: ParkingCard?, words: String
        switch answer {
        case let .street(c): card = c; words = ShortAnswer(card: c, day: model.moment.day).title
        case let .zone(c): card = c; words = ShortAnswer(card: c, day: model.moment.day).title
        case .noBay: card = model.card; words = "No parking bay here"
        case .zoomIn: words = "Zoom in for parking"
        case .unknown: words = "No parking details here"
        case .failed: words = "Parking didn’t load here"
        }
        let isForHere = if case .street = answer { true } else { false }
        // The hours round here aren't a yes to this very spot, which may have double yellow lines. So it's only outlined
        // in its colour, and says what to look for in the photo.
        let isZone = if case .zone = answer { true } else { false }
        let colour = Color((isForHere || isZone ? card?.status ?? .unknown : .unknown).uiColor)
        let time = (isForHere || isZone) && !model.isNow ? ClockText.moment(model.moment) : nil
        let small = [time, isZone ? "check signs and lines" : nil].compactMap { $0 }.joined(separator: " · ")
        return Button { look.close(showingStreet: true) } label: {
            VStack(spacing: 0) {
                HStack(spacing: 5) {
                    Text(words).font(.subheadline.bold())
                    if card != nil { Image(systemName: "chevron.right").font(.caption2.bold()).opacity(0.7) }
                }
                if !small.isEmpty { Text(small.prefix(1).uppercased() + small.dropFirst()).font(.caption2.weight(.semibold)).opacity(0.85) }
            }
            .multilineTextAlignment(.center)
            .foregroundStyle(isZone ? Color.primary : Color(UIColor.onStatus))
            .padding(.horizontal, 14).padding(.vertical, 8).frame(minHeight: 38)
            .background(isZone ? Color.card : colour, in: .capsule)
            .overlay { if isZone { Capsule().strokeBorder(colour, lineWidth: 3) } }
            .shadow(color: .black.opacity(0.25), radius: 4, y: 1)
            .frame(maxWidth: 300)
        }
        .buttonStyle(.plain)
        .allowsHitTesting(card != nil)
        .accessibilityLabel([words, isZone ? "Check signs and lines" : nil, card?.title].compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint(card == nil ? "" : "Opens the street’s details")
    }

    private func arrow(_ step: StreetStep, from middle: CGPoint) -> some View {
        let degrees = step.bearing - look.heading
        let at = StreetLookLayout.arrow(towards: degrees)
        return Button { look.take(step) } label: {
            Image(systemName: "chevron.up").font(.system(size: 17, weight: .heavy)).rotationEffect(.degrees(degrees))
                .frame(width: StreetLookLayout.arrowFace, height: StreetLookLayout.arrowFace).background(Color.card, in: .circle)
                .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                .frame(width: StreetLookLayout.arrowSize, height: StreetLookLayout.arrowSize).contentShape(.circle)
        }
        .buttonStyle(.plain)
        .position(x: middle.x + at.x, y: middle.y + at.y)
        .accessibilityLabel("Move along the street, \(StreetLookLayout.compass(step.bearing))")
    }
}

/// Where things go round the spot, in points from it.
enum StreetLookLayout {
    static let arrowSize = 44.0, arrowFace = 38.0
    private static let away = 46.0, gap = 24.0

    /// Along the street, always as near.
    static func arrow(towards degrees: Double) -> CGPoint {
        CGPoint(x: sin(degrees * .pi / 180) * away, y: -cos(degrees * .pi / 180) * away)
    }

    /// Above the spot, and above the arrows too on a street that goes up the map.
    static func answer(height: Double, arrows: [Double]) -> Double {
        let top = arrows.map { -arrow(towards: $0).y + arrowFace / 2 + 5 }.max() ?? 0
        return -(max(gap, top) + height / 2)
    }

    static func compass(_ bearing: Double) -> String {
        ["north", "north east", "east", "south east", "south", "south west", "west", "north west"][Int((bearing / 45).rounded()) % 8]
    }
}

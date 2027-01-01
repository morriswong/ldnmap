import SwiftUI

/// One thing per card. The first is only there while there's something to ask.
enum WelcomeCard: Hashable {
    case location, find

    static func needed(location: LocationPermissionState) -> [WelcomeCard] { (location == .authorized ? [] : [.location]) + [.find] }

    /// On whichever card comes first, as that one may start with a question.
    static let intro = "CanPark shows where you can park in London, and for how long."
}

/// How the app works, as cards to swipe through. Shown the first time it opens, then from the home page.
struct WelcomePage: View {
    let model: AppModel
    let location: LocationPermission
    let pages: SheetPages
    @State private var cards: [WelcomeCard]      // settled when it opens, so an answer doesn't take its card away
    @State private var shown: WelcomeCard
    @AppStorage("hasSeenWelcomeCards") private var hasSeen = false

    init(model: AppModel, location: LocationPermission, pages: SheetPages) {
        self.model = model; self.location = location; self.pages = pages
        let cards = WelcomeCard.needed(location: location.state)
        _cards = State(initialValue: cards)
        _shown = State(initialValue: cards[0])
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack { Spacer(); CloseButton(action: close) }.padding(.horizontal, Space.edge).padding(.top, 22)
            TabView(selection: $shown) {
                ForEach(cards, id: \.self) { card($0).tag($0) }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            dots.opacity(cards.count > 1 ? 1 : 0).accessibilityHidden(cards.count < 2).padding(.bottom, Space.section)
        }
        .onChange(of: location.state) { if shown == .location { next() } }
    }

    @ViewBuilder private func card(_ card: WelcomeCard) -> some View {
        let intro = card == cards[0] ? WelcomeCard.intro : nil
        switch card {
        case .location:
            if location.state == .denied {
                WelcomeCardView(icon: "location.slash.fill", intro: intro, title: "Location is off",
                                text: "CanPark can’t show the parking around you until it’s on in Settings. You can still search for a place.") {} buttons: {
                    SettingsButton()
                    Button("Next", action: next).buttonStyle(.main)
                }
            } else {
                WelcomeCardView(icon: "location.fill", intro: intro, title: "See the parking around you",
                                text: "CanPark opens the map where you are and finds the closest spaces. It only looks while you’re using the app.") {} buttons: {
                    if location.state == .authorized {
                        Button("Next", action: next).buttonStyle(.main)
                    } else {
                        // One button: iOS asks the question, with its own way to say no.
                        Button("Continue") { location.locate { model.cameraTarget = $0 } }.buttonStyle(.main)
                    }
                }
            }
        case .find:
            WelcomeCardView(icon: "parkingsign", intro: intro, title: "Need a space?",
                            text: "The home page says what parking is like around you, and when that changes. Tap it to see the whole day, or to park near you. Tap a street for its hours and price.") {
                ParkingKey(model: model)
                Text("Always check the sign on the street. It’s the one that counts.").font(.footnote)
            } buttons: { Button("Start", action: close).buttonStyle(.main) }
        }
    }

    private var index: Int { cards.firstIndex(of: shown) ?? 0 }

    private var dots: some View {
        HStack(spacing: 8) {
            ForEach(cards, id: \.self) { Circle().fill($0 == shown ? Color.primary : Color(.tertiaryLabel)).frame(width: 7, height: 7) }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Card \(index + 1) of \(cards.count)")
    }

    private func next() {
        guard index + 1 < cards.count else { return close() }
        withAnimation { shown = cards[index + 1] }
    }
    private func close() { hasSeen = true; pages.close() }
}

/// A picture, a title and a line or two, with the buttons always in reach below. The title may be the question the buttons
/// answer, so with little room (the sheet pulled down, or very large text) it comes first, without the picture.
private struct WelcomeCardView<More: View, Buttons: View>: View {
    let icon: String
    var intro: String?
    let title: String
    let text: String
    @ViewBuilder let more: More
    @ViewBuilder let buttons: Buttons
    @Environment(\.sheetIsFull) private var isFull
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let hasRoom = isFull && !typeSize.isAccessibilitySize
        VStack(spacing: Space.item) {
            ScrollView {
                VStack(spacing: Space.item + 4) {
                    if hasRoom {
                        Image(systemName: icon).font(.largeTitle.weight(.semibold)).foregroundStyle(Color.action)
                            .frame(width: 92, height: 92).background(Color(.tertiarySystemFill), in: Circle())
                            .padding(.bottom, Space.item).accessibilityHidden(true)
                        introText
                    }
                    Text(title).font(.title.bold()).accessibilityAddTraits(.isHeader)
                    if !hasRoom { introText }
                    Text(text).foregroundStyle(.secondary)
                    more
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity).padding(.horizontal, Space.edge).padding(.top, Space.section)
            }
            .scrollBounceBehavior(.basedOnSize)
            VStack(spacing: 10) { buttons }.padding(.horizontal, Space.edge).padding(.bottom, Space.section)
        }
    }

    @ViewBuilder private var introText: some View { if let intro { Text(intro).font(.headline) } }
}

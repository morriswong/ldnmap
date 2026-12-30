import SwiftUI

/// One thing per card. The first two are only there while there's something to ask.
enum WelcomeCard: Hashable {
    case location, home, parked, find

    static func needed(location: LocationPermissionState, hasHome: Bool) -> [WelcomeCard] {
        (location == .authorized ? [] : [.location]) + (hasHome ? [] : [.home]) + [.parked, .find]
    }

    /// On whichever card comes first, as that one may start with a question.
    static let intro = "CanPark shows where you can park in London, and for how long."

    /// The car's page says to tap the bay on the map instead. That can't be done from a card, and it wouldn't save home.
    static func homeProblem(needsSettings: Bool) -> String {
        needsSettings ? "Your iPhone isn’t giving CanPark your exact location. Turn on Location and Precise Location for CanPark in Settings."
            : "Try again near a window or outside. Or leave it for now: when you’re home, tap “I parked here”, then “This is home”."
    }
}

/// How the app works, as cards to swipe through. Shown the first time it opens, then from the home page.
struct WelcomePage: View {
    let model: AppModel
    let parked: ParkedModel
    let location: LocationPermission
    let pages: SheetPages
    @State private var cards: [WelcomeCard]      // settled when it opens, so an answer doesn't take its card away
    @State private var shown: WelcomeCard
    @AppStorage("hasSeenWelcomeCards") private var hasSeen = false

    init(model: AppModel, parked: ParkedModel, location: LocationPermission, pages: SheetPages) {
        self.model = model; self.parked = parked; self.location = location; self.pages = pages
        let cards = WelcomeCard.needed(location: location.state, hasHome: parked.home != nil)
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
            dots.padding(.bottom, Space.section)
        }
        .onChange(of: location.state) { if shown == .location { next() } }
        // The card stays to say it's saved.
        .onChange(of: parked.home) { _, home in
            guard home != nil else { return }
            model.cameraTarget = parked.coordinate
            say("Home is saved")
        }
        .onChange(of: parked.isSaving) { _, isSaving in if isSaving { say("Finding your spot") } }
        .onChange(of: parked.error) { _, error in if error != nil, parked.home == nil { say("Couldn’t save your home") } }
        .sensoryFeedback(.success, trigger: parked.home) { _, home in home != nil }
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
        case .home:
            if parked.home != nil {
                WelcomeCardView(icon: "checkmark", title: "Home is saved", text: "CanPark won’t ask you to move your car from there.") {} buttons: {
                    Button("Next", action: next).buttonStyle(.main)
                }
            } else if parked.error != nil {
                WelcomeCardView(icon: "house.fill", title: "Couldn’t save your home", text: WelcomeCard.homeProblem(needsSettings: parked.needsSettings)) {} buttons: {
                    if parked.needsSettings { SettingsButton() }
                    Button("Try again", action: saveHome).buttonStyle(.main)
                    Button("Not now", action: skipHome).buttonStyle(.quiet)
                }
            } else {
                WelcomeCardView(icon: "house.fill", intro: intro, title: "Are you at home with your car?",
                                text: "If you have a permit or your own space there, CanPark will never ask you to move it. Your home is saved only on this iPhone.") {} buttons: {
                    // What it's doing is said on the button: at large text sizes, anything under the words above is out of sight.
                    Button(action: saveHome) {
                        if parked.isSaving { HStack(spacing: 10) { ProgressView().tint(.black); Text("Finding your spot…") } } else { Text("Yes, I’m at home") }
                    }
                    .buttonStyle(.main).disabled(parked.isSaving)
                    Button("No", action: skipHome).buttonStyle(.quiet)
                }
            }
        case .parked:
            WelcomeCardView(icon: "parkingsign.circle.fill", intro: intro, title: "Save where you park", text: "Tap “I parked here” when you leave your car, and you’ll find it on the map.") {
                RowGroup {
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle("Remind me to move", isOn: Binding(get: { parked.remindsToMove }, set: { on in Task { await parked.setRemindsToMove(on) } }))
                            .tint(Color(UIColor.signBlue))
                        Text("An alert 30 and 10 minutes before you’d need to. You can change this later.").font(.footnote).foregroundStyle(.secondary)
                        if parked.remindsToMove, parked.alertsDenied {
                            Label("Notifications are off for CanPark, so you won’t be alerted.", systemImage: "bell.slash.fill").font(.footnote)
                            SettingsButton()
                        }
                    }
                }
                .multilineTextAlignment(.leading)
            } buttons: { Button("Next", action: next).buttonStyle(.main) }
        case .find:
            WelcomeCardView(icon: "parkingsign", title: "Need a space?",
                            text: "Tap “Find parking near me”, or search for where you’re going. The map’s colours are for right now. Tap a street for its hours and price.") {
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
    private func close() { hasSeen = true; parked.stopLooking(); pages.close() }

    private func saveHome() { Task { await parked.parkHere(atHome: true) } }
    private func skipHome() { parked.stopLooking(); next() }
    /// For VoiceOver: these change what's on the card, away from what it's reading.
    private func say(_ text: String) { UIAccessibility.post(notification: .announcement, argument: text) }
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

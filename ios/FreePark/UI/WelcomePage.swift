import SwiftUI

/// One thing per card. The first two are only there while there's something to ask.
enum WelcomeCard: Hashable {
    case location, home, parked, find

    static func needed(location: LocationPermissionState, hasHome: Bool) -> [WelcomeCard] {
        (location == .authorized ? [] : [.location]) + (hasHome ? [] : [.home]) + [.parked, .find]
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
        .onChange(of: parked.home) { _, home in
            guard home != nil, shown == .home else { return }
            model.cameraTarget = parked.coordinate
            next()
        }
    }

    @ViewBuilder private func card(_ card: WelcomeCard) -> some View {
        switch card {
        case .location:
            WelcomeCardView(icon: "location.fill", title: "See the parking around you",
                            text: "CanPark opens the map where you are and finds the closest spaces. It only looks while you’re using the app.") {} buttons: {
                if location.state != .notDetermined {     // answered already, here or before
                    if location.state == .denied { SettingsButton() }
                    Button("Next", action: next).buttonStyle(.main)
                } else {
                    // One button: iOS asks the question, with its own way to say no.
                    Button("Continue") { location.locate { model.cameraTarget = $0 } }.buttonStyle(.main)
                }
            }
        case .home:
            if parked.home != nil {
                WelcomeCardView(icon: "house.fill", title: "Home is saved", text: "CanPark won’t ask you to move your car from there.") {} buttons: {
                    Button("Next", action: next).buttonStyle(.main)
                }
            } else {
                WelcomeCardView(icon: "house.fill", title: "Are you at home with your car?",
                                text: "If you have a permit or your own space there, CanPark will never ask you to move it. Your home is saved only on this iPhone.") {
                    if parked.isSaving { HStack(spacing: 10) { ProgressView(); Text("Finding your spot…") }.font(.headline) }
                    else if let error = parked.error {
                        Label(error, systemImage: "exclamationmark.triangle.fill").font(.callout)
                        if parked.needsSettings { SettingsButton() }
                    }
                } buttons: {
                    Button("Yes, I’m at home") { Task { await parked.parkHere(atHome: true) } }.buttonStyle(.main).disabled(parked.isSaving)
                    Button("No") { parked.stopLooking(); next() }.buttonStyle(.quiet)
                }
            }
        case .parked:
            WelcomeCardView(icon: "parkingsign.circle.fill", title: "Save where you park", text: "Tap “I parked here” when you leave your car, and you’ll find it on the map.") {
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
                            text: "Tap “Find parking near me”, or search for where you’re going. The map’s colours show what applies right now.") {
                ParkingKey(model: model)
                Text("Always check the sign on the street. It’s the one that counts.").font(.footnote).foregroundStyle(.secondary)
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
    private func close() { parked.stopLooking(); pages.close() }
}

/// A picture, a title and a line or two, with the buttons always in reach below.
private struct WelcomeCardView<More: View, Buttons: View>: View {
    let icon: String
    let title: String
    let text: String
    @ViewBuilder let more: More
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(spacing: Space.item) {
            ScrollView {
                VStack(spacing: Space.item + 4) {
                    Image(systemName: icon).font(.largeTitle.weight(.semibold)).foregroundStyle(Color(UIColor.themed(0x1d4ed8, 0x60a5fa)))
                        .frame(width: 92, height: 92).background(Color(.tertiarySystemFill), in: Circle())
                        .padding(.bottom, Space.item).accessibilityHidden(true)
                    Text(title).font(.title.bold()).accessibilityAddTraits(.isHeader)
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
}

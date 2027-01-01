import CoreLocation
import SwiftUI

/// The sheet with nothing picked: search, the permit or the parked car if there's something to say, what parking is like
/// around here, and the driver's other questions, all within half height; then the settings further up. One page, one scroll, so pulling it up is simply
/// seeing more of it, like Maps.
struct HomePage: View {
    let model: AppModel
    let today: TodayModel
    let navigator: Navigator
    let fuel: FuelModel
    let parked: ParkedModel
    let nearby: NearbyModel
    let mine: MyCarModel
    let location: LocationPermission
    @Bindable var search: SearchModel
    let pages: SheetPages
    @Binding var height: PresentationDetent
    /// How tall everything that's always shown is.
    @Binding var homePoints: Double
    let findParking: () -> Void
    let reset: () async -> Bool
    @State private var sheetPoints = 0.0
    @AppStorage(HomeSetup.hiddenKey) private var hidesSetup = false
    @AppStorage(HomeSetup.noPermitKey) private var hasNoPermit = false
    @State private var headerPoints = 0.0
    @State private var contentPoints = 0.0
    @State private var confirmsReset = false
    @State private var couldntReset = false
    @State private var heightBeforeSearch = SheetHeight.half
    /// Set by tapping the field. It outlasts the keyboard, so scrolling the recent places doesn't close them.
    @State private var isSearchOpen = false
    @FocusState private var isSearchFocused: Bool
    @AppStorage(Appearance.key) private var appearance = Appearance.automatic
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        SheetScroll {
            if showsSearch {
                results
            } else {
                if fuel.isOn { fuelMode } else { parkingMode }
                // At half height these would only peek out, cut off.
                if more > 0 {
                    VStack(alignment: .leading, spacing: Space.section) { appearancePicker; aboutRows; resetButton }
                        .opacity(more).allowsHitTesting(more > 0.5)
                }
            }
        } header: {
            searchField.padding(.horizontal, Space.edge).padding(.top, 22).padding(.bottom, Space.item)
                .onGeometryChange(for: Double.self) { $0.size.height } action: { headerPoints = $0; fit() }
        }
        .onGeometryChange(for: Double.self) { $0.size.height } action: { sheetPoints = $0 }
        .scrollDismissesKeyboard(.immediately)
        .onChange(of: isSearchFocused) { _, focused in
            guard focused else { return }
            isSearchOpen = true
            if height != .large { heightBeforeSearch = height; height = .large }
        }
        // Pulled down to look at the map: what's typed stays, with its results.
        .onChange(of: height) { _, new in if new != .large { isSearchFocused = false; isSearchOpen = false } }
        #if DEBUG
        .task { if let text = PreviewFixtures.searchText { isSearchFocused = true; try? await Task.sleep(for: .seconds(1)); search.query = text } }
        #endif
    }

    // MARK: Search

    private var showsSearch: Bool { isSearchOpen || !search.query.isEmpty }

    private var searchField: some View {
        HStack(spacing: Space.item) {
            field
            if showsSearch {
                Button {
                    endSearch()
                    if height == .large { height = heightBeforeSearch }
                } label: { Text("Cancel").tapTarget() }
                .tint(Color.action)
            } else if location.state != .authorized {
                // With no location the map can't open where they are, so this is the one thing to do first.
                Button {
                    if location.state == .denied { location.needsSettings = true } else { location.locate { model.cameraTarget = $0 } }
                } label: { Label("Near me", systemImage: "location.fill") }
                .buttonStyle(.main).environment(\.isBesideAnother, true).fixedSize()
                .accessibilityHint("Shows the parking around you")
            }
        }
    }

    private var field: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Search", text: $search.query)
                .accessibilityLabel("Search for a street, place or postcode")
                .focused($isSearchFocused)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if search.isSearching { ProgressView().controlSize(.small).accessibilityLabel("Searching") }
            if !search.query.isEmpty {
                Button { search.query = ""; isSearchOpen = true; isSearchFocused = true } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).tapTarget()
                }
                .buttonStyle(.plain).padding(.trailing, -14).accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 14).frame(minHeight: 44)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    @ViewBuilder private var results: some View {
        if search.query.allSatisfy(\.isWhitespace) {
            beforeTyping
        } else {
            if let error = search.error {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(.subheadline).frame(minHeight: 44, alignment: .leading)
            }
            if !search.suggestions.isEmpty {
                RowGroup {
                    ForEach(search.suggestions) { s in placeRow(s.title, s.subtitle, isBusy: s.id == search.choosingID) { choose(s) } }
                }
            } else if search.error == nil {
                Text(search.isSearching ? "Searching…" : "No results for “\(search.query)”")
                    .font(.subheadline).foregroundStyle(.secondary).frame(minHeight: 44, alignment: .leading)
            }
        }
    }

    @ViewBuilder private var beforeTyping: some View {
        RowGroup {
            Button { endSearch(); height = SheetHeight.half; findParking() } label: {
                Label("Parking near me", systemImage: "location.fill").fillsRow()
            }
        }
        .buttonStyle(.plain)
        if search.recents.isEmpty {
            Text("Or find somewhere, then see the parking there.").font(.subheadline).foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Recent").font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { search.clearRecents() } label: { Text("Clear").tapTarget() }
                        .font(.subheadline).tint(Color.action).accessibilityLabel("Clear recent places")
                }
                RowGroup {
                    ForEach(search.recents) { place in
                        placeRow(place.title, place.subtitle) {
                            let result = search.choose(place)
                            Task { await show(result) }
                        }
                    }
                }
            }
        }
    }

    private func placeRow(_ title: String, _ subtitle: String?, isBusy: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Space.item) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    if let subtitle { Text(subtitle).font(.footnote).foregroundStyle(.secondary) }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if isBusy { ProgressView().controlSize(.small) }
            }
            .fillsRow()
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows this place")
    }

    private func choose(_ suggestion: SearchSuggestion) {
        Task {
            // Something else may have been picked on the map while it was looked up.
            guard let result = await search.choose(suggestion), pages.page == .home else { return }
            await show(result)
        }
    }

    private func show(_ result: SearchResult) async {
        endSearch()
        height = SheetHeight.half
        await navigator.pick(result.coordinate, title: result.title)
        model.cameraTarget = result.coordinate
    }

    private func endSearch() {
        isSearchFocused = false
        isSearchOpen = false
        search.clear()
    }

    // MARK: Parking and fuel

    @ViewBuilder private var parkingMode: some View {
        VStack(alignment: .leading, spacing: Space.item) {
            permitLine
            CarLine(parked: parked, pages: pages)
            whereAndWhen
            // With a clock running on the car, that's the first thing to know.
            let isTimed = CarCard.isNeeded(parked)
            if isTimed { CarCard(parked: parked, pages: pages) } else { parkingTile }
            TodayTiles(today: today, model: model, fuel: fuel, mine: mine) { pages.open(.mycar) }
        }
        .onGeometryChange(for: Double.self) { $0.size.height } action: { contentPoints = $0; fit() }
        if CarCard.isNeeded(parked), more > 0 { parkingTile.opacity(more) }
    }

    private var parkingTile: some View {
        ParkingTile(today: today, model: model, isQuiet: isAtHome, parkTitle: isNearMe ? "Park near me" : "Park near here", park: park)
    }

    @ViewBuilder private var permitLine: some View {
        let asks = parked.home == nil && parked.car == nil && !hidesSetup
        if let words = PermitWords(mine.car, isAtHome: isAtHome, hasNoPermit: hasNoPermit, now: mine.now) ?? (asks ? .setup : nil) {
            SlimLine(icon: words.isAtHome || words == .setup ? "house.fill" : "person.text.rectangle.fill", title: words.title, detail: words.detail, isUrgent: words.isUrgent) { pages.open(.permit) }
                .accessibilityHint("Opens your home and parking permit")
        }
    }

    /// The car is there, or there's no word of it being anywhere else and the phone is.
    private var isAtHome: Bool {
        if let car = parked.car { return car.isSettledAtHome }
        return location.foundAt != nil && parked.home?.isNear(location.lastKnown) == true
    }

    /// The sheet's middle height is as tall as all this, so the map has the rest.
    private func fit() {
        guard !showsSearch, !fuel.isOn, contentPoints > 0, headerPoints > 0 else { return }
        homePoints = headerPoints + contentPoints + 8
    }
    /// How much of what's further down shows. At the middle height it would only peek out, cut off.
    private var more: Double { SheetFade.opacity(at: sheetPoints, peek: SheetHeight.homePoints(homePoints) + 40) }

    /// What the answer is about, and the way back from a time that was picked.
    private var whereAndWhen: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            Text(today.area == .tooWide ? "London" : today.place ?? "Around here").font(.title3.bold())
                .lineLimit(typeSize.isAccessibilitySize ? 2 : 1).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
            let when = ClockText.moment(model.moment) + (today.isBankHoliday ? ", bank holiday" : "")
            if model.isNow {
                Text(when).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Button { withAnimation(.snappy) { today.backToNow() } } label: {
                    HStack(spacing: 6) { Text(when); Image(systemName: "xmark").font(.caption2.bold()) }
                        .font(.subheadline.weight(.semibold)).padding(.horizontal, 12).frame(minHeight: 32)
                        .background(Color(.tertiarySystemFill), in: Capsule())
                        .contentShape(Rectangle().inset(by: -6))
                }
                .buttonStyle(.plain).padding(.vertical, -4)
                .accessibilityLabel("Showing \(when). Back to now")
            }
        }
    }

    /// The answer is about where the phone is, so the list can be too.
    private var isNearMe: Bool {
        guard model.isNow, let here = location.lastKnown, let centre = today.centre else { return false }
        return CLLocation(latitude: here.latitude, longitude: here.longitude).distance(from: CLLocation(latitude: centre.latitude, longitude: centre.longitude)) < 800
    }
    private func park() {
        if !isNearMe, let centre = today.centre { pages.openNearby(nearby, around: centre, title: today.place ?? "the map") } else { findParking() }
    }

    /// The way back comes first, where Find parking was.
    @ViewBuilder private var fuelMode: some View {
        if CarCard.isNeeded(parked) { CarCard(parked: parked, pages: pages) }
        BackToParking(model: model, fuel: fuel)
        FuelHome(fuel: fuel, pages: pages)
    }

    // MARK: Settings

    private var appearancePicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Light or dark").font(.headline)
            Picker("Light or dark", selection: $appearance) {
                ForEach(Appearance.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            Text("Automatic follows your iPhone’s setting.").font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var aboutRows: some View {
        RowGroup {
            Button { pages.open(.permit) } label: { Label("Where I park at home", systemImage: "house").fillsRow() }
            Button { pages.open(.welcome) } label: { Label("How CanPark works", systemImage: "questionmark.circle").fillsRow() }
            Button { pages.open(.about) } label: { Label("Made for iPhone: Siri and widgets", systemImage: "iphone").fillsRow() }
            Button { pages.open(.sources) } label: { Label("Where the data comes from", systemImage: "info.circle").fillsRow() }
        }
        .buttonStyle(.plain)
    }

    private var resetButton: some View {
        RowGroup {
            Button(role: .destructive) { confirmsReset = true } label: { Label("Reset CanPark", systemImage: "arrow.counterclockwise").foregroundStyle(Color.urgent).fillsRow() }
                .buttonStyle(.plain).accessibilityHint("Asks first, then clears everything and starts again")
        }
        .confirmationDialog("Clear everything and start again?", isPresented: $confirmsReset, titleVisibility: .visible) {
            Button("Reset CanPark", role: .destructive) { Task { couldntReset = !(await reset()) } }
        } message: { Text("This removes your car, permit, home, parked spot, reminders, recent places and settings from this iPhone. It can’t be undone.") }
        .alert("Couldn’t clear everything", isPresented: $couldntReset) { Button("OK") {} } message: { Text("Try again in a moment.") }
    }
}

/// One thin row that says one thing, and opens the rest.
struct SlimLine: View {
    let icon: String
    let title: String
    let detail: String
    var isUrgent = false
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let words = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 6))
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.subheadline.weight(.semibold)).accessibilityHidden(true)
                words {
                    Text(title).fontWeight(.semibold)
                    Text(detail).foregroundStyle(isUrgent ? Color.urgent : .secondary).fontWeight(isUrgent ? .semibold : .regular)
                }
                .lineLimit(typeSize.isAccessibilitySize ? 2 : 1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .font(.subheadline).padding(.horizontal, 14).frame(minHeight: 44)
            .background(Color.card, in: RoundedRectangle(cornerRadius: Space.radius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

/// The way to the list of places to park now, worded the same wherever it's offered.
struct FindParkingButton: View {
    let action: () -> Void
    var body: some View { Button(action: action) { Label("Find parking near me", systemImage: "parkingsign") } }
}

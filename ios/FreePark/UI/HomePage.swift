import CoreLocation
import SwiftUI

/// The sheet with nothing picked: search, the parked car if there is one, what parking is like around here, and the
/// driver's other questions, all within half height; then the map's own settings further down. One page, one scroll, so pulling it up is simply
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
    let findParking: () -> Void
    @State private var heightBeforeSearch = SheetHeight.half
    /// Set by tapping the field. It outlasts the keyboard, so scrolling the recent places doesn't close them.
    @State private var isSearchOpen = false
    @State private var prefs = LayerPreferences()
    @FocusState private var isSearchFocused: Bool
    @AppStorage(Appearance.key) private var appearance = Appearance.automatic
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        SheetScroll {
            if showsSearch {
                results
            } else {
                CarCard(parked: parked, pages: pages)
                if fuel.isOn { fuelMode } else { parkingMode }
                mapSettings
                appearancePicker
                aboutRows
            }
        } header: {
            searchField.padding(.horizontal, Space.edge).padding(.top, 22).padding(.bottom, Space.item)
        }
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
            TextField("Where are you going?", text: $search.query)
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
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: Space.radius, style: .continuous))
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

    private var parkingMode: some View {
        VStack(alignment: .leading, spacing: Space.item) {
            whereAndWhen
            ParkingTile(today: today, model: model, isQuiet: parked.car?.isSettledAtHome == true, parkTitle: isNearMe ? "Park near me" : "Park near here", park: park)
            TodayTiles(today: today, model: model, fuel: fuel, mine: mine) { pages.open(.mycar) }
        }
    }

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
        BackToParking(model: model, fuel: fuel)
        FuelHome(fuel: fuel, pages: pages)
    }

    // MARK: Map settings

    private var mapSettings: some View {
        RowGroup(title: "On the map") {
            Toggle(isOn: parkingBinding) { Label("Parking", systemImage: "parkingsign") }
            Toggle(isOn: congestionBinding) { Label("Congestion Charge zone", systemImage: "c.circle") }
            Toggle(isOn: ulezBinding) { Label("ULEZ", systemImage: "leaf") }
        }
        .tint(Color(UIColor.signBlue))
    }

    private var parkingBinding: Binding<Bool> {
        Binding(get: { model.showsParking }, set: { newValue in
            model.showsParking = newValue
            prefs.showsParking = newValue
            if newValue { Task { await model.reloadStreets() } }
        })
    }

    private var congestionBinding: Binding<Bool> {
        Binding(get: { model.showsCongestion }, set: { newValue in
            model.showsCongestion = newValue
            prefs.showsCongestion = newValue
        })
    }

    private var ulezBinding: Binding<Bool> {
        Binding(get: { model.showsULEZ }, set: { newValue in
            model.showsULEZ = newValue
            prefs.showsULEZ = newValue
        })
    }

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
            Button { pages.open(.welcome) } label: { Label("How CanPark works", systemImage: "questionmark.circle").fillsRow() }
            Button { pages.open(.about) } label: { Label("Made for iPhone: Siri and widgets", systemImage: "iphone").fillsRow() }
            Button { pages.open(.sources) } label: { Label("Where the data comes from", systemImage: "info.circle").fillsRow() }
            if parked.home != nil {
                Button { Task { await parked.forgetHome() } } label: { Label("Forget where home is", systemImage: "house").fillsRow() }
            }
        }
        .buttonStyle(.plain)
    }
}

/// The way to the list of places to park now, worded the same wherever it's offered.
struct FindParkingButton: View {
    let action: () -> Void
    var body: some View { Button(action: action) { Label("Find parking near me", systemImage: "parkingsign") } }
}

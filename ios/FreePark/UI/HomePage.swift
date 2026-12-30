import SwiftUI

/// The sheet with nothing picked: search, the parked car if there is one, finding parking, and what the colours mean,
/// all within half height; then the map's own settings further down. One page, one scroll, so pulling it up is simply
/// seeing more of it, like Maps.
struct HomePage: View {
    let model: AppModel
    let navigator: Navigator
    let fuel: FuelModel
    let parked: ParkedModel
    let mine: MyCarModel
    @Bindable var search: SearchModel
    let pages: SheetPages
    @Binding var height: PresentationDetent
    let findParking: () -> Void
    @State private var heightBeforeSearch = SheetHeight.half
    /// Set by tapping the field. It outlasts the keyboard, so scrolling the recent places doesn't close them.
    @State private var isSearchOpen = false
    @State private var showsMomentPicker = false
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
                Button("Cancel") {
                    endSearch()
                    if height == .large { height = heightBeforeSearch }
                }
                .frame(minHeight: 44)
            } else {
                MyCarButton(mine: mine) { pages.open(.mycar) }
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
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("Clear search")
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
                Label("Parking near me", systemImage: "location.fill").frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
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
                    Button("Clear") { search.clearRecents() }.font(.subheadline).frame(minHeight: 44).accessibilityLabel("Clear recent places")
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
            .contentShape(Rectangle())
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
        // Parked at home, a space nearby isn’t what they came for.
        FindParkingButton(action: findParking).buttonStyle(ActionStyle(role: parked.car?.isSettledAtHome == true ? .quiet : .main))
        parkingMoment
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            if parked.car == nil { ParkHereButton(parked: parked, pages: pages) }
            ModeSwitch(model: model, fuel: fuel)
        }
    }

    /// The way back comes first, where Find parking was.
    @ViewBuilder private var fuelMode: some View {
        ModeSwitch(model: model, fuel: fuel)
        FuelHome(fuel: fuel, pages: pages)
        if parked.car == nil { ParkHereButton(parked: parked, pages: pages) }
    }

    private var parkingMoment: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        return VStack(alignment: .leading, spacing: 10) {
            layout {
                VStack(alignment: .leading, spacing: 0) {
                    Text(model.isNow ? "Colours for now" : "Colours for \(ClockText.moment(model.moment))").font(.headline)
                    Text(momentDetail).font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                HStack(spacing: 8) {
                    if !model.isNow {
                        Button("Now") { model.useNow(); showsMomentPicker = false }
                            .buttonStyle(.quiet).fixedSize()
                            .accessibilityLabel("Back to now")
                    }
                    Button(showsMomentPicker ? "Done" : "Change") { showsMomentPicker.toggle() }
                        .buttonStyle(.quiet).fixedSize()
                        .accessibilityLabel(showsMomentPicker ? "Done" : "Change the day or time")
                }
            }
            if showsMomentPicker { ParkingMomentControls(model: model) }
            if model.showsParking { ParkingKey(model: model) }
        }
    }

    private var momentDetail: String {
        (model.isNow ? ClockText.moment(model.moment) : "The time you picked") + (model.isZoomedOut ? ", zoom in for streets" : "")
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
            Button { pages.open(.welcome) } label: {
                Label("How CanPark works", systemImage: "questionmark.circle").frame(maxWidth: .infinity, alignment: .leading)
            }
            Button { pages.open(.about) } label: {
                Label("Made for iPhone: Siri, widgets, Lock Screen", systemImage: "iphone").frame(maxWidth: .infinity, alignment: .leading)
            }
            Button { pages.open(.sources) } label: {
                Label("Where the data comes from", systemImage: "info.circle").frame(maxWidth: .infinity, alignment: .leading)
            }
            if parked.home != nil {
                Button { Task { await parked.forgetHome() } } label: {
                    Label("Forget where home is", systemImage: "house").frame(maxWidth: .infinity, alignment: .leading)
                }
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

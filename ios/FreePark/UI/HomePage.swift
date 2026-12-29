import SwiftUI

/// The sheet with nothing picked: search at the top, then the parked car and the current mode,
/// then the map's own settings further down. One page, one scroll, so pulling it up is simply
/// seeing more of it, like Maps.
struct HomePage: View {
    let model: AppModel
    let navigator: Navigator
    let fuel: FuelModel
    let parked: ParkedModel
    let mine: MyCarModel
    let pages: SheetPages
    @Binding var height: PresentationDetent
    let findParking: () -> Void
    @State private var heightBeforeSearch = SheetHeight.half
    @State private var search = SearchModel(search: MapKitLocationSearch())
    @State private var showsMomentPicker = false
    @State private var prefs = LayerPreferences()
    @FocusState private var isSearchFocused: Bool
    @AppStorage(Appearance.key) private var appearance = Appearance.automatic

    var body: some View {
        SheetScroll {
            if isSearchFocused || !search.query.isEmpty {
                results
            } else {
                ModeSwitch(model: model, fuel: fuel, mine: mine)
                switch fuel.mode {
                case .parking:
                    FindParkingButton(action: findParking).buttonStyle(.main)
                    CarRow(parked: parked, pages: pages)
                    parkingMoment
                case .fuel:
                    CarRow(parked: parked, pages: pages)
                    FuelHome(fuel: fuel, pages: pages)
                case .car:
                    CarHome(mine: mine, height: $height)
                    CarRow(parked: parked, pages: pages)
                }
                mapSettings
                appearancePicker
                aboutRows
            }
        } header: {
            searchField.padding(.horizontal, Space.edge).padding(.top, 22).padding(.bottom, Space.item)
        }
        .scrollDismissesKeyboard(.immediately)
        .onChange(of: isSearchFocused) { _, focused in if focused, height != .large { heightBeforeSearch = height; height = .large } }
        .onChange(of: height) { _, new in if new != .large { endSearch() } }
        #if DEBUG
        .task { if let text = PreviewFixtures.searchText { isSearchFocused = true; try? await Task.sleep(for: .seconds(1)); search.query = text } }
        #endif
    }

    // MARK: Search

    private var searchField: some View {
        HStack(spacing: Space.item) {
            field
            if isSearchFocused || !search.query.isEmpty {
                Button("Cancel") { endSearch(); height = heightBeforeSearch }.frame(minHeight: 44)
            }
        }
    }

    private var field: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Search a street, place or postcode", text: $search.query)
                .focused($isSearchFocused)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !search.query.isEmpty {
                Button { search.query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain).accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 14).frame(minHeight: 44)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: Space.radius, style: .continuous))
    }

    @ViewBuilder private var results: some View {
        if search.isSearching {
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Searching…") }
                .font(.subheadline).foregroundStyle(.secondary).frame(minHeight: 44, alignment: .leading)
        } else if let error = search.error {
            Label(error, systemImage: "exclamationmark.triangle.fill").font(.subheadline).frame(minHeight: 44, alignment: .leading)
        } else if search.suggestions.isEmpty {
            Text(search.query.isEmpty ? "Find somewhere, then see the parking there." : "No results for “\(search.query)”").font(.subheadline).foregroundStyle(.secondary).frame(minHeight: 44, alignment: .leading)
        } else {
            RowGroup { ForEach(search.suggestions) { resultRow($0) } }
        }
    }

    private func resultRow(_ suggestion: SearchSuggestion) -> some View {
        Button { choose(suggestion) } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(suggestion.title)
                if let subtitle = suggestion.subtitle { Text(subtitle).font(.footnote).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows this place")
    }

    private func choose(_ suggestion: SearchSuggestion) {
        Task {
            guard let result = await search.choose(suggestion) else { return }
            endSearch()
            height = SheetHeight.half
            await navigator.pick(result.coordinate, title: result.title)
            model.cameraTarget = result.coordinate
        }
    }

    private func endSearch() {
        isSearchFocused = false
        search.clear()
    }

    // MARK: Parking mode

    private var parkingMoment: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button { showsMomentPicker.toggle() } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "clock.fill").font(.title3).foregroundStyle(.secondary).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(model.isNow ? "Parking now" : "Parking at a set time").font(.headline)
                            Text(ClockText.moment(model.moment) + (model.isZoomedOut ? ", zoom in for streets" : ""))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: showsMomentPicker ? "chevron.up" : "chevron.down")
                            .font(.footnote.bold()).foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Change the day or time")
                if !model.isNow {
                    Button("Now") { model.useNow(); showsMomentPicker = false }
                        .buttonStyle(.quiet).fixedSize()
                        .accessibilityLabel("Back to now")
                }
            }
            if showsMomentPicker { ParkingMomentControls(model: model) }
            if model.showsParking { key }
        }
    }

    private var key: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { keyItems }
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],
                      alignment: .leading, spacing: 6) { keyItems }
        }
        .font(.footnote.weight(.medium))
    }

    @ViewBuilder private var keyItems: some View {
        ForEach(keyStatuses, id: \.self) { status in
            HStack(spacing: 5) { StatusDot(status: status); Text(status.plainName).lineLimit(1).fixedSize() }
                .accessibilityElement(children: .combine)
        }
    }

    private var keyStatuses: [ParkingStatus] {
        model.bays.isEmpty ? [.ctrl, .free, .permit, .unknown, .tfl] : [.ctrl, .free, .permit, .unknown, .tfl, .reserved]
    }

    // MARK: Map settings

    private var mapSettings: some View {
        RowGroup(title: "On the map") {
            Toggle(isOn: parkingBinding) { Label("Parking", systemImage: "parkingsign") }
            Toggle(isOn: congestionBinding) { Label("Congestion Charge zone", systemImage: "c.circle") }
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
            Button { pages.open(.about) } label: {
                Label("Made for iPhone: Siri, widgets, Lock Screen", systemImage: "iphone").frame(maxWidth: .infinity, alignment: .leading)
            }
            Button { pages.open(.sources) } label: {
                Label("Where the data comes from", systemImage: "info.circle").frame(maxWidth: .infinity, alignment: .leading)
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

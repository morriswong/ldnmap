import CoreLocation
import SwiftUI

/// Where the driver parks at home and the permit they have there. New, it asks one thing at a time; after that it's the
/// page those are changed on.
struct PermitPage: View {
    let mine: MyCarModel
    let model: AppModel
    let parked: ParkedModel
    let location: LocationPermission
    let pages: SheetPages
    /// Its own search, which keeps nothing: an address typed here isn't a place they're going.
    @State private var search = SearchModel(search: MapKitLocationSearch(), store: nil)
    @State private var isChangingHome = false
    @State private var isSettingUp = false
    /// Picked, but with no zone in it chosen yet.
    @State private var council: String?
    @State private var isAddingDate = false
    @State private var confirmsRemoval = false
    @AppStorage(HomeSetup.hiddenKey) private var isHidden = false
    @AppStorage(HomeSetup.noPermitKey) private var hasNoPermit = false

    private var zone: PermitZone? { mine.car.permitZone }
    private var date: Date? { mine.car.date(.permit) }

    private enum Step { case home, permit, done }
    private var step: Step {
        // Who has a permit and said they don't park at home isn't asked again.
        if isChangingHome || (parked.home == nil && (zone == nil || !isHidden)) { return .home }
        return zone == nil && !hasNoPermit ? .permit : .done
    }

    var body: some View {
        SheetPage(title: title, subtitle: subtitle, close: pages.close) {
            if let error = parked.error ?? mine.error {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(.callout)
                if parked.needsSettings { SettingsButton() }
            }
            switch step {
            case .home: askHome
            case .permit: askPermit
            case .done: settings
            }
        }
        .animation(.snappy, value: step)
        .onAppear { isSettingUp = step != .done }
        .onDisappear(perform: mine.forgetRenewal)
    }

    private var title: String {
        switch step { case .home: "Where do you park at home?"; case .permit: "Do you have a permit there?"; case .done: "Parking at home" }
    }
    private var subtitle: String? {
        switch step {
        case .home: nil
        case .permit: homeName
        case .done: zone.map { "Permit zone \($0.onSigns), \(name($0.borough))" } ?? homeName
        }
    }

    // MARK: 1. Home

    @ViewBuilder private var askHome: some View {
        Button { Task { if await parked.setHomeHere() { homeIsSet() } } } label: {
            if parked.isFindingHome { ProgressView() } else { Label("I’m there now", systemImage: "location.fill") }
        }
        .buttonStyle(.main).disabled(parked.isFindingHome)
        VStack(alignment: .leading, spacing: Space.item) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("Or type the address", text: $search.query).autocorrectionDisabled().textInputAutocapitalization(.words).submitLabel(.search)
                if search.isSearching { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, 14).frame(minHeight: 50)
            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            if let error = search.error { Label(error, systemImage: "exclamationmark.triangle.fill").font(.subheadline) }
            if !search.suggestions.isEmpty {
                RowGroup {
                    ForEach(search.suggestions) { found in
                        Button { Task { if let place = await search.choose(found), await parked.setHome(at: place.coordinate) { homeIsSet() } } } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(found.title)
                                if let more = found.subtitle { Text(more).font(.footnote).foregroundStyle(.secondary) }
                            }
                            .fillsRow()
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        Text("Then CanPark knows when you’re home. It stays on this iPhone.").font(.footnote).foregroundStyle(.secondary)
        if isChangingHome { Button("Cancel") { isChangingHome = false; search.clear() }.buttonStyle(.quiet) }
        else { Button("I don’t park at home") { isHidden = true; pages.close() }.buttonStyle(.quiet) }
    }

    private func homeIsSet() {
        isChangingHome = false; isHidden = false
        search.clear()
        if let home = parked.home { model.cameraTarget = home.coordinate }
    }

    // MARK: 2. Permit

    @ViewBuilder private var askPermit: some View {
        if let near = suggestion {
            Button("Yes, zone \(near.onSigns)") { Task { await mine.set(permit: near) } }.buttonStyle(.main)
                .accessibilityHint(name(near.borough))
        }
        RowGroup(title: suggestion == nil ? nil : "Or another zone") { councilRow; if shownCouncil != nil { zoneRow } }
        Button("No permit") { hasNoPermit = true; pages.close() }.buttonStyle(.quiet)
    }

    // MARK: After that

    @ViewBuilder private var settings: some View {
        VStack(alignment: .leading, spacing: 8) {
            RowGroup {
                row("Home") {
                    Button(homeName ?? "Add") { isChangingHome = true }.accessibilityLabel(homeName.map { "Change home, now \($0)" } ?? "Add home")
                }
                councilRow
                if shownCouncil != nil { zoneRow }
                if zone != nil || date != nil { dateRow }
            }
            if zone != nil {
                Text("Your zone is green on the map. We’ll remind you 30 days, 7 days and a day before your permit runs out.")
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 14)
            }
        }
        if isSettingUp { Button("Done", action: pages.close).buttonStyle(.main) }
        else if mine.car.canRenew(.permit, now: mine.now) { Button("I’ve renewed it") { Task { await mine.renew(.permit) } }.buttonStyle(.main) }
        if mine.alertsDenied, date != nil {
            Label("Notifications are off for CanPark, so you won’t be reminded.", systemImage: "bell.slash.fill").font(.footnote)
            SettingsButton()
        }
        if let car = parked.car, !isSettingUp {
            RowGroup {
                Button { pages.open(.car) } label: {
                    HStack { Label(car.isSettledAtHome ? "Your car is at home" : "Your car is parked", systemImage: "car.fill"); Spacer(); Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.secondary) }.fillsRow()
                }
            }
            .buttonStyle(.plain)
        }
        ActionPair {
            if zone != nil { Button { showZone() } label: { Label("Show my zone", systemImage: "map") } }
            Button("Remove") { confirmsRemoval = true }
                .confirmationDialog("Remove your home and permit?", isPresented: $confirmsRemoval, titleVisibility: .visible) {
                    Button("Remove", role: .destructive) {
                        Task { council = nil; isAddingDate = false; hasNoPermit = false; await mine.removePermit(); await parked.forgetHome(); pages.close() }
                    }
                } message: { Text("This clears where home is, and your permit’s zone, date and reminders.") }
        }
        .buttonStyle(.quiet)
        if zone != nil {
            Text("Some bays in your zone are pay only, or for other permits. Always check the sign.").font(.footnote).foregroundStyle(.secondary)
        }
    }

    // MARK: Rows

    private var shownCouncil: String? { council ?? zone?.borough ?? (step == .permit ? suggestion?.borough : nil) }

    private var councilRow: some View {
        row("Council") {
            Picker("Council", selection: Binding(get: { shownCouncil ?? "" }, set: { new in
                guard new != shownCouncil else { return }
                council = new
                if zone != nil { Task { await mine.set(permit: nil) } }     // a zone is only ever one council's
            })) {
                if shownCouncil == nil { Text("Choose").tag("") }
                ForEach(councils, id: \.self) { Text(name($0)).tag($0) }
            }
            .fixedSize()     // or a long name takes two lines, over the edge of its row
        }
    }

    private var zoneRow: some View {
        row("Zone") {
            Picker("Zone", selection: Binding(get: { zone?.onSigns ?? "" }, set: { sign in
                guard let new = zones.first(where: { $0.onSigns == sign }) else { return }
                hasNoPermit = false
                Task { await mine.set(permit: new) }
            })) {
                if zone == nil { Text("Choose").tag("") }
                ForEach(zones, id: \.onSigns) { Text($0.onSigns).tag($0.onSigns) }
            }
        }
    }

    @ViewBuilder private var dateRow: some View {
        row("Permit runs out") {
            if date != nil {
                DatePicker("Permit runs out", selection: day, displayedComponents: .date).labelsHidden().environment(\.timeZone, ParkedText.london.timeZone)
            } else {
                Button(isAddingDate ? "Cancel" : "Add") { isAddingDate.toggle() }.accessibilityLabel(isAddingDate ? "Cancel" : "Add the day it runs out")
            }
        }
        // The calendar itself: a date shown in the row would look saved before it was picked.
        if date == nil, isAddingDate {
            DatePicker("Permit runs out", selection: day, in: mine.now..., displayedComponents: .date).datePickerStyle(.graphical)
                .environment(\.timeZone, ParkedText.london.timeZone)
        }
    }

    private var day: Binding<Date> {
        Binding(get: { date ?? mine.now }, set: { new in isAddingDate = false; Task { await mine.set(.permit, to: new) } })
    }

    private func row<Control: View>(_ title: String, @ViewBuilder control: () -> Control) -> some View {
        HStack { Text(title); Spacer(minLength: Space.item); control().tint(Color.action) }.pickerStyle(.menu)
    }

    // MARK: Zones

    private func name(_ borough: String) -> String { model.rules.councilName(borough) ?? borough }
    private var homeName: String? { parked.home.map { PlaceNames.near($0.coordinate) ?? "On the map" } }
    private var councils: [String] { Set(model.zones.compactMap { PermitZone($0)?.borough }).sorted { name($0) < name($1) } }
    /// Once each: a zone in parts is one permit.
    private var zones: [PermitZone] {
        var seen: Set<String> = []
        return model.zones.compactMap { PermitZone($0) }.filter { $0.borough == shownCouncil && seen.insert($0.onSigns).inserted }
            .sorted { $0.onSigns.localizedStandardCompare($1.onSigns) == .orderedAscending }
    }

    /// Most permits are for the zone the driver lives in.
    private var suggestion: PermitZone? {
        guard let c = parked.home?.coordinate ?? location.lastKnown else { return nil }
        return PermitZone(MapGeometry.zone(containing: c, in: model.zones))
    }

    private func showZone() {
        guard let zone else { return }
        let parts = model.zones.filter { $0.ruleKey.map(zone.covers(rule:)) ?? false }.map(\.box)
        guard let west = parts.map(\.west).min(), let east = parts.map(\.east).max(), let south = parts.map(\.south).min(), let north = parts.map(\.north).max() else { return }
        model.cameraWidth = min((east - west) * 1.2, AppModel.streetSpan * 0.9)
        model.cameraTarget = CLLocationCoordinate2D(latitude: (south + north) / 2, longitude: (west + east) / 2)
        pages.goHome()
    }
}

/// The two answers that mean "don't ask again".
enum HomeSetup {
    static let hiddenKey = "hidesHomeSetup", noPermitKey = "hasNoPermit"
}

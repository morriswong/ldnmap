import CoreLocation
import SwiftUI

/// The app's one screen: the map full-screen behind the details sheet, the layers sheet, the
/// floating buttons, and the banners that keep "not now", loading and error states visible.
struct RootView: View {
    let model: AppModel
    let navigator: Navigator
    let fuel: FuelModel
    let parked: ParkedModel
    @AppStorage(IPhoneFeaturesView.seenKey) private var hasSeenFeatures = false
    @State private var showsFeatures = false
    @State private var location = LocationPermission()
    @State private var showsLayers = false
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(Appearance.key) private var appearance = Appearance.automatic

    var body: some View {
        ZStack {
            ParkingMapView(model: model, navigator: navigator, fuel: fuel, parked: parked).ignoresSafeArea()
            if navigator.isDriving { DrivingView(model: model, navigator: navigator) } else { VStack(alignment: .leading, spacing: 8) {
                // The dock says so too, but a sheet covers it. Hidden in fuel mode: "Parking at a
                // set time" would mislead, and fuel's own dock has nothing to do with the clock.
                if model.selection != nil && !fuel.isOn { NotNowBanner(model: model) }
                if !fuel.isOn { LoadingErrorBanner(model: model) }
                HStack {
                    CongestionSignView(model: model)
                    Spacer()
                }
                Spacer()
            }
            .padding(.horizontal)
            .padding(.top, 8) }
        }
        .overlay(alignment: .bottom) {
            if !navigator.isDriving {
                VStack(alignment: .trailing, spacing: 12) {
                    HStack(alignment: .bottom, spacing: 12) {
                        // In fuel mode only a car already parked is worth the room.
                        if !fuel.isOn || parked.car != nil { ParkedButton(parked: parked) }
                        Spacer(minLength: 0)
                        MapFloatingButtons(model: model, location: location, showsLayers: $showsLayers)
                    }
                    MapDock(model: model, fuel: fuel, showsLayers: $showsLayers)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 4)
            }
        }
        .background(WindowAppearance(appearance: appearance).accessibilityHidden(true))
        .task {
            // The Layers sheet's switches survive a relaunch even if it's never opened again.
            let prefs = LayerPreferences()
            model.showsParking = prefs.showsParking
            model.showsCongestion = prefs.showsCongestion
            await model.start()
        }
        .task {
            await parked.refresh()
            parkIfAsked()
            if !hasSeenFeatures, !parked.showsSheet, !Self.isPreview { hasSeenFeatures = true; showsFeatures = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: .parkHere)) { _ in parkIfAsked() }
        .onOpenURL { url in
            if url == ParkedLink.park, parked.car == nil { ParkHereIntent.isWaiting = true; parkIfAsked() }
            else if url == ParkedLink.car || url == ParkedLink.park { show { parked.showsSheet = true; model.cameraTarget = parked.coordinate } }
        }
        .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { _ in model.tick(); parked.tick() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { model.tick(); Task { await parked.refresh() }; if fuel.isOn { Task { await fuel.refresh() } } } }
        .onChange(of: navigator.phase) { _, phase in UIApplication.shared.isIdleTimerDisabled = phase == .driving }
        // Picking something on the map behind it takes the parked car's sheet away.
        .onChange(of: model.selection) { _, new in if new != nil { parked.closeSheet() } }
        .onChange(of: navigator.showsSheet) { _, on in if on { parked.closeSheet() } }
        // One sheet for all of them: iOS can't show a second while the first is up.
        .sheet(isPresented: Binding(
            get: { showsLayers || showsFeatures || parked.showsSheet || model.selection != nil || navigator.showsSheet || fuel.showsTrends || fuel.selectedID != nil },
            set: { if !$0 { showsLayers = false; showsFeatures = false; parked.closeSheet(); model.selection = nil; navigator.closePlace(); fuel.showsTrends = false; fuel.selectedID = nil } }
        )) {
            if showsFeatures { IPhoneFeaturesView() }
            else if parked.showsSheet { ParkedSheetView(model: model, parked: parked) }
            else if showsLayers { LayersSheetView(model: model) }
            else if navigator.showsSheet { PlaceSheetView(model: model, navigator: navigator) }
            else if fuel.showsTrends { FuelTrendsSheet(fuel: fuel) }
            else if fuel.selectedID != nil { FuelStationSheet(fuel: fuel, navigator: navigator) }
            else { DetailsSheetView(model: model, navigator: navigator, parked: parked) }
        }
        #if DEBUG
        .onAppear { applyPreviewFixture() }
        #endif
    }

    /// Siri, the Action button, a control or a widget said "I've parked". Not in the middle of a drive's directions:
    /// arriving is when it's said, so the drive ends.
    private func parkIfAsked() {
        guard ParkHereIntent.isWaiting else { return }
        ParkHereIntent.isWaiting = false
        show { Task { await parked.parkHere() } }
    }
    private func show(_ act: () -> Void) {
        showsLayers = false; showsFeatures = false; model.selection = nil; fuel.showsTrends = false; fuel.selectedID = nil
        if navigator.isDriving { navigator.end() } else { navigator.closePlace() }
        act()
    }
    private static var isPreview: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.environment["UI_PREVIEW"] != nil
        #else
        return false
        #endif
    }

    #if DEBUG
    /// QA-only: `SIMCTL_CHILD_UI_PREVIEW=street|zone|layers|notnow|loading` on a simulator launch
    /// shows a state that's otherwise only reachable by tapping the (stubbed) map or waiting on a
    /// slow network. Inert unless that env var is set.
    private func applyPreviewFixture() {
        // UI_PREVIEW_LOOK=light,dark: start in the first, change to the second while running.
        if let looks = ProcessInfo.processInfo.environment["UI_PREVIEW_LOOK"]?.split(separator: ",").compactMap({ Appearance(rawValue: String($0)) }), let first = looks.first {
            appearance = first
            if looks.count > 1 { Task { try? await Task.sleep(for: .seconds(8)); appearance = looks[1] } }
        }
        switch ProcessInfo.processInfo.environment["UI_PREVIEW"] {
        case "street":
            model.selection = .street(
                StreetFeature(id: "camden:1", borough: "camden", name: "Royal College Street",
                               zone: "CA-E", ruleKey: "camden:CA-E", isRedRoute: false, roadClass: 4,
                               lines: [], box: GeoBox(west: -0.14, south: 51.53, east: -0.13, north: 51.54)),
                at: CLLocationCoordinate2D(latitude: 51.5399, longitude: -0.1347))
        case "zone":
            model.selection = .zone(
                ZoneFeature(id: 1, borough: "camden", zone: "CA-E", ruleKey: "camden:CA-E",
                            isOutline: false, label: CLLocationCoordinate2D(latitude: 51.5399, longitude: -0.1347),
                            polygons: [], box: GeoBox(west: -0.14, south: 51.53, east: -0.13, north: 51.54)))
        case "live":   // real data: go to UI_PREVIEW_AT ("lat,lng") and pick the nearest street
            let at = (ProcessInfo.processInfo.environment["UI_PREVIEW_AT"] ?? "51.5136,-0.1340").split(separator: ",").compactMap { Double($0) }
            let c = CLLocationCoordinate2D(latitude: at[0], longitude: at[1])
            Task {
                try? await Task.sleep(for: .seconds(1))
                model.cameraTarget = c
                guard let pick = ProcessInfo.processInfo.environment["UI_PREVIEW_PICK"] else { return }
                try? await Task.sleep(for: .seconds(4))
                if pick == "bay" {
                    model.selection = MapGeometry.nearestBay(in: model.bays, near: c, toleranceMapPoints: 2000).map { .bay($0) }
                    return
                }
                if let (s, p) = MapGeometry.nearestStreet(in: model.streets, near: c, toleranceMapPoints: 2000) { model.selection = .street(s, at: p) }
            }
        case "navigate":   // to UI_PREVIEW_AT, as far as UI_PREVIEW_STAGE: place, routes or drive
            let env = ProcessInfo.processInfo.environment
            let at = (env["UI_PREVIEW_AT"] ?? "51.5136,-0.1340").split(separator: ",").compactMap { Double($0) }
            let c = CLLocationCoordinate2D(latitude: at[0], longitude: at[1])
            Task {
                try? await Task.sleep(for: .seconds(1))
                model.cameraTarget = c
                try? await Task.sleep(for: .seconds(4))
                await navigator.pick(c)
                guard env["UI_PREVIEW_STAGE"] != "place" else { return }
                await navigator.findRoutes()
                if env["UI_PREVIEW_STAGE"] == "drive" { navigator.start() }
            }
        case "fuel":   // fuel mode at UI_PREVIEW_AT; UI_PREVIEW_STAGE: station (the cheapest on show) or trends
            let env = ProcessInfo.processInfo.environment
            let at = (env["UI_PREVIEW_AT"] ?? "51.5136,-0.1340").split(separator: ",").compactMap { Double($0) }
            Task {
                try? await Task.sleep(for: .seconds(1))
                if env["UI_PREVIEW_SPAN"] == nil { model.cameraTarget = CLLocationCoordinate2D(latitude: at[0], longitude: at[1]) }
                await fuel.show(.fuel)
                try? await Task.sleep(for: .seconds(2))
                if env["UI_PREVIEW_STAGE"] == "station" { fuel.selectedID = fuel.inView.first?.id }
                if env["UI_PREVIEW_STAGE"] == "trends" { fuel.showsTrends = true }
            }
        case "features": showsFeatures = true
        case "parked":   // needs the simulator's location set and allowed
            Task { try? await Task.sleep(for: .seconds(2)); await parked.parkHere(); model.cameraTarget = parked.coordinate }
        case "unpark": Task { await parked.moved() }
        case "layers":
            showsLayers = true
        case "notnow":
            model.pick(ParkingMoment(day: 5, minutes: 600))
        case "loading":
            let box = GeoBox(west: -0.135, south: 51.538, east: -0.133, north: 51.540)
            Task { await model.mapMoved(to: box) }
        default:
            break
        }
    }
    #endif
}

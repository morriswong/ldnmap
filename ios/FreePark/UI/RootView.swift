import CoreLocation
import SwiftUI

/// The app's one screen: the map full-screen behind the details sheet, the layers sheet, the
/// floating buttons, and the banners that keep "not now", loading and error states visible.
struct RootView: View {
    let model: AppModel
    @State private var location = LocationPermission()
    @State private var showsLayers = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            ParkingMapView(model: model).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 8) {
                NotNowBanner(model: model)
                LoadingErrorBanner(model: model)
                HStack {
                    CongestionSignView(model: model)
                    Spacer()
                }
                Spacer()
            }
            .padding(.horizontal)
            .padding(.top, 8)
        }
        .overlay(alignment: .bottomTrailing) {
            MapFloatingButtons(model: model, location: location, showsLayers: $showsLayers)
        }
        .task {
            // The Layers sheet's switches survive a relaunch even if it's never opened again.
            let prefs = LayerPreferences()
            model.showsParking = prefs.showsParking
            model.showsCongestion = prefs.showsCongestion
            await model.start()
        }
        .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { _ in model.tick() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { model.tick() } }
        // One sheet for both: iOS can't show a second while the first is up.
        .sheet(isPresented: Binding(
            get: { showsLayers || model.selection != nil },
            set: { if !$0 { showsLayers = false; model.selection = nil } }
        )) {
            if showsLayers { LayersSheetView(model: model) } else { DetailsSheetView(model: model) }
        }
        #if DEBUG
        .onAppear { applyPreviewFixture() }
        #endif
    }

    #if DEBUG
    /// QA-only: `SIMCTL_CHILD_UI_PREVIEW=street|zone|layers|notnow|loading` on a simulator launch
    /// shows a state that's otherwise only reachable by tapping the (stubbed) map or waiting on a
    /// slow network. Inert unless that env var is set.
    private func applyPreviewFixture() {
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
                guard ProcessInfo.processInfo.environment["UI_PREVIEW_PICK"] != nil else { return }
                try? await Task.sleep(for: .seconds(4))
                if let (s, p) = MapGeometry.nearestStreet(in: model.streets, near: c, toleranceMapPoints: 2000) { model.selection = .street(s, at: p) }
            }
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

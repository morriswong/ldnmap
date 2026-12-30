import SwiftUI

/// The app's one screen: the map, and one sheet over it that is always there. Pull it up for more, down for the map.
struct RootView: View {
    let model: AppModel
    let navigator: Navigator
    let fuel: FuelModel
    let parked: ParkedModel
    let nearby: NearbyModel
    let mine: MyCarModel
    @State private var pages: SheetPages
    @State private var height = SheetHeight.half
    @State private var location = LocationPermission()
    @State private var leftAt: Date?
    @AppStorage("hasSeenIPhoneFeatures") private var hasSeenAbout = false
    @AppStorage("isSatellite") private var isSatellite = false
    @AppStorage(Appearance.key) private var appearance = Appearance.automatic
    @Environment(\.scenePhase) private var scenePhase

    init(model: AppModel, navigator: Navigator, fuel: FuelModel, parked: ParkedModel, nearby: NearbyModel, mine: MyCarModel) {
        self.model = model; self.navigator = navigator; self.fuel = fuel; self.parked = parked; self.nearby = nearby; self.mine = mine
        _pages = State(initialValue: SheetPages(model: model, navigator: navigator, fuel: fuel))
    }

    var body: some View {
        ParkingMapView(model: model, navigator: navigator, fuel: fuel, parked: parked, isSatellite: isSatellite)
            .ignoresSafeArea()
            .overlay(alignment: .top) { MapControls(model: model, navigator: navigator, fuel: fuel, location: location, isSatellite: $isSatellite) }
            .overlay(alignment: .top) { if navigator.isDriving { TurnBanner(navigator: navigator) } }
            .background(WindowAppearance(appearance: appearance).accessibilityHidden(true))
            .sheet(isPresented: .constant(true)) { sheet }
            .task { await start() }
            .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { _ in model.tick(); parked.tick(); mine.tick() }
            .onReceive(NotificationCenter.default.publisher(for: AskedFor.notice)) { _ in doWhatWasAsked() }
            .onOpenURL { url in
                if url == ParkedLink.find { AskedFor.findParking.ask() }
                else if url == ParkedLink.park, parked.car == nil { AskedFor.park.ask() }
                else if url == ParkedLink.car || url == ParkedLink.park { show(.car); model.cameraTarget = parked.coordinate }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { leftAt = .now }
                guard phase == .active else { return }
                model.tick()
                if let leftAt, -leftAt.timeIntervalSinceNow > 5 * 60 { startAgain() }
                leftAt = nil
                Task { await mine.refresh() }
                Task { await parked.refresh(); if fuel.isOn { await fuel.refresh() } }
            }
            .onChange(of: navigator.phase) { _, phase in
                UIApplication.shared.isIdleTimerDisabled = phase == .driving
                if phase == .arrived { withAnimation(.snappy) { height = SheetHeight.half } }
            }
            .onChange(of: pages.page) { _, new in
                withAnimation(.snappy) {
                    if new == .drive { height = SheetHeight.drive }
                    else if new == .home || height != .large { height = SheetHeight.half }
                }
            }
    }

    private var sheet: some View {
        page
            .presentationDetents(navigator.phase == .driving ? [SheetHeight.drive] : SheetHeight.all, selection: $height)
            .presentationDragIndicator(.visible)
            // It has to be a height the sheet can have now, or iOS dims the map and blocks it.
            .presentationBackgroundInteraction(.enabled(upThrough: navigator.phase == .driving ? SheetHeight.drive : SheetHeight.half))
            .presentationContentInteraction(.resizes)     // a drag moves the sheet until it’s all the way up
            .environment(\.sheetIsFull, height == .large)
            .interactiveDismissDisabled()
    }

    @ViewBuilder private var page: some View {
        switch pages.page {
        case .home: HomePage(model: model, navigator: navigator, fuel: fuel, parked: parked, mine: mine, pages: pages, height: $height, findParking: findParkingAfresh)
        case .bay: BayPage(model: model, navigator: navigator, parked: parked, pages: pages)
        case .place: PlacePage(model: model, navigator: navigator, pages: pages)
        case .drive: DrivePage(model: model, navigator: navigator, parked: parked, pages: pages, findParking: findParking)
        case .nearby: NearbyPage(model: model, navigator: navigator, nearby: nearby, pages: pages)
        case .station: StationPage(fuel: fuel, navigator: navigator, pages: pages)
        case .trends: TrendsPage(fuel: fuel, pages: pages)
        case .car: CarPage(model: model, parked: parked, pages: pages)
        case .mycar: MyCarPage(mine: mine, pages: pages)
        case .addcar: AddCarPage(mine: mine, pages: pages, height: $height)
        case .about: AboutPage(pages: pages)
        case .sources: SourcesPage(pages: pages)
        }
    }

    private func start() async {
        let prefs = LayerPreferences()
        model.showsParking = prefs.showsParking
        model.showsCongestion = prefs.showsCongestion
        #if DEBUG
        if let look = PreviewFixtures.look { appearance = look }
        if PreviewFixtures.isOn { hasSeenAbout = true }
        #endif
        async let zones: () = model.start()
        await parked.refresh()
        Task { await mine.refresh() }
        doWhatWasAsked()
        #if DEBUG
        if !PreviewFixtures.hasPlace { startAtMyLocation() }
        #else
        startAtMyLocation()
        #endif
        if !hasSeenAbout, pages.page == .home { hasSeenAbout = true; show(.about) }
        await zones
        #if DEBUG
        await PreviewFixtures.apply(pages: pages, model: model, navigator: navigator, fuel: fuel, parked: parked, mine: mine)
        if let h = PreviewFixtures.height { try? await Task.sleep(for: .seconds(1)); height = h }
        #endif
    }

    /// The map opens where you are, unless something else was asked for while the phone was working that out.
    private func startAtMyLocation() {
        location.locate { if pages.page == .home || pages.page == .about { model.cameraTarget = $0 } }
    }

    /// Back after a while, usually from driving with another map app: home, now and here, with Find parking in reach.
    /// The car's page and the parking list stay, as they're about this moment already.
    private func startAgain() {
        guard !navigator.isDriving, ![.car, .nearby].contains(pages.page) else { return }
        pages.goHome()
        model.useNow()
        if fuel.isOn { Task { await fuel.show(.parking) } }
        withAnimation(.snappy) { height = SheetHeight.half }
        startAtMyLocation()
    }

    private func findParkingAfresh() { nearby.startAfresh(); findParking() }

    /// The list is about now, so the map has to be too.
    private func findParking() {
        model.useNow()
        if fuel.isOn { Task { await fuel.show(.parking) } }
        show(.nearby)
    }

    /// Siri, the Action button, a control or a widget asked for something.
    private func doWhatWasAsked() {
        switch AskedFor.take() {
        case .park: show(.car); Task { await parked.parkHere() }
        case .findParking: findParkingAfresh()
        case nil: break
        }
    }
    /// From outside the app, so whatever was going on, a drive included, makes way.
    private func show(_ page: SheetPages.Page) {
        if navigator.isDriving { navigator.end() }
        pages.open(page)
    }
}

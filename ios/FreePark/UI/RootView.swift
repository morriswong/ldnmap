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
    @State private var today: TodayModel
    @State private var look: StreetLook
    @State private var height = SheetHeight.half
    @State private var heights = SheetHeights()
    @State private var homePoints = 0.0
    /// Here, not on the home page, so what's typed is still there after a look at a bay.
    @State private var search = SearchModel(search: MapKitLocationSearch())
    @State private var location = LocationPermission()
    @State private var leftAt: Date?
    @AppStorage("hasSeenWelcomeCards") private var hasSeenWelcome = false
    @AppStorage("isSatellite") private var isSatellite = false
    @AppStorage(Appearance.key) private var appearance = Appearance.automatic
    @Environment(\.scenePhase) private var scenePhase

    init(model: AppModel, navigator: Navigator, fuel: FuelModel, parked: ParkedModel, nearby: NearbyModel, mine: MyCarModel) {
        self.model = model; self.navigator = navigator; self.fuel = fuel; self.parked = parked; self.nearby = nearby; self.mine = mine
        _pages = State(initialValue: SheetPages(model: model, navigator: navigator, fuel: fuel))
        _today = State(initialValue: TodayModel(app: model))
        _look = State(initialValue: StreetLook(model: model, navigator: navigator, fuel: fuel))
    }

    var body: some View {
        ParkingMapView(model: model, navigator: navigator, fuel: fuel, parked: parked, look: look, isSatellite: isSatellite)
            .ignoresSafeArea()
            .overlay { if look.isOpen { StreetLookMarker(look: look, model: model) } }
            .background(StreetLookPhoto(look: look).accessibilityHidden(true))
            .overlay(alignment: .top) { MapControls(model: model, navigator: navigator, fuel: fuel, location: location, pages: pages, look: look) }
            .overlay(alignment: .top) { if navigator.isDriving { TurnBanner(navigator: navigator) } }
            .background(WindowAppearance(appearance: appearance).accessibilityHidden(true))
            // Always there, but for street view, which has the map to itself.
            .sheet(isPresented: Binding(get: { !look.isOpen }, set: { _ in })) { sheet }
            .task { await start() }
            // Not a Timer here: each redraw would start its minute again, and in a busy one it would never tick.
            .task {
                while (try? await Task.sleep(for: .seconds(60))) != nil { model.tick(); today.tick(); parked.tick(); mine.tick() }
            }
            .onReceive(NotificationCenter.default.publisher(for: AskedFor.notice)) { _ in doWhatWasAsked() }
            .onOpenURL { url in
                if url == ParkedLink.find { AskedFor.findParking.ask() }
                else if url == ParkedLink.park, parked.car == nil { show(.home) }     // a widget that still says "I parked here"
                else if url == ParkedLink.car || url == ParkedLink.park { show(.car); model.cameraTarget = parked.coordinate }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { leftAt = .now }
                guard phase == .active else { return }
                model.tick(); today.tick(); location.refresh()
                if let leftAt, -leftAt.timeIntervalSinceNow > 5 * 60 { startAgain() }
                leftAt = nil
                Task { await mine.refresh() }
                Task { await parked.refresh(); await fuel.refresh() }
            }
            .onChange(of: navigator.phase) { _, phase in
                UIApplication.shared.isIdleTimerDisabled = phase == .driving
            }
            .onChange(of: Fit(page: pages.page, guiding: SheetHeight.guiding(navigator))) { old, new in
                // Choosing a route has its own height, and leaves the one before to come back to.
                let next = old.page == new.page ? SheetHeight.half : heights.change(from: old.page, to: new.page, at: height)
                withAnimation(.snappy) { height = new.guiding ?? next }
                // The list's streets are on the parking map, wherever it was opened from.
                if new.page == .nearby, old.page != .nearby, fuel.isOn { Task { await fuel.show(.parking) } }
            }
            // Not while the map is about fuel: home is still about the parking it goes back to.
            .onChange(of: model.focus) { if !fuel.isOn { lookAround() } }
            .onChange(of: fuel.isOn) { _, isOn in if !isOn, today.centre == nil { lookAround() } }
            // Prices are for the driver's own car once it's known.
            .onChange(of: mine.car.record?.facts, initial: true) { _, facts in model.car = facts }
            .onChange(of: mine.car.validPermit(now: mine.now), initial: true) { _, permit in
                model.permit = permit
                Task { await today.permitChanged(); await parked.set(permit: permit) }
            }
            .onChange(of: mine.car.daysLeft(.permit, now: mine.now), initial: true) { _, left in today.permitDays = left }
    }

    /// What decides how tall the sheet is.
    private struct Fit: Equatable { let page: SheetPages.Page; let guiding: PresentationDetent? }

    /// Pulling the routes up shows the picked one's steps. A drive's sheet stays low.
    private var detents: Set<PresentationDetent> {
        guard let guiding = SheetHeight.guiding(navigator) else { return [SheetHeight.peek, half, .large] }
        return navigator.phase == .driving ? [guiding] : [guiding, .large]
    }

    /// Everything else knows one half height. On the home page it's as tall as what's there.
    private var half: PresentationDetent { pages.page == .home && homePoints > 0 ? .height(SheetHeight.homePoints(homePoints)) : SheetHeight.half }
    private var shownHeight: Binding<PresentationDetent> {
        Binding(get: { height == SheetHeight.half ? half : height }, set: { height = $0 == half ? SheetHeight.half : $0 })
    }

    private var sheet: some View {
        page
            .modifier(FadeIn()).id(pages.page)
            .presentationDetents(detents, selection: shownHeight)
            .presentationDragIndicator(.visible)
            .presentationBackground(Color.sheet)
            // It has to be a height the sheet can have now, or iOS dims the map and blocks it.
            .presentationBackgroundInteraction(.enabled(upThrough: SheetHeight.guiding(navigator) ?? half))
            .presentationContentInteraction(.resizes)     // a drag moves the sheet until it’s all the way up
            .environment(\.sheetIsFull, height == .large)
            .interactiveDismissDisabled()
            // From inside the sheet: it's always up, so an alert from the map behind it can't show.
            .alert("Location is off", isPresented: $location.needsSettings) {
                Button("Open Settings") { URL(string: UIApplication.openSettingsURLString).map { UIApplication.shared.open($0) } }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Turn on location for CanPark in Settings to find yourself on the map.") }
    }

    @ViewBuilder private var page: some View {
        switch pages.page {
        case .home: HomePage(model: model, today: today, navigator: navigator, fuel: fuel, parked: parked, nearby: nearby, mine: mine, location: location, search: search, pages: pages, height: $height, homePoints: $homePoints, findParking: findParkingAfresh, reset: reset)
        case .fuel: FuelPage(fuel: fuel, parked: parked, pages: pages)
        case .bay: BayPage(model: model, navigator: navigator, nearby: nearby, pages: pages, look: look)
        case .place: PlacePage(model: model, navigator: navigator, nearby: nearby, pages: pages, look: look)
        case .drive: DrivePage(model: model, navigator: navigator, pages: pages, findParking: findParking)
        case .nearby: NearbyPage(model: model, navigator: navigator, nearby: nearby, pages: pages)
        case .station: StationPage(fuel: fuel, navigator: navigator, pages: pages, look: look)
        case .trends: TrendsPage(fuel: fuel, pages: pages)
        case .car: CarPage(model: model, parked: parked, pages: pages)
        case .mycar: MyCarPage(mine: mine, pages: pages)
        case .permit: PermitPage(mine: mine, model: model, parked: parked, location: location, pages: pages)
        case .map: MapPage(model: model, fuel: fuel, pages: pages, isSatellite: $isSatellite)
        case .addcar: AddCarPage(mine: mine, pages: pages)
        case .welcome: WelcomePage(model: model, location: location, pages: pages)
        case .about: AboutPage(pages: pages)
        case .sources: SourcesPage(pages: pages)
        }
    }

    private func start() async {
        let prefs = LayerPreferences()
        model.showsCongestion = prefs.showsCongestion
        model.showsULEZ = prefs.showsULEZ
        #if DEBUG
        if let look = PreviewFixtures.look { appearance = look }
        if PreviewFixtures.isOn { hasSeenWelcome = true }
        #endif
        async let zones: () = model.start()
        Task { await ULEZZone.shared.load() }
        await parked.refresh()
        Task { await mine.refresh() }
        Task { await fuel.refresh() }     // the home page has the cheapest nearby
        doWhatWasAsked()
        // Only over the home page, never over what was just asked for. They count as seen once closed (WelcomePage), so
        // leaving halfway brings them back.
        if !hasSeenWelcome, pages.page == .home { show(.welcome) }
        // The first time, one of its cards asks about location, having said what it's for.
        let asksLater = pages.page == .welcome && location.state == .notDetermined
        #if DEBUG
        if !PreviewFixtures.hasPlace, !asksLater { startAtMyLocation() }
        #else
        if !asksLater { startAtMyLocation() }
        #endif
        await zones
        #if DEBUG
        await PreviewFixtures.apply(pages: pages, model: model, navigator: navigator, fuel: fuel, parked: parked, mine: mine, today: today, look: look)
        if let h = PreviewFixtures.height { try? await Task.sleep(for: .seconds(1)); height = h }
        #endif
    }

    /// The map opens where you are, unless something else was asked for, or the map was touched, while the phone was
    /// working that out.
    private func startAtMyLocation() {
        let asked = Date.now
        location.locate { here in
            guard [.home, .fuel, .welcome, .about].contains(pages.page) else { return }
            if let touched = model.mapTouchedAt, touched > asked { return }
            model.cameraTarget = here
        }
    }

    /// Back after a while, usually from driving with another map app: home, now and here, with Find parking in reach.
    /// The car's page and the parking list stay, as they're about this moment already, and so do the welcome cards and a
    /// car being added, as they're half done.
    private func startAgain() {
        guard !navigator.isDriving, ![.car, .nearby, .welcome, .addcar].contains(pages.page) else { return }
        look.close()
        pages.goHome()
        heights.forget()
        search.clear()     // or old results would be in the way of Find parking
        today.close()
        model.useNow()
        withAnimation(.snappy) { height = SheetHeight.half }
        startAtMyLocation()
    }

    /// The app as it was on the first day. false when something couldn't be cleared, and then nothing else is touched.
    private func reset() async -> Bool {
        let hasNoSpot = await parked.reset(), hasNoCar = await mine.reset()
        guard hasNoSpot, hasNoCar else { return false }
        search.clear(); search.clearRecents()
        SavedData.clear(); SavedData.clearNotifications()
        await fuel.reset()
        nearby.startAfresh(); today.close(); model.useNow()
        model.showsCongestion = true; model.showsULEZ = true
        heights.forget(); height = SheetHeight.half     // what the welcome cards go back to
        pages.goHome()
        pages.open(.welcome)
        return true
    }

    private func lookAround() {
        if let focus = model.focus { Task { await today.look(at: focus.coordinate, width: focus.width) } }
    }

    private func findParkingAfresh() { nearby.startAfresh(); findParking() }

    /// The list is about here and now, so the map has to be too.
    private func findParking() {
        nearby.lookAroundPhone()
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
        look.close()
        if navigator.isDriving { navigator.end() }
        if page == .home { pages.goHome() } else { pages.open(page) }
    }
}

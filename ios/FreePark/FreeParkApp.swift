import SwiftUI

@main struct FreeParkApp: App {
    @State private var model: AppModel
    @State private var parked: ParkedModel
    @State private var nearby: NearbyModel
    @State private var mine: MyCarModel
    @State private var navigator = Navigator(finder: AppleRouteFinder(), location: DriveLocation(), voice: DriveVoice())
    @State private var fuel = FuelModel(data: FuelStore(), kind: UserDefaults.standard.string(forKey: FuelKind.key).flatMap(FuelKind.init) ?? .e10)

    private static let myCar = KeychainItem<MyCar>(service: "my-car")

    init() {
        // The keychain outlives a deleted app: a new install mustn't start with an old car.
        if !UserDefaults.standard.bool(forKey: "hasLaunched") {
            _ = ParkedCarStore().save(nil)
            _ = HomeStore().save(nil)
            _ = Self.myCar.save(nil)
            UserDefaults.standard.set(true, forKey: "hasLaunched")
        }
        let rules = RulesEngine(), data = ParkingStore(shipped: .inApp)
        _model = State(initialValue: AppModel(rules: rules, data: data))
        _nearby = State(initialValue: NearbyModel(rules: rules, data: data, location: DriveLocation()))
        _parked = State(initialValue: ParkedModel(rules: rules, data: data, store: ParkedCarStore(), homeStore: HomeStore(), location: ParkedLocation(),
                                                  alerts: ParkedNotifications(), display: ParkedLiveActivity()))
        #if DEBUG
        if PreviewFixtures.isOn {
            let mine = PreviewFixtures.myCar()
            CarReminderPresses.shared.listen(for: mine)
            _mine = State(initialValue: mine)
            return
        }
        #endif
        let mine = MyCarModel(saved: Self.myCar.load(), store: Self.myCar.save, lookup: PlateLookup(), alerts: ParkedNotifications(prefix: "mycar"))
        CarReminderPresses.shared.listen(for: mine)
        _mine = State(initialValue: mine)
    }

    var body: some Scene {
        WindowGroup { RootView(model: model, navigator: navigator, fuel: fuel, parked: parked, nearby: nearby, mine: mine) }
    }
}

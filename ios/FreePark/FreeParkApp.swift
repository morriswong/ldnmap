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
            _ = Self.myCar.save(nil)
            CarPhoto.save(nil)
            UserDefaults.standard.set(true, forKey: "hasLaunched")
        }
        let rules = RulesEngine(), data = ParkingStore()
        _model = State(initialValue: AppModel(rules: rules, data: data))
        _nearby = State(initialValue: NearbyModel(rules: rules, data: data, location: DriveLocation()))
        _parked = State(initialValue: ParkedModel(rules: rules, data: data, store: ParkedCarStore(), location: ParkedLocation(),
                                                  alerts: ParkedNotifications(), display: ParkedLiveActivity()))
        #if DEBUG
        if PreviewFixtures.isOn { _mine = State(initialValue: PreviewFixtures.myCar()); return }
        #endif
        _mine = State(initialValue: MyCarModel(saved: Self.myCar.load(), store: Self.myCar.save, photo: CarPhoto.load(), storePhoto: CarPhoto.save,
                                               lookup: PlateLookup(), photos: CommonsPhotos(),
                                               alerts: ParkedNotifications(prefix: "mycar")))
    }

    var body: some Scene {
        WindowGroup { RootView(model: model, navigator: navigator, fuel: fuel, parked: parked, nearby: nearby, mine: mine) }
    }
}

import SwiftUI

@main struct FreeParkApp: App {
    @State private var model: AppModel
    @State private var parked: ParkedModel
    @State private var nearby: NearbyModel
    @State private var navigator = Navigator(finder: AppleRouteFinder(), location: DriveLocation(), voice: DriveVoice())
    @State private var fuel = FuelModel(data: FuelStore(), kind: UserDefaults.standard.string(forKey: FuelKind.key).flatMap(FuelKind.init) ?? .e10)

    init() {
        // The keychain outlives a deleted app: a new install mustn't start with an old car.
        if !UserDefaults.standard.bool(forKey: "hasLaunched") {
            _ = ParkedCarStore().save(nil)
            UserDefaults.standard.set(true, forKey: "hasLaunched")
        }
        let rules = RulesEngine(), data = ParkingStore()
        _model = State(initialValue: AppModel(rules: rules, data: data))
        _nearby = State(initialValue: NearbyModel(rules: rules, data: data, location: DriveLocation()))
        _parked = State(initialValue: ParkedModel(rules: rules, data: data, store: ParkedCarStore(), location: ParkedLocation(),
                                                  alerts: ParkedNotifications(), display: ParkedLiveActivity()))
    }

    var body: some Scene {
        WindowGroup { RootView(model: model, navigator: navigator, fuel: fuel, parked: parked, nearby: nearby) }
    }
}

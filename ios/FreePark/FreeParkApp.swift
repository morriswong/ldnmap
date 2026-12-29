import SwiftUI

@main struct FreeParkApp: App {
    @State private var model = AppModel(rules: RulesEngine(), data: ParkingStore())
    @State private var navigator = Navigator(finder: AppleRouteFinder(), location: DriveLocation(), voice: DriveVoice())
    @State private var fuel = FuelModel(data: FuelStore(), kind: UserDefaults.standard.string(forKey: FuelKind.key).flatMap(FuelKind.init) ?? .e10)
    var body: some Scene {
        WindowGroup { RootView(model: model, navigator: navigator, fuel: fuel) }
    }
}

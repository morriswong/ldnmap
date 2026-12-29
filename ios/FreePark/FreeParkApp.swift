import SwiftUI

@main struct FreeParkApp: App {
    @State private var model = AppModel(rules: RulesEngine(), data: ParkingStore())
    @State private var navigator = Navigator(finder: AppleRouteFinder(), location: DriveLocation(), voice: DriveVoice())
    var body: some Scene {
        WindowGroup { RootView(model: model, navigator: navigator) }
    }
}

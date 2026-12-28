import SwiftUI

@main struct FreeParkApp: App {
    @State private var model = AppModel(rules: RulesEngine(), data: ParkingStore())
    var body: some Scene {
        WindowGroup { RootView(model: model) }
    }
}

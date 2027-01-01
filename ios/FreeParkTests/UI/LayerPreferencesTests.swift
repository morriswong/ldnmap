import Foundation
import XCTest

final class LayerPreferencesTests: XCTestCase {
    private func freshDefaults() -> UserDefaults {
        let suite = "LayerPreferencesTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    func testDefaultsAreAllOn() {
        let prefs = LayerPreferences(defaults: freshDefaults())
        XCTAssertTrue(prefs.showsCongestion)
        XCTAssertTrue(prefs.showsULEZ)
    }

    func testRoundTrip() {
        var prefs = LayerPreferences(defaults: freshDefaults())
        prefs.showsCongestion = false
        prefs.showsULEZ = false
        XCTAssertFalse(prefs.showsCongestion)
        XCTAssertFalse(prefs.showsULEZ)
    }

    func testPersistsAcrossInstances() {
        let defaults = freshDefaults()
        var first = LayerPreferences(defaults: defaults)
        first.showsULEZ = false
        let second = LayerPreferences(defaults: defaults)
        XCTAssertFalse(second.showsULEZ)
        XCTAssertTrue(second.showsCongestion)
    }
}

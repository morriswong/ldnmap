import XCTest

final class SavedDataTests: XCTestCase {
    func testAResetLeavesNothingBehind() throws {
        let suite = "SavedDataTests", defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        for key in ["hasSeenWelcomeCards", "isSatellite", "layers.showsULEZ", "recentPlaces", "nearbyMinutes", "anything later"] { defaults.set(1, forKey: key) }
        let caches = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: caches) }
        for folder in ["ParkingData", "FuelData"] {
            try FileManager.default.createDirectory(at: caches.appendingPathComponent(folder), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: caches.appendingPathComponent(folder + "/a"))
        }
        SavedData.clear(defaults: defaults, domain: suite, caches: caches)
        XCTAssertEqual(defaults.persistentDomain(forName: suite)?.keys.sorted(), ["hasLaunched"])
        for folder in ["ParkingData", "FuelData"] { XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: caches.appendingPathComponent(folder).path), [], "emptied, and still there to save in") }
    }
}

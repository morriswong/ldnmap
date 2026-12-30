import Foundation
import XCTest

final class RecentPlacesTests: XCTestCase {
    func testNothingSavedIsNoPlaces() {
        XCTAssertTrue(freshRecentPlaces().load().isEmpty)
    }

    func testUnreadableDataIsNoPlaces() {
        let defaults = freshSearchDefaults()
        defaults.set(Data("not json".utf8), forKey: RecentPlaces.key)
        XCTAssertTrue(RecentPlaces(defaults: defaults).load().isEmpty)
        defaults.set("not data", forKey: RecentPlaces.key)
        XCTAssertTrue(RecentPlaces(defaults: defaults).load().isEmpty)
    }

    func testOneBadPlaceDoesNotLoseTheOthers() {
        let defaults = freshSearchDefaults()
        let json = """
        [{"title": "No position"}, {"title": "Nowhere", "latitude": 510, "longitude": 0},
         {"title": "Tower Bridge", "latitude": 51.5055, "longitude": -0.0754}]
        """
        defaults.set(Data(json.utf8), forKey: RecentPlaces.key)
        XCTAssertEqual(RecentPlaces(defaults: defaults).load(),
                       [RecentPlace(title: "Tower Bridge", subtitle: nil, latitude: 51.5055, longitude: -0.0754)])
    }

    func testClearingLeavesNothingBehind() {
        let defaults = freshSearchDefaults(), store = RecentPlaces(defaults: defaults)
        store.save([recentPlaceFixture("A")])
        XCTAssertNotNil(defaults.object(forKey: RecentPlaces.key))
        store.save([])
        XCTAssertNil(defaults.object(forKey: RecentPlaces.key))
    }
}

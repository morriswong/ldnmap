import CoreLocation
import XCTest

final class ParkingTileKeysTests: XCTestCase {
    func testTileKeysUseFloorDivisionAcrossNegativeX() {
        // West of the prime meridian the tile x is negative; floor division (not truncation)
        // must still pick the tile that actually contains the box, the way
        // tools/tile_parking.py's `math.floor` does.
        let index = ParkingTileIndex(lngStep: 0.015, latStep: 0.01, boroughKeys: [:])
        let box = GeoBox(west: -0.02, south: 51.505, east: 0.005, north: 51.515)
        // x: floor(-0.02/0.015) = -2 ... floor(0.005/0.015) = 0
        // y: floor(51.505/0.01) = 5150 ... floor(51.515/0.01) = 5151
        let keys = Set(tileKeys(for: box, index: index))
        let expected: Set<String> = ["-2_5150", "-2_5151", "-1_5150", "-1_5151", "0_5150", "0_5151"]
        XCTAssertEqual(keys, expected)
    }

    func testTileKeysForABoxLandingExactlyOnATileBoundary() {
        let index = ParkingTileIndex(lngStep: 1, latStep: 1, boroughKeys: [:])
        // east = 2 sits exactly on tile 2's west edge; floor(2/1) = 2, so tile 2 is included,
        // matching tools/tile_parking.py's own floor-based tiles_of(). north = 0.5 keeps the
        // latitude side away from its own boundary, so only the x edge is under test here.
        let box = GeoBox(west: 0, south: 0, east: 2, north: 0.5)
        let keys = Set(tileKeys(for: box, index: index))
        XCTAssertEqual(keys, ["0_0", "1_0", "2_0"])
    }

    func testEmptyIndexGivesNoKeys() {
        // An inverted/empty box shouldn't crash the range math.
        let index = ParkingTileIndex(lngStep: 1, latStep: 1, boroughKeys: [:])
        let box = GeoBox(west: 5, south: 5, east: 4, north: 4)
        XCTAssertEqual(tileKeys(for: box, index: index), [])
    }
}

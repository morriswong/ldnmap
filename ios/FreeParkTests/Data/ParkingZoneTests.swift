import CoreLocation
import XCTest

/// Zones and the congestion zone come from the app bundle (Resources.swift's Bundle.freePark),
/// so these exercise the real data/parking/zones.geojson and data/ccz.geojson shipped with the app
/// — the same files `python3 -c "..."` over those files was used to check these counts against.
final class ParkingZoneTests: XCTestCase {
    func testZoneCountsAndOutlines() async throws {
        let zones = try await ParkingStore().loadZones()
        XCTAssertEqual(zones.count, 1272)
        XCTAssertEqual(zones.filter(\.isOutline).count, 4)
    }

    func testAPolygonWithAHoleKeepsItsHole() async throws {
        let zones = try await ParkingStore().loadZones()
        // hf:Q is a single Polygon whose outer ring has at least one hole cut out of it.
        guard let zone = zones.first(where: { $0.ruleKey == "hf:Q" }) else {
            return XCTFail("hf:Q not found")
        }
        XCTAssertEqual(zone.polygons.count, 1, "hf:Q should be a single Polygon")
        XCTAssertGreaterThan(zone.polygons[0].count, 1, "its outer ring should have a hole ring after it")
    }

    func testAMultiPolygonZoneKeepsEveryPolygon() async throws {
        let zones = try await ParkingStore().loadZones()
        // hf:N is a MultiPolygon: several separate pieces under one rule.
        guard let zone = zones.first(where: { $0.ruleKey == "hf:N" }) else {
            return XCTFail("hf:N not found")
        }
        XCTAssertGreaterThan(zone.polygons.count, 1, "hf:N should have more than one polygon")
    }

    func testOutlineZonesHaveAnEmptyZoneNameButHaveABox() async throws {
        let zones = try await ParkingStore().loadZones()
        for outline in zones.filter(\.isOutline) {
            // zones.geojson gives an outline feature an empty `zone` (and so a rule of just
            // "<borough>:"), since the borough publishes no zones to colour; rules.json has
            // nothing under that key, so RulesProviding reports it .unknown, same as any other
            // key it doesn't recognise.
            XCTAssertEqual(outline.zone, "")
            XCTAssertFalse(outline.polygons.isEmpty)
            XCTAssertTrue(outline.box.west < outline.box.east)
            XCTAssertTrue(outline.box.south < outline.box.north)
        }
    }

    func testCongestionZoneLoadsAsPolygonsWithPoints() async throws {
        let polygons = try await ParkingStore().loadCongestionZone()
        XCTAssertFalse(polygons.isEmpty)
        XCTAssertFalse(polygons[0].isEmpty, "at least one ring")
        XCTAssertGreaterThan(polygons[0][0].count, 2, "a ring needs more than two points")
    }

    /// Not a strict perf gate (simulator timing varies); mainly so the decode time is on record,
    /// and so a gross regression (e.g. decoding on the main thread while it blocks, or an O(n^2)
    /// slip) shows up as a very different number rather than silently.
    func testZoneDecodeTimeIsReasonable() async throws {
        let store = ParkingStore()
        let start = Date()
        let zones = try await store.loadZones()
        let elapsed = Date().timeIntervalSince(start)
        print("zones.geojson decode: \(zones.count) zones in \(elapsed)s")
        XCTAssertLessThan(elapsed, 5.0, "zones.geojson took unexpectedly long to decode")
    }

    /// AppModel loads the zones once on launch; ParkedModel loads them again to work out a parked
    /// car's rules. Both must share one parse of zones.geojson (and the same for the Congestion
    /// Charge zone), not redo it every time either asks — including when they ask at once.
    func testZonesAndCongestionZoneAreParsedOnceEvenWhenAskedConcurrently() async throws {
        let reads = BundleReadCounter()
        let store = ParkingStore(bundleData: { name, ext in
            reads.record(name)
            return try realBundleData(name, ext)
        })
        async let a = store.loadZones()
        async let b = store.loadZones()
        async let c = store.loadCongestionZone()
        async let d = store.loadCongestionZone()
        let (zonesA, zonesB, cczC, cczD) = try await (a, b, c, d)
        XCTAssertEqual(zonesA.count, zonesB.count)
        XCTAssertEqual(cczC.count, cczD.count)
        XCTAssertEqual(reads.count("zones"), 1, "zones.geojson should be read once, however many callers ask")
        XCTAssertEqual(reads.count("ccz"), 1, "ccz.geojson should be read once, however many callers ask")

        // A later call, on the same store, reuses the same parse rather than reading again.
        _ = try await store.loadZones()
        XCTAssertEqual(reads.count("zones"), 1)
    }
}

/// `name` -> how many times `ParkingStore`'s injected `bundleData` was asked to read it.
private final class BundleReadCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [String: Int] = [:]
    func record(_ name: String) { lock.lock(); counts[name, default: 0] += 1; lock.unlock() }
    func count(_ name: String) -> Int { lock.lock(); defer { lock.unlock() }; return counts[name] ?? 0 }
}

/// The real bundled GeoJSON, read the way `ParkingStore.readBundleData` normally would — a test's
/// injected `bundleData` still needs real bytes for `loadZones()`/`loadCongestionZone()` to parse.
private func realBundleData(_ name: String, _ ext: String) throws -> Data {
    guard let url = Bundle.freePark.url(forResource: name, withExtension: ext) else {
        throw ParkingDataError.missingResource("\(name).\(ext)")
    }
    return try Data(contentsOf: url)
}

import MapKit
import XCTest

final class ZoneRendererTests: XCTestCase {
    private let kensington = CLLocationCoordinate2D(latitude: 51.4905, longitude: -0.21)
    private let blue = UIColor(red: 0, green: 0, blue: 1, alpha: 1)

    /// The tile around `at` at a whole zoom, drawn by `renderer` as MapKit would. Four bytes a pixel, `size` pixels a side.
    private func tile(_ renderer: MKOverlayRenderer, zoom: Int, at: CLLocationCoordinate2D, size: Int = 512) -> [UInt8] {
        let side = MKMapSize.world.width / pow(2, Double(zoom)) * Double(size) / 256, p = MKMapPoint(at)
        let rect = MKMapRect(x: p.x - side / 2, y: p.y - side / 2, width: side, height: side), scale = MKZoomScale(Double(size) / side)
        var bytes = [UInt8](repeating: 0, count: size * size * 4)
        bytes.withUnsafeMutableBytes { raw in
            let context = CGContext(data: raw.baseAddress, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.scaleBy(x: scale, y: scale)
            let origin = renderer.rect(for: rect)
            context.translateBy(x: -origin.minX, y: -origin.minY)
            renderer.draw(rect, zoomScale: scale, in: context)
        }
        return bytes
    }

    private func square(west: Double, east: Double) -> MKPolygon {
        ParkingOverlayGrouping.makePolygon([[(51.48, west), (51.50, west), (51.50, east), (51.48, east), (51.48, west)]
            .map { CLLocationCoordinate2D(latitude: $0.0, longitude: $0.1) }])
    }

    /// As one path, a tile of all London took over nine seconds with street-level lines, and the map had nothing sharp to
    /// show until it was done. Every zone here has one status, more than there ever are, and it's still far under a second.
    @MainActor func testFarOutTilesAreQuickToDraw() async throws {
        let zones = try await DevParkingData().loadZones().filter { !$0.isOutline }
        XCTAssertGreaterThan(zones.count, 1000)
        let renderer = ZoneRenderer(ZoneStatusOverlay(status: .ctrl, polygons: zones.flatMap { $0.polygons.map(ParkingOverlayGrouping.makePolygon) }))
        renderer.look = .init(color: blue)
        for zoom in [6, 8, 10, 12, 14, 16] {
            let start = CFAbsoluteTimeGetCurrent()
            let bytes = tile(renderer, zoom: zoom, at: kensington)
            let seconds = CFAbsoluteTimeGetCurrent() - start
            print("PERF zone-tile zoom=\(zoom) ms=\(Int(seconds * 1000))")
            XCTAssertLessThan(seconds, 2, "zoom \(zoom)")
            XCTAssertTrue(bytes.contains { $0 > 0 }, "nothing drawn at zoom \(zoom)")
        }
    }

    func testLinesFollowTheTileNotTheMap() {
        for zoom in [9, 12, 16] {
            let scale = MKZoomScale(256 * pow(2, Double(zoom)) / MKMapSize.world.width)
            XCTAssertEqual(ZoneRenderer.zoom(of: scale), Double(zoom), accuracy: 0.001)
        }
        let plain = ZoneRenderer.Look(color: blue), amongBays = ZoneRenderer.Look(color: blue, isAmongBays: true)
        XCTAssertEqual(ZoneRenderer.lineWidth(plain, atZoom: 9), 0.5, accuracy: 0.001)
        XCTAssertEqual(ZoneRenderer.lineWidth(plain, atZoom: 16), 2.5, accuracy: 0.001)
        XCTAssertEqual(ZoneRenderer.lineWidth(amongBays, atZoom: 9), 0.5, accuracy: 0.001)
        XCTAssertEqual(ZoneRenderer.lineWidth(amongBays, atZoom: 16), 1, accuracy: 0.001)
    }

    func testASharedEdgeIsNoDarkerThanAnyOther() {
        let overlay = ZoneStatusOverlay(status: .ctrl, polygons: [square(west: -0.23, east: -0.21), square(west: -0.21, east: -0.19)])
        let renderer = ZoneRenderer(overlay)
        renderer.look = .init(color: blue)
        let edge = tile(renderer, zoom: 16, at: kensington).enumerated().filter { $0.offset % 4 == 3 }.map(\.element).max() ?? 0
        // The line at 60% over the fill at about 7%.
        XCTAssertEqual(Double(edge) / 255, 0.63, accuracy: 0.03)
    }

    func testAHoleIsLeftClear() {
        let ring = { (d: Double) in [(-d, -d), (d, -d), (d, d), (-d, d), (-d, -d)].map {
            CLLocationCoordinate2D(latitude: 51.4905 + $0.0, longitude: -0.21 + $0.1) } }
        let renderer = ZoneRenderer(ZoneStatusOverlay(status: .free, polygons: [ParkingOverlayGrouping.makePolygon([ring(0.02), ring(0.01)])]))
        renderer.look = .init(color: blue)
        let bytes = tile(renderer, zoom: 14, at: kensington)
        XCTAssertEqual(bytes[(256 * 512 + 256) * 4 + 3], 0, "the middle is in the hole")
    }
}

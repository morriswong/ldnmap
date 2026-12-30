import XCTest

final class BundleTests: XCTestCase {
    func testTheWebsitesFilesAreInTheApp() {
        for (name, ext) in [("parking-rules", "js"), ("congestion", "js"), ("rules", "json"),
                            ("zones", "geojson"), ("ccz", "geojson"), ("ulez", "geojson"), ("bank-holidays", "json")] {
            XCTAssertNotNil(Bundle.freePark.url(forResource: name, withExtension: ext), "\(name).\(ext)")
        }
    }
}

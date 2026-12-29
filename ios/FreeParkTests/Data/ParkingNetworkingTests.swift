import XCTest

final class ParkingNetworkingTests: XCTestCase {
    /// The site's year-long cache header must not reach a cache we don't control.
    func testTheNetworkKeepsNoCacheOfItsOwn() {
        let c = URLSessionParkingNetworking.session.configuration
        XCTAssertNil(c.urlCache)
        XCTAssertEqual(c.requestCachePolicy, .reloadIgnoringLocalCacheData)
    }
}

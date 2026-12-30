import CoreLocation
import XCTest

@MainActor final class StreetPhotoTests: XCTestCase {
    private let here = CLLocationCoordinate2D(latitude: 51.5559, longitude: -0.1771)
    private let there = CLLocationCoordinate2D(latitude: 51.5074, longitude: -0.1278)
    private let size = CGSize(width: 360, height: 120)
    private struct Offline: Error {}

    func testNoPlaceHasNoPhotoAndANewOneIsLoading() {
        let photo = StreetPhoto()
        XCTAssertEqual(photo.state(for: nil), .none)       // a zone, or a page choosing a route
        XCTAssertEqual(photo.state(for: here), .loading)
    }

    func testNoPhotoThereIsNotTheSameAsNotLoading() async {
        let photo = StreetPhoto()
        await photo.load(at: here, size: size) { _, _ in nil }
        XCTAssertEqual(photo.state(for: here), .missing)
        await photo.load(at: here, size: size) { _, _ in throw Offline() }
        XCTAssertEqual(photo.state(for: here), .failed)
    }

    /// Another street is tapped: what's known about the last one never shows for it.
    func testAnotherStreetNeverGetsTheLastOnesAnswer() async {
        let photo = StreetPhoto()
        await photo.load(at: here, size: size) { _, _ in nil }
        XCTAssertEqual(photo.state(for: there), .loading)
    }

    func testALateAnswerIsDropped() async {
        let photo = StreetPhoto()
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        let (started, start) = AsyncStream.makeStream(of: Void.self)
        let late = Task { @MainActor in
            await photo.load(at: here, size: size) { _, _ in
                start.finish()
                await Task { for await _ in gate {} }.value     // goes on after being cancelled, as a slow request can
                return nil
            }
        }
        for await _ in started {}
        late.cancel()
        await photo.load(at: there, size: size) { _, _ in throw Offline() }
        open.finish()
        await late.value
        XCTAssertEqual(photo.state(for: there), .failed)
    }

    func testTheNoteSaysWhatToTrust() {
        XCTAssertEqual(StreetPhotoNote.street(hours: "Mon-Sat 09:00-18:00"),
                       "Council’s records say Mon-Sat 09:00-18:00. Photos can be old, so follow the sign when you get there.")
        XCTAssertEqual(StreetPhotoNote.street(hours: nil), "Photos can be old, so follow the sign when you get there.")
        XCTAssertEqual(StreetPhotoNote.place(parking: "Parking on Old Brewery Mews"),
                       "Parking on Old Brewery Mews. Photos can be old, so check the signs when you get there.")
    }
}

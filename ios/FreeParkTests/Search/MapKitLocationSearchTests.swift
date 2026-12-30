import MapKit
import XCTest

/// Apple's completer without the network: the test says when a search ends.
private final class FakeCompleter: MKLocalSearchCompleter {
    private(set) var asked: [String] = []
    var isBusy = false
    private var text = ""
    override var queryFragment: String {
        get { text }
        set {
            guard newValue != text else { return }      // as the real one: the same text isn't searched for again
            text = newValue
            asked.append(newValue); isBusy = true
        }
    }
    override var isSearching: Bool { isBusy }
}

@MainActor final class MapKitLocationSearchTests: XCTestCase {
    private func settle() async { for _ in 0..<20 { await Task.yield() } }

    func testTheSameTextIsSearchedForAgainAfterAFailure() async throws {
        let completer = FakeCompleter(), search = MapKitLocationSearch(completer: completer)
        let first = Task { try await search.suggestions(for: "Traf") }
        await settle()
        completer.isBusy = false
        search.completer(completer, didFailWithError: URLError(.notConnectedToInternet))
        do { _ = try await first.value; XCTFail("a failure isn't an empty list") } catch { XCTAssertTrue(error is URLError) }

        let second = Task { try await search.suggestions(for: "Traf") }
        await settle()
        XCTAssertEqual(completer.asked, ["Traf", "", "Traf"])
        completer.isBusy = false
        search.completerDidUpdateResults(completer)
        _ = try await second.value

        _ = try await search.suggestions(for: "Traf")       // it has these now
        XCTAssertEqual(completer.asked.count, 3)
    }

    func testAnAnswerToEarlierTextIsNotTakenForTheNewest() async throws {
        let completer = FakeCompleter(), search = MapKitLocationSearch(completer: completer)
        let first = Task { try await search.suggestions(for: "Tower") }
        await settle()
        var isAnswered = false
        let second = Task { _ = try await search.suggestions(for: "Tower Bridge"); isAnswered = true }
        await settle()
        do { _ = try await first.value; XCTFail("replaced by the second") } catch { XCTAssertTrue(error is CancellationError) }
        search.completerDidUpdateResults(completer)         // while still searching for the second
        await settle()
        XCTAssertFalse(isAnswered)
        completer.isBusy = false
        search.completerDidUpdateResults(completer)
        try await second.value
        XCTAssertTrue(isAnswered)
    }
}

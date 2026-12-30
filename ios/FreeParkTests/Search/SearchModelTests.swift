import CoreLocation
import XCTest

final class SearchModelTests: XCTestCase {
    // MARK: - Newest request wins

    @MainActor
    func testNewestRequestWinsEvenWhenAnswersArriveOutOfOrder() async {
        let service = FakeLocationSearch()
        // Typed first but answers slowly; typed second but answers almost at once.
        service.queueSuggestions(delayNanos: 150_000_000, .success([searchSuggestionFixture("Trafalgar Square")]))
        service.queueSuggestions(delayNanos: 2_000_000, .success([searchSuggestionFixture("Tower Bridge")]))
        let model = SearchModel(search: service, store: freshRecentPlaces())

        model.query = "Traf"
        try? await Task.sleep(nanoseconds: 20_000_000)   // let the first search start before the second
        model.query = "Tower"
        try? await Task.sleep(nanoseconds: 250_000_000)

        XCTAssertEqual(model.suggestions.map(\.title), ["Tower Bridge"], "the later search should win even though it answered first")
    }

    // MARK: - Typing

    @MainActor
    func testEmptyQueryClearsSuggestionsWithoutSearching() async {
        let service = FakeLocationSearch()
        service.queueSuggestions(.success([searchSuggestionFixture()]))
        let model = SearchModel(search: service, store: freshRecentPlaces())
        model.query = "Traf"
        try? await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertFalse(model.suggestions.isEmpty)

        model.query = ""
        XCTAssertTrue(model.suggestions.isEmpty)
        XCTAssertFalse(model.isSearching)
        XCTAssertEqual(service.queries.count, 1, "clearing the field shouldn't search for nothing")
    }

    @MainActor
    func testWhitespaceOnlyQueryDoesNotSearch() async {
        let service = FakeLocationSearch()
        let model = SearchModel(search: service, store: freshRecentPlaces())
        model.query = "   "
        try? await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertTrue(service.queries.isEmpty)
    }

    // MARK: - No connection

    @MainActor
    func testSearchFailureShowsAnError() async {
        let service = FakeLocationSearch()
        service.queueSuggestions(.failure(URLError(.notConnectedToInternet)))
        let model = SearchModel(search: service, store: freshRecentPlaces())
        model.query = "Traf"
        try? await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertNotNil(model.error)
        XCTAssertTrue(model.suggestions.isEmpty)
        XCTAssertFalse(model.isSearching)
    }

    // MARK: - No results

    @MainActor
    func testNoResultsLeavesSuggestionsEmptyWithNoError() async {
        let service = FakeLocationSearch()
        service.queueSuggestions(.success([]))
        let model = SearchModel(search: service, store: freshRecentPlaces())
        model.query = "Zzzzz"
        try? await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertTrue(model.suggestions.isEmpty)
        XCTAssertNil(model.error)
    }

    // MARK: - Choosing a result

    @MainActor
    func testChoosingAResultResolvesIt() async {
        let service = FakeLocationSearch()
        let expected = SearchResult(title: "Trafalgar Square", coordinate: CLLocationCoordinate2D(latitude: 51.5080, longitude: -0.1281))
        service.queueResolve(.success(expected))
        let model = SearchModel(search: service, store: freshRecentPlaces())
        let result = await model.choose(searchSuggestionFixture())
        XCTAssertEqual(result, expected)
        XCTAssertNil(model.error)
    }

    @MainActor
    func testChoosingAResultThatFailsToResolveSetsAnError() async {
        let service = FakeLocationSearch()
        service.queueResolve(.failure(LocationSearchError.notFound))
        let model = SearchModel(search: service, store: freshRecentPlaces())
        let result = await model.choose(searchSuggestionFixture())
        XCTAssertNil(result)
        XCTAssertNotNil(model.error)
    }

    // MARK: - Clearing

    @MainActor
    func testClearResetsEverythingAndIgnoresAnAnswerAlreadyInFlight() async {
        let service = FakeLocationSearch()
        service.queueSuggestions(delayNanos: 100_000_000, .success([searchSuggestionFixture()]))
        let model = SearchModel(search: service, store: freshRecentPlaces())
        model.query = "Traf"
        try? await Task.sleep(nanoseconds: 10_000_000)   // the search has started but not answered yet
        model.clear()
        XCTAssertEqual(model.query, "")
        XCTAssertTrue(model.suggestions.isEmpty)
        XCTAssertFalse(model.isSearching)

        try? await Task.sleep(nanoseconds: 150_000_000)   // the stale answer must not repopulate the list
        XCTAssertTrue(model.suggestions.isEmpty)
    }

    // MARK: - The list while something loads

    @MainActor
    func testOldResultsStayWhileNewOnesLoad() async {
        let service = FakeLocationSearch()
        service.queueSuggestions(.success([searchSuggestionFixture("Trafalgar Square")]))
        service.queueSuggestions(delayNanos: 100_000_000, .success([searchSuggestionFixture("Tower Bridge")]))
        let model = SearchModel(search: service, store: freshRecentPlaces())
        model.query = "T"
        try? await Task.sleep(nanoseconds: 20_000_000)
        model.query = "To"
        XCTAssertTrue(model.isSearching)
        XCTAssertEqual(model.suggestions.map(\.title), ["Trafalgar Square"])
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertFalse(model.isSearching)
        XCTAssertEqual(model.suggestions.map(\.title), ["Tower Bridge"])
    }

    @MainActor
    func testSettingTheSameTextDoesNotSearchAgain() async {
        let service = FakeLocationSearch()
        let model = SearchModel(search: service, store: freshRecentPlaces())
        model.query = "Traf"
        try? await Task.sleep(nanoseconds: 20_000_000)
        model.query = "Traf"
        try? await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertEqual(service.queries, ["Traf"])
    }

    @MainActor
    func testChoosingMarksItsRowAndHoldsTheListStill() async {
        let service = FakeLocationSearch()
        service.queueSuggestions(.success([searchSuggestionFixture("Trafalgar Square")]))
        service.queueSuggestions(delayNanos: 30_000_000, .success([searchSuggestionFixture("Tower Bridge")]))
        service.resolveDelayNanos = 100_000_000
        service.queueResolve(.success(trafalgarSquare))
        let model = SearchModel(search: service, store: freshRecentPlaces())
        model.query = "T"
        try? await Task.sleep(nanoseconds: 20_000_000)
        model.query = "To"
        let choice = Task { await model.choose(searchSuggestionFixture("Trafalgar Square")) }
        try? await Task.sleep(nanoseconds: 60_000_000)
        XCTAssertEqual(model.choosingID, "Trafalgar Square")
        XCTAssertEqual(model.suggestions.map(\.title), ["Trafalgar Square"])
        let result = await choice.value
        XCTAssertEqual(result, trafalgarSquare)
        XCTAssertNil(model.choosingID)
    }

    @MainActor
    func testCancellingDropsAChoiceStillBeingLookedUp() async {
        let service = FakeLocationSearch()
        service.resolveDelayNanos = 50_000_000
        service.queueResolve(.success(trafalgarSquare))
        let model = SearchModel(search: service, store: freshRecentPlaces())
        let choice = Task { await model.choose(searchSuggestionFixture()) }
        try? await Task.sleep(nanoseconds: 10_000_000)
        model.clear()
        let result = await choice.value
        XCTAssertNil(result)
        XCTAssertNil(model.choosingID)
        XCTAssertNil(model.error)
        XCTAssertTrue(model.recents.isEmpty)
    }

    // MARK: - Recent places

    @MainActor
    func testAChosenPlaceIsKeptAndNeedsNoLookUpAgain() async {
        let service = FakeLocationSearch(), store = freshRecentPlaces()
        service.queueResolve(.success(trafalgarSquare))
        _ = await SearchModel(search: service, store: store).choose(searchSuggestionFixture())

        let later = SearchModel(search: FakeLocationSearch(), store: store)
        XCTAssertEqual(later.recents.map(\.title), ["Trafalgar Square"])
        XCTAssertEqual(later.recents.first?.subtitle, "Westminster, London")
        XCTAssertEqual(later.recents.first.map { later.choose($0) }, trafalgarSquare)
    }

    @MainActor
    func testRecentPlacesAreTheLastFiveNewestFirstWithoutRepeats() {
        let model = SearchModel(search: FakeLocationSearch(), store: freshRecentPlaces())
        for name in ["A", "B", "C", "D", "E", "F", "C"] { _ = model.choose(recentPlaceFixture(name)) }
        XCTAssertEqual(model.recents.map(\.title), ["C", "F", "E", "D", "B"])
    }

    @MainActor
    func testClearingRecentPlacesForgetsThemForGood() {
        let store = freshRecentPlaces()
        let model = SearchModel(search: FakeLocationSearch(), store: store)
        _ = model.choose(recentPlaceFixture("A"))
        model.clear()
        XCTAssertEqual(model.recents.count, 1, "cancelling a search keeps them")
        model.clearRecents()
        XCTAssertTrue(model.recents.isEmpty)
        XCTAssertTrue(store.load().isEmpty)
    }
}

private let trafalgarSquare = SearchResult(title: "Trafalgar Square", coordinate: CLLocationCoordinate2D(latitude: 51.5080, longitude: -0.1281))

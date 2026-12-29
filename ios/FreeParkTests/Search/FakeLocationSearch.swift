import Foundation

/// A fake `LocationSearching` for `SearchModel` tests. Queued answers can carry a delay, so a test
/// can script two outstanding searches resolving out of order (the later one finishing first) to
/// check "newest request wins" without relying on `Task.yield()` timing.
@MainActor final class FakeLocationSearch: LocationSearching {
    private var suggestionAnswers: [(delayNanos: UInt64, result: Result<[SearchSuggestion], Error>)] = []
    private var resolveAnswers: [Result<SearchResult, Error>] = []
    private(set) var queries: [String] = []

    func queueSuggestions(delayNanos: UInt64 = 0, _ result: Result<[SearchSuggestion], Error>) {
        suggestionAnswers.append((delayNanos, result))
    }
    func queueResolve(_ result: Result<SearchResult, Error>) { resolveAnswers.append(result) }

    func suggestions(for query: String) async throws -> [SearchSuggestion] {
        queries.append(query)
        guard !suggestionAnswers.isEmpty else { return [] }
        let next = suggestionAnswers.removeFirst()
        if next.delayNanos > 0 { try await Task.sleep(nanoseconds: next.delayNanos) }
        return try next.result.get()
    }

    func resolve(_ suggestion: SearchSuggestion) async throws -> SearchResult {
        guard !resolveAnswers.isEmpty else { throw LocationSearchError.notFound }
        return try resolveAnswers.removeFirst().get()
    }
}

func searchSuggestionFixture(_ title: String = "Trafalgar Square") -> SearchSuggestion {
    SearchSuggestion(id: title, title: title, subtitle: "Westminster, London")
}

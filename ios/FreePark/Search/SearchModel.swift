import Observation

/// The home page's search field: typing narrows a list, picking one resolves it. Views read it;
/// only `query`, `choose(_:)` and `clear()` change it.
@MainActor @Observable final class SearchModel {
    private let search: LocationSearching

    var query = "" { didSet { fetch() } }
    private(set) var suggestions: [SearchSuggestion] = []
    private(set) var isSearching = false
    private(set) var error: String?

    private var seq = 0   // the newest request wins

    init(search: LocationSearching) { self.search = search }

    /// Picked from the list: resolves it to somewhere on the map, or sets `error` and returns nil.
    func choose(_ suggestion: SearchSuggestion) async -> SearchResult? {
        do { return try await search.resolve(suggestion) }
        catch { self.error = "Couldn’t find that place. Check your connection."; return nil }
    }

    func clear() {
        seq += 1
        query = ""; suggestions = []; error = nil; isSearching = false
    }

    private func fetch() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        seq += 1
        let mine = seq
        guard !text.isEmpty else { suggestions = []; isSearching = false; error = nil; return }
        isSearching = true; error = nil
        Task {
            do {
                let found = try await search.suggestions(for: text)
                guard mine == seq else { return }
                suggestions = found; isSearching = false
            } catch {
                guard mine == seq, !(error is CancellationError) else { return }
                suggestions = []; isSearching = false
                self.error = "Couldn’t search. Check your connection."
            }
        }
    }
}

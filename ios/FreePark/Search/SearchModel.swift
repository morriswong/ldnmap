import CoreLocation
import Foundation
import Observation

/// The home page's search: typing narrows a list, picking one resolves it, and the last few picked are kept. Views read
/// it; only `query` and its methods change it.
@MainActor @Observable final class SearchModel {
    private let search: LocationSearching
    private let store: RecentPlaces?

    // A text field can set the text it already has, which mustn't start again or drop a choice being looked up.
    var query = "" { didSet { if query != oldValue { fetch() } } }
    /// While new ones load, these are still the last ones found.
    private(set) var suggestions: [SearchSuggestion] = []
    private(set) var isSearching = false
    /// The suggestion being looked up.
    private(set) var choosingID: String?
    private(set) var recents: [RecentPlace]
    private(set) var error: String?

    private var seq = 0   // the newest request wins

    init(search: LocationSearching, store: RecentPlaces? = RecentPlaces()) {
        self.search = search; self.store = store
        recents = store?.load() ?? []
    }

    /// Picked from the list: resolves it to somewhere on the map, or sets `error` and returns nil. Typing, clearing or
    /// picking another one meanwhile drops it.
    func choose(_ suggestion: SearchSuggestion) async -> SearchResult? {
        let wasSearching = isSearching
        seq += 1
        let mine = seq
        choosingID = suggestion.id; isSearching = false; error = nil     // the list holds still meanwhile
        do {
            let result = try await search.resolve(suggestion)
            guard mine == seq else { return nil }
            choosingID = nil
            remember(RecentPlace(title: result.title, subtitle: suggestion.subtitle,
                                 latitude: result.coordinate.latitude, longitude: result.coordinate.longitude))
            return result
        } catch {
            guard mine == seq else { return nil }
            choosingID = nil
            if wasSearching { fetch() }
            self.error = "Couldn’t find that place. Check your connection."
            return nil
        }
    }

    /// Picked again from the recent ones: where it is, is already known.
    func choose(_ place: RecentPlace) -> SearchResult {
        remember(place)
        return SearchResult(title: place.title, coordinate: place.coordinate)
    }

    func clear() {
        seq += 1
        query = ""; suggestions = []; error = nil; isSearching = false; choosingID = nil
    }

    func clearRecents() { recents = []; store?.save([]) }

    private func remember(_ place: RecentPlace) {
        guard let store, place.isUsable else { return }
        recents = Array(([place] + recents.filter { $0.id != place.id }).prefix(RecentPlaces.most))
        store.save(recents)
    }

    private func fetch() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        seq += 1
        let mine = seq
        choosingID = nil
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

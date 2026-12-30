import CoreLocation
import MapKit

/// One typeahead suggestion: enough to show in a list, not yet enough to put on the map.
struct SearchSuggestion: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let subtitle: String?
}

/// A suggestion resolved to somewhere on the map.
struct SearchResult: Equatable, Sendable {
    let title: String
    let coordinate: CLLocationCoordinate2D
    static func == (a: Self, b: Self) -> Bool {
        a.title == b.title && a.coordinate.latitude == b.coordinate.latitude && a.coordinate.longitude == b.coordinate.longitude
    }
}

enum LocationSearchError: Error { case notFound }

/// Suggest, then retrieve: typing narrows a list of places, picking one looks up where it is.
@MainActor protocol LocationSearching: AnyObject {
    func suggestions(for query: String) async throws -> [SearchSuggestion]
    func resolve(_ suggestion: SearchSuggestion) async throws -> SearchResult
}

/// Wraps `MKLocalSearchCompleter`'s delegate callbacks as `async`, biased to Greater London. One
/// completer, so a new query's `queryFragment` replaces whatever's in flight; starting a query
/// resumes any previous one that's still waiting, so its continuation is never left dangling.
@MainActor final class MapKitLocationSearch: NSObject, LocationSearching {
    private let completer: MKLocalSearchCompleter
    private var waiting: CheckedContinuation<[SearchSuggestion], Error>?
    /// Every one listed so far: an older list stays on screen, and can be picked from, while a new one loads.
    private var completions: [String: MKLocalSearchCompletion] = [:]
    private var hasFailed = false       // the last search, so the completer has nothing for its text

    init(completer: MKLocalSearchCompleter = MKLocalSearchCompleter()) {
        self.completer = completer
        super.init()
        completer.resultTypes = [.address, .pointOfInterest]     // no "Search Nearby": it isn’t one place
        completer.region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 51.5072, longitude: -0.1276),
                                               latitudinalMeters: 70_000, longitudinalMeters: 70_000)
        if #available(iOS 18, *) {     // before that, London only comes first
            completer.regionPriority = .required
            completer.addressFilter = MKAddressFilter(excluding: .country)
        }
        completer.delegate = self
    }

    func suggestions(for query: String) async throws -> [SearchSuggestion] {
        answer(.failure(CancellationError()))
        // Asked for what it already has, the completer never calls back.
        if completer.queryFragment == query, !completer.isSearching {
            guard hasFailed else { return listed() }
            completer.queryFragment = ""      // nor does it try again, unless the text changes
        }
        hasFailed = false
        return try await withCheckedThrowingContinuation {
            waiting = $0
            completer.queryFragment = query
        }
    }

    func resolve(_ suggestion: SearchSuggestion) async throws -> SearchResult {
        guard let completion = completions[suggestion.id] else { throw LocationSearchError.notFound }
        let response = try await MKLocalSearch(request: MKLocalSearch.Request(completion: completion)).start()
        guard let item = response.mapItems.first else { throw LocationSearchError.notFound }
        return SearchResult(title: suggestion.title, coordinate: item.placemark.coordinate)
    }

    private func listed() -> [SearchSuggestion] {
        completer.results.enumerated().map { i, c in
            let id = "\(i)/\(c.title)/\(c.subtitle)"
            completions[id] = c
            return SearchSuggestion(id: id, title: c.title, subtitle: c.subtitle.isEmpty ? nil : c.subtitle)
        }
    }

    private func answer(_ r: Result<[SearchSuggestion], Error>) {
        let w = waiting
        waiting = nil
        w?.resume(with: r)
    }
}

extension MapKitLocationSearch: MKLocalSearchCompleterDelegate {
    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        Task { @MainActor in
            // Another search has started since, and this list was for the text before it.
            guard !self.completer.isSearching else { return }
            answer(.success(listed()))
        }
    }
    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        Task { @MainActor in
            guard !self.completer.isSearching else { return }
            hasFailed = true
            answer(.failure(error))
        }
    }
}

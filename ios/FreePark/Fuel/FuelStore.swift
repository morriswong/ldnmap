import Foundation

/// The real `FuelDataProviding`: per-station prices from the live site (`/api/fuel`), the week's
/// UK average pump prices from gov.uk's weekly statistics release. Both save their last good
/// answer on disk (`FuelDiskCache`) so fuel mode still has something to show when the network is
/// down; the weekly figures also fall back to a copy bundled with the app if there's no saved
/// copy at all (see `data/fuel/weekly.csv`, bundled by `project.yml`).
final class FuelStore: FuelDataProviding, @unchecked Sendable {
    static let liveBaseURL = URL(string: "https://freeparkldn.pages.dev/api/fuel")!
    static let weeklyPricesContentURL =
        URL(string: "https://www.gov.uk/api/content/government/statistics/weekly-road-fuel-prices")!

    /// A saved price list older than this is no use as a fallback: say so, don't show it as if current.
    private static let maxPricesAge: TimeInterval = 60 * 60 * 24 * 3
    /// A saved week list this fresh is used without touching the network at all.
    private static let freshWeeksAge: TimeInterval = 60 * 60 * 12

    private static let defaultCacheFolder: URL = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("FuelData", isDirectory: true)
    }()

    private let network: FuelNetworking
    private let cache: FuelDiskCache
    private let baseURL: URL
    private let contentURL: URL
    private let now: @Sendable () -> Date
    private let attempts: [TimeInterval]

    /// Everything that can vary is injectable, like `ParkingStore`: the network, the cache folder
    /// (and the clock it judges staleness by), which URLs to hit, and when to ask for prices again, in seconds.
    init(network: FuelNetworking = URLSessionFuelNetworking(),
         cacheFolder: URL = FuelStore.defaultCacheFolder,
         now: @escaping @Sendable () -> Date = { Date() },
         baseURL: URL = FuelStore.liveBaseURL,
         contentURL: URL = FuelStore.weeklyPricesContentURL,
         attempts: [TimeInterval] = [0, 6, 15]) {
        self.network = network
        self.cache = FuelDiskCache(folder: cacheFolder, now: now)
        self.baseURL = baseURL
        self.contentURL = contentURL
        self.now = now
        self.attempts = attempts
    }

    // MARK: - Station prices

    func prices(_ kind: FuelKind) async throws -> FuelPrices {
        let key = Self.key(kind)
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "area", value: "london"),
                                  URLQueryItem(name: "fuel", value: kind.rawValue)]
        let url = components.url!

        do {
            let response = try await firstAnswer(from: url)
            guard response.statusCode == 200 else { throw statusError(response) }
            let found = try FuelDataDecoding.prices(from: response.data, kind: kind, now: now())
            await cache.write(key, data: response.data)
            return found
        } catch {
            guard !isCancellation(error) else { throw error }
            guard let saved = await saved(kind) else { throw error }
            return saved
        }
    }

    func saved(_ kind: FuelKind) async -> FuelPrices? {
        guard let hit = await cache.read(Self.key(kind)), hit.age < Self.maxPricesAge else { return nil }
        return try? FuelDataDecoding.prices(from: hit.data, kind: kind, now: now(), isSaved: true)
    }

    private static func key(_ kind: FuelKind) -> String { "prices-\(kind.rawValue)" }

    /// The first good answer. A price service that's waking up can take a minute, which looks just like a connection that's
    /// gone dead. So it waits for the first request, but asks again beside it, and a dead one doesn't hold up the rest.
    private func firstAnswer(from url: URL) async throws -> FuelHTTPResponse {
        let network = network
        return try await withThrowingTaskGroup(of: Result<FuelHTTPResponse, Error>.self) { group in
            for delay in attempts {
                group.addTask {
                    do {
                        try await Task.sleep(for: .seconds(delay))
                        return .success(try await network.fetchData(url))
                    } catch { return .failure(error) }
                }
            }
            var last: Result<FuelHTTPResponse, Error> = .failure(FuelDataError.badResponse)
            for try await answer in group {
                last = answer
                if case let .success(response) = answer, response.statusCode < 500 { break }
            }
            group.cancelAll()
            try Task.checkCancellation()
            return try last.get()
        }
    }

    private func statusError(_ response: FuelHTTPResponse) -> Error {
        if let obj = try? JSONSerialization.jsonObject(with: response.data) as? [String: Any],
           let message = obj["error"] as? String {
            return FuelDataError.serverError(message)
        }
        return FuelDataError.httpStatus(response.statusCode)
    }

    // MARK: - Weekly UK averages

    func weeks() async throws -> [FuelWeek] {
        let key = "weeks"
        if let hit = await cache.read(key), hit.age < Self.freshWeeksAge,
           let fresh = try? FuelDataWeeks.parse(hit.data) {
            return fresh
        }
        do {
            let contentResponse = try await network.fetchData(contentURL)
            guard contentResponse.statusCode == 200 else { throw statusError(contentResponse) }
            let csvURL = try FuelDataWeeks.csvURL(fromContentAPI: contentResponse.data)

            let csvResponse = try await network.fetchData(csvURL)
            guard csvResponse.statusCode == 200 else { throw statusError(csvResponse) }
            let weeks = try FuelDataWeeks.parse(csvResponse.data)
            await cache.write(key, data: csvResponse.data)
            return weeks
        } catch {
            guard !isCancellation(error) else { throw error }
            if let hit = await cache.read(key), let saved = try? FuelDataWeeks.parse(hit.data) {
                return saved
            }
            return try bundledWeeks()
        }
    }

    private func bundledWeeks() throws -> [FuelWeek] {
        guard let url = Bundle.freePark.url(forResource: "weekly", withExtension: "csv") else {
            throw FuelDataError.missingResource("weekly.csv")
        }
        return try FuelDataWeeks.parse(try Data(contentsOf: url))
    }

    /// Checked by type, not just `Task.isCancelled`: a fake network in tests can throw
    /// `CancellationError` directly without the surrounding task ever being cancelled for real.
    private func isCancellation(_ error: Error) -> Bool { error is CancellationError || Task.isCancelled }
}

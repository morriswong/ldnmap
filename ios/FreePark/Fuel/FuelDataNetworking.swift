import Foundation

/// One HTTP GET for fuel mode, abstracted so tests can fake the network. Mirrors
/// `ParkingNetworking`'s shape but kept separate on purpose: fuel's first answer after a quiet
/// spell can take up to a minute, far longer than the parking session allows, so it needs its own
/// `URLSession` rather than sharing one.
protocol FuelNetworking: Sendable {
    func fetchData(_ url: URL) async throws -> FuelHTTPResponse
}

struct FuelHTTPResponse: Sendable {
    let data: Data
    let statusCode: Int
}

/// The real network, used outside tests.
struct URLSessionFuelNetworking: FuelNetworking {
    /// No URL cache, like the parking session, but a much longer request timeout: the site's
    /// first answer after a quiet spell can take up to a minute.
    /// One each, or a second try would join the first one's dead connection.
    private static func session() -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForRequest = 65
        return URLSession(configuration: c)
    }

    func fetchData(_ url: URL) async throws -> FuelHTTPResponse {
        let session = Self.session()
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse else { throw FuelDataError.badResponse }
        return FuelHTTPResponse(data: data, statusCode: http.statusCode)
    }
}

enum FuelDataError: Error, Equatable {
    case badResponse
    case httpStatus(Int)
    /// The body's own `{"error": "..."}` message.
    case serverError(String)
    /// A 200 with no stations (e.g. the site's `{"enabled": true}` check reply): never "no
    /// stations near you".
    case noStations
    case decode
    case missingResource(String)
    /// A government API pointed somewhere other than its own asset host.
    case badHost(String?)
}

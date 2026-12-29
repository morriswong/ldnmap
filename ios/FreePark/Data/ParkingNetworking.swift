import Foundation

/// One HTTP GET, abstracted so tests can fake the network. `ParkingStore` never touches
/// `URLSession` directly.
protocol ParkingNetworking: Sendable {
    func fetchData(_ url: URL) async throws -> ParkingResponse
}

struct ParkingResponse: Sendable {
    let data: Data
    let statusCode: Int
    let contentType: String?
}

/// The real network, used outside tests.
struct URLSessionParkingNetworking: ParkingNetworking {
    /// No URL cache: the site marks its data as good for a year, so URLSession would keep answering
    /// with old streets. ParkingDiskCache decides what's fresh. No cookies are kept either.
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForRequest = 20
        return URLSession(configuration: c)
    }()

    func fetchData(_ url: URL) async throws -> ParkingResponse {
        let (data, response) = try await Self.session.data(from: url)
        guard let http = response as? HTTPURLResponse else { throw ParkingDataError.badResponse }
        return ParkingResponse(data: data, statusCode: http.statusCode,
                                contentType: http.value(forHTTPHeaderField: "Content-Type"))
    }
}

enum ParkingDataError: Error, Equatable {
    case badResponse
    case httpStatus(Int)
    /// The site answered a missing path with `index.html` at status 200 (Cloudflare Pages'
    /// catch-all): never mistake that for "no streets here".
    case wrongContentType(String?)
    case decode
    case missingResource(String)
    /// `streets(in:)` lost this many of the tiles it needed; the ones that did load stayed cached.
    case tileFetchFailed(Int)
}

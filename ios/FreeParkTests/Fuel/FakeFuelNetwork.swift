import Foundation

/// A canned answer for one URL, for `FuelStore` tests. Separate from `FakeParkingNetwork`: fuel
/// needs to script arbitrary status codes (a 4xx/5xx with a JSON error body), which that fake
/// always answers 200.
actor FakeFuelNetwork: FuelNetworking {
    enum Answer {
        case json(Data, status: Int = 200)
        case failure(Error)
    }

    private var queued: [String: [Answer]] = [:]
    private(set) var calls: [String] = []

    func set(_ url: URL, _ answers: [Answer]) { queued[url.absoluteString] = answers }
    func set(_ url: URL, json object: Any, status: Int = 200) {
        set(url, [.json(try! JSONSerialization.data(withJSONObject: object), status: status)])
    }
    func set(_ url: URL, data: Data, status: Int = 200) { set(url, [.json(data, status: status)]) }

    func callCount(_ url: URL) -> Int { calls.filter { $0 == url.absoluteString }.count }

    func fetchData(_ url: URL) async throws -> FuelHTTPResponse {
        calls.append(url.absoluteString)
        guard var list = queued[url.absoluteString], !list.isEmpty else { throw Offline() }
        let answer = list.count > 1 ? list.removeFirst() : list[0]
        queued[url.absoluteString] = list
        switch answer {
        case .json(let data, let status): return FuelHTTPResponse(data: data, statusCode: status)
        case .failure(let error): throw error
        }
    }

    struct Offline: Error {}
}

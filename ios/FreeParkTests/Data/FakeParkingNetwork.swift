import Foundation

/// A canned answer for one URL. `queued` holds one or more; each call consumes the next, the last
/// one repeating for any call past the end, so a test can script "fails once, then succeeds".
actor FakeParkingNetwork: ParkingNetworking {
    enum Answer {
        case json(Data)
        case html                       // the site's 200-with-index.html for a missing path
        case failure(Error)
    }

    struct Offline: Error {}

    private var queued: [String: [Answer]] = [:]
    private(set) var calls: [String] = []
    private var held: [CheckedContinuation<Void, Never>]?

    /// From here on nothing answers until `release()`, as on a weak signal.
    func hold() { held = [] }
    func release() { let waiting = held ?? []; held = nil; waiting.forEach { $0.resume() } }

    func set(_ url: URL, _ answers: [Answer]) { queued[url.absoluteString] = answers }
    func set(_ url: URL, json object: Any) { set(url, [.json(try! JSONSerialization.data(withJSONObject: object))]) }

    func callCount(_ url: URL) -> Int { calls.filter { $0 == url.absoluteString }.count }

    func fetchData(_ url: URL) async throws -> ParkingResponse {
        calls.append(url.absoluteString)
        if held != nil { await withCheckedContinuation { held?.append($0) } }
        guard var list = queued[url.absoluteString], !list.isEmpty else {
            throw Offline()
        }
        let answer = list.count > 1 ? list.removeFirst() : list[0]
        queued[url.absoluteString] = list
        switch answer {
        case .json(let data):
            return ParkingResponse(data: data, statusCode: 200, contentType: "application/json")
        case .html:
            return ParkingResponse(data: Data("<!doctype html><title>FreePark LDN</title>".utf8),
                                    statusCode: 200, contentType: "text/html; charset=utf-8")
        case .failure(let error):
            throw error
        }
    }
}

/// A mutable clock the disk cache can be handed, so a test can jump "now" forward without waiting.
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date: Date
    init(_ date: Date = Date(timeIntervalSince1970: 1_700_000_000)) { self.date = date }
    func now() -> Date { lock.lock(); defer { lock.unlock() }; return date }
    func advance(by seconds: TimeInterval) { lock.lock(); date = date.addingTimeInterval(seconds); lock.unlock() }
}

/// A fresh temp folder per test, removed afterwards.
func makeTempCacheFolder() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("ParkingDataTests-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

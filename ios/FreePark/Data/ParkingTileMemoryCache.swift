import Foundation

/// Decoded tiles in memory, bounded so panning around (and back over) one area stays cheap.
/// Concurrent askers for the same tile share one in-flight fetch instead of firing it twice.
actor ParkingTileMemoryCache {
    private var store: [String: [StreetFeature]] = [:]
    private var order: [String] = []   // oldest first
    private var inflight: [String: Task<[StreetFeature], Error>] = [:]
    private let limit: Int

    init(limit: Int = 48) { self.limit = limit }

    /// Returns the cached value for `key`, or runs `fetch` once (shared with any other caller
    /// already waiting on the same key) and remembers the result.
    func resolve(_ key: String, fetch: @escaping @Sendable () async throws -> [StreetFeature]) async throws -> [StreetFeature] {
        if let cached = store[key] { touch(key); return cached }
        if let running = inflight[key] { return try await running.value }
        let task = Task { try await fetch() }
        inflight[key] = task
        do {
            let value = try await task.value
            inflight[key] = nil
            put(key, value)
            return value
        } catch {
            inflight[key] = nil
            throw error
        }
    }

    private func put(_ key: String, _ value: [StreetFeature]) {
        if store[key] == nil { order.append(key) } else { touch(key) }
        store[key] = value
        while order.count > limit {
            store.removeValue(forKey: order.removeFirst())
        }
    }

    private func touch(_ key: String) {
        guard let i = order.firstIndex(of: key) else { return }
        order.remove(at: i)
        order.append(key)
    }
}

import Foundation

/// Runs `transform` over `items` with at most `limit` running at once, in `items`' order in the
/// result (each outcome kept, success or failure, so a caller can tell which items failed).
/// Stops starting new work once the surrounding task is cancelled, and cancels what's still
/// running; work already finished is kept.
func mapLimited<T: Sendable, R: Sendable>(
    _ items: [T], limit: Int, _ transform: @escaping @Sendable (T) async throws -> R
) async -> [Result<R, Error>] {
    guard !items.isEmpty else { return [] }
    var results = [Result<R, Error>?](repeating: nil, count: items.count)
    await withTaskGroup(of: (Int, Result<R, Error>).self) { group in
        var next = 0
        func addNext() {
            guard next < items.count, !Task.isCancelled else { return }
            let i = next; next += 1
            let item = items[i]
            group.addTask {
                do { return (i, .success(try await transform(item))) }
                catch { return (i, .failure(error)) }
            }
        }
        for _ in 0..<min(limit, items.count) { addNext() }
        while let (i, outcome) = await group.next() {
            results[i] = outcome
            addNext()
        }
    }
    return results.map { $0 ?? .failure(CancellationError()) }
}

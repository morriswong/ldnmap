import Foundation

/// Caches one GET's raw body on disk, keyed by a caller-chosen string, so fuel mode still has
/// something to show (marked stale) when the network is down. Deliberately separate from
/// `ParkingDiskCache`: fuel's staleness rules are its own (a saved price list is good for three
/// days; a saved week list for any age, since the bundle is the last resort there) rather than one
/// shared freshness table, so callers read the age back and decide for themselves.
///
/// Like `ParkingDiskCache`, a key's data and save time are separate files written with
/// `Data.write(options: .atomic)`, so a reader never sees one half-written.
actor FuelDiskCache {
    struct Hit { let data: Data; let age: TimeInterval }

    private let folder: URL
    private let now: @Sendable () -> Date
    private let fm = FileManager.default

    init(folder: URL, now: @escaping @Sendable () -> Date = { Date() }) {
        self.folder = folder
        self.now = now
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// `nil` when nothing is cached. A present but unreadable timestamp counts as infinitely old
    /// rather than failing the read: the bytes are still worth serving as a last resort.
    func read(_ key: String) -> Hit? {
        guard let data = try? Data(contentsOf: fileURL(key, ext: "data")) else { return nil }
        let savedAt = readSavedAt(key) ?? .distantPast
        return Hit(data: data, age: now().timeIntervalSince(savedAt))
    }

    func write(_ key: String, data: Data) {
        do {
            try data.write(to: fileURL(key, ext: "data"), options: .atomic)
            let stamp = String(now().timeIntervalSince1970)
            try Data(stamp.utf8).write(to: fileURL(key, ext: "meta"), options: .atomic)
        } catch {
            // Best-effort: a cache write failing (e.g. disk full) shouldn't fail the caller's fetch.
        }
    }

    private func readSavedAt(_ key: String) -> Date? {
        guard let d = try? Data(contentsOf: fileURL(key, ext: "meta")),
              let s = String(data: d, encoding: .utf8),
              let t = TimeInterval(s) else { return nil }
        return Date(timeIntervalSince1970: t)
    }

    private func fileURL(_ key: String, ext: String) -> URL {
        let safe = key.replacingOccurrences(of: "/", with: "_")
        return folder.appendingPathComponent(safe).appendingPathExtension(ext)
    }
}

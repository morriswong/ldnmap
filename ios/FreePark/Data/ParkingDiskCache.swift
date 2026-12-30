import Foundation

/// Caches one GET's raw body on disk, keyed by a caller-chosen string. The live site sends
/// `cache-control: immutable, max-age=1 year` and relies on a `?v=` query to bust that; a plain
/// `URLSession` cache would pin old data for a year on a phone that never changes that query, so
/// this does its own staleness check instead, with its own (injectable) clock.
///
/// A key's data and the time it was saved are separate files, so a reader never sees one without
/// the other half-written: both are written with `Data.write(options: .atomic)`, which writes to a
/// temp file and renames it into place.
actor ParkingDiskCache {
    enum Freshness {
        case index   // tiles.json: revalidated about once a day
        case tile    // a street tile: refreshed after a few days

        var maxAge: TimeInterval {
            switch self {
            case .index: return 60 * 60 * 24
            case .tile: return 60 * 60 * 24 * 3
            }
        }
    }

    struct Hit { let data: Data; let savedAt: Date; let isFresh: Bool }

    private let folder: URL
    private let now: @Sendable () -> Date
    private let fm = FileManager.default

    init(folder: URL, now: @escaping @Sendable () -> Date = { Date() }) {
        self.folder = folder
        self.now = now
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// `nil` when nothing usable is cached. A present but unreadable timestamp file (corrupt, or
    /// simply absent) counts as infinitely stale rather than failing the read: the bytes are still
    /// worth serving as an offline fallback, just not as a "fresh enough, skip the network" hit.
    func read(_ key: String, freshness: Freshness) -> Hit? {
        guard let data = try? Data(contentsOf: fileURL(key, ext: "data")) else { return nil }
        let savedAt = readSavedAt(key) ?? .distantPast
        return Hit(data: data, savedAt: savedAt, isFresh: now().timeIntervalSince(savedAt) < freshness.maxAge)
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

    /// Drops a key whose cached bytes turned out not to decode, so the next call treats it as a
    /// miss and refetches instead of serving the same corrupt bytes again.
    func invalidate(_ key: String) {
        try? fm.removeItem(at: fileURL(key, ext: "data"))
        try? fm.removeItem(at: fileURL(key, ext: "meta"))
    }

    private func readSavedAt(_ key: String) -> Date? {
        guard let d = try? Data(contentsOf: fileURL(key, ext: "meta")),
              let s = String(data: d, encoding: .utf8),
              let t = TimeInterval(s) else { return nil }
        return Date(timeIntervalSince1970: t)
    }

    // Keys are tile/index names ("hf/t/-10_5150", "tiles"): turned into a filename by swapping out
    // path separators, rather than hashed, so the cache folder reads sensibly while debugging.
    private func fileURL(_ key: String, ext: String) -> URL {
        let safe = key.replacingOccurrences(of: "/", with: "_")
        return folder.appendingPathComponent(safe).appendingPathExtension(ext)
    }
}

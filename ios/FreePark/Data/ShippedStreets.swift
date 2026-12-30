import Foundation

/// The street tiles that come with the app, for all of London (tools/build_app_streets.py), so the map never waits for a
/// download. They go with the rules, zones and other streets of the same version of the app, so they're always used: a newer
/// tile from the website could name a rule the app hasn't got, or leave out a street that no other file here has.
struct ShippedStreets: Sendable {
    /// A tile or the index by its key in `ParkingDiskCache`: "hf/t/-15_5149", "tiles"; or a tile of the streets no council's
    /// data has, "o/t/-15_5149". nil: not one that came with the app.
    let read: @Sendable (_ key: String) -> Data?

    static let inApp: ShippedStreets? = Bundle.freePark.url(forResource: "streets", withExtension: nil).flatMap(ShippedStreets.init(folder:))

    init(read: @escaping @Sendable (String) -> Data?) { self.read = read }

    init?(folder: URL) {
        guard FileManager.default.fileExists(atPath: folder.appendingPathComponent("tiles.z").path) else { return nil }
        self.init { key in
            let name = key.replacingOccurrences(of: "/t/", with: "_") + ".z"
            guard let packed = try? Data(contentsOf: folder.appendingPathComponent(name)) else { return nil }
            return try? (packed as NSData).decompressed(using: .zlib) as Data
        }
    }
}

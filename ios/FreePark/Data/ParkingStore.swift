import CoreLocation
import Foundation

/// The real `ParkingDataProviding`: zones and the congestion zone come from the app bundle
/// (zones.geojson, ccz.geojson — see Resources.swift); street tiles come from the live site
/// (data/parking/README.md, tools/tile_parking.py) and are cached on disk (ParkingDiskCache)
/// since the site's own year-long HTTP cache would otherwise pin old data on the phone.
final class ParkingStore: ParkingDataProviding, @unchecked Sendable {
    static let liveBaseURL = URL(string: "https://freeparkldn.pages.dev/data/parking/")!

    private static let defaultCacheFolder: URL = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("ParkingData", isDirectory: true)
    }()

    private let network: ParkingNetworking
    private let cache: ParkingDiskCache
    private let tileMemory: ParkingTileMemoryCache
    private let baseURL: URL
    private let tileConcurrency: Int

    /// Everything that can vary is injectable: the network, the cache folder, the clock the cache
    /// judges freshness by, which site to hit, and how many tiles to fetch at once.
    init(network: ParkingNetworking = URLSessionParkingNetworking(),
         cacheFolder: URL = ParkingStore.defaultCacheFolder,
         now: @escaping @Sendable () -> Date = { Date() },
         baseURL: URL = ParkingStore.liveBaseURL,
         tileConcurrency: Int = 6,
         tileMemoryLimit: Int = 48) {
        self.network = network
        self.cache = ParkingDiskCache(folder: cacheFolder, now: now)
        self.tileMemory = ParkingTileMemoryCache(limit: tileMemoryLimit)
        self.baseURL = baseURL
        self.tileConcurrency = tileConcurrency
    }

    // MARK: - Bundle (no network, no cache)

    func loadZones() async throws -> [ZoneFeature] {
        try await Task.detached(priority: .userInitiated) {
            let data = try Self.bundleData("zones", "geojson")
            return try parseZones(data)
        }.value
    }

    func loadCongestionZone() async throws -> [[[CLLocationCoordinate2D]]] {
        try await Task.detached(priority: .userInitiated) {
            let data = try Self.bundleData("ccz", "geojson")
            guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let features = obj["features"] as? [[String: Any]],
                  let first = features.first,
                  let geom = first["geometry"] as? [String: Any],
                  let type = geom["type"] as? String,
                  let coordinates = geom["coordinates"] else {
                throw ParkingDataError.decode
            }
            return try polygonsFrom(type: type, coordinates: coordinates)
        }.value
    }

    private static func bundleData(_ name: String, _ ext: String) throws -> Data {
        guard let url = Bundle.freePark.url(forResource: name, withExtension: ext) else {
            throw ParkingDataError.missingResource("\(name).\(ext)")
        }
        return try Data(contentsOf: url)
    }

    func bays(in box: GeoBox) async -> [BayFeature] { await BayStore.shared.bays(in: box) }

    // MARK: - Street tiles (network + disk cache)

    func streets(in box: GeoBox) async throws -> [StreetFeature] {
        let index = try await loadTileIndex()
        let keys = tileKeys(for: box, index: index)
        guard !keys.isEmpty else { return [] }

        var pairs: [(borough: String, key: String)] = []
        for (borough, boroughKeys) in index.boroughKeys {
            for k in keys where boroughKeys.contains(k) {
                pairs.append((borough, k))
            }
        }
        guard !pairs.isEmpty else { return [] }

        let outcomes = await mapLimited(pairs, limit: tileConcurrency) { pair in
            try await self.fetchTile(borough: pair.borough, key: pair.key)
        }

        var merged: [StreetFeature] = []
        var seen = Set<String>()
        var failures = 0
        for outcome in outcomes {
            switch outcome {
            case .success(let streets):
                for s in streets where !seen.contains(s.id) {
                    seen.insert(s.id)
                    merged.append(s)
                }
            case .failure:
                failures += 1
            }
        }
        // Tiles that did load are already in `tileMemory` (and on disk) by the time we get here,
        // so throwing here doesn't lose them: a retry over the same or an overlapping box only
        // asks the network for the tiles that failed.
        if failures > 0 { throw ParkingDataError.tileFetchFailed(failures) }
        return merged
    }

    private func fetchTile(borough: String, key: String) async throws -> [StreetFeature] {
        let cacheKey = "\(borough)/t/\(key)"
        return try await tileMemory.resolve(cacheKey) { [self] in
            let url = baseURL.appendingPathComponent("\(borough)/t/\(key).json")
            return try await fetchCachedDecoding(url: url, key: cacheKey, freshness: .tile) { data in
                try parseStreets(data, borough: borough)
            }
        }
    }

    private func loadTileIndex() async throws -> ParkingTileIndex {
        let url = baseURL.appendingPathComponent("tiles.json")
        return try await fetchCachedDecoding(url: url, key: "tiles", freshness: .index) { data in
            try parseTileIndex(data)
        }
    }

    /// One cached GET: a fresh cache hit is used without touching the network at all; a stale or
    /// missing one goes to the network, falling back to whatever is cached (stale or not) if the
    /// network fails, answers with the wrong status/content type (the site's 200-with-index.html
    /// for a path that doesn't exist), or its bytes don't decode. A cached file that turns out not
    /// to decode is dropped and, on the network path, retried once against a clean fetch.
    private func fetchCachedDecoding<T: Sendable>(
        url: URL, key: String, freshness: ParkingDiskCache.Freshness,
        decode: @escaping @Sendable (Data) throws -> T
    ) async throws -> T {
        if let hit = await cache.read(key, freshness: freshness) {
            if let value = try? decode(hit.data) {
                if hit.isFresh { return value }
                // Stale but usable: keep it as the fallback below and still try the network first.
            } else {
                await cache.invalidate(key)
            }
        }
        do {
            let response = try await network.fetchData(url)
            try Self.checkJSON(response)
            let value = try decode(response.data)
            await cache.write(key, data: response.data)
            return value
        } catch {
            if let hit = await cache.read(key, freshness: freshness), let value = try? decode(hit.data) {
                return value
            }
            throw error
        }
    }

    private static func checkJSON(_ r: ParkingResponse) throws {
        guard r.statusCode == 200 else { throw ParkingDataError.httpStatus(r.statusCode) }
        guard let ct = r.contentType?.lowercased(), ct.contains("json") else {
            throw ParkingDataError.wrongContentType(r.contentType)
        }
    }
}

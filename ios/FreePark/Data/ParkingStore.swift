import CoreLocation
import Foundation

/// The real `ParkingDataProviding`: zones and the congestion zone come from the app bundle
/// (zones.geojson, ccz.geojson — see Resources.swift), and so do the street tiles (ShippedStreets). Without those, or for one
/// that can't be read, tiles come from the live site (data/parking/README.md, tools/tile_parking.py) and are cached on disk
/// (ParkingDiskCache), since the site's own year-long HTTP cache would otherwise pin old data on the phone. The copy on the phone
/// is always used straight away, however old, so weak signal never leaves the map without streets;
/// an old one is fetched again behind it (TileRefresher).
final class ParkingStore: ParkingDataProviding, @unchecked Sendable {
    static let liveBaseURL = URL(string: "https://freeparkldn.pages.dev/data/parking/")!

    private static let defaultCacheFolder: URL = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("ParkingData", isDirectory: true)
    }()

    private let network: ParkingNetworking
    private let cache: ParkingDiskCache
    private let tileMemory: ParkingTileMemoryCache
    private let bundleFeatures = BundleFeatureCache()
    private let bundleData: @Sendable (_ name: String, _ ext: String) throws -> Data
    private let baseURL: URL
    private let tileConcurrency: Int
    private let now: @Sendable () -> Date
    private let refresher = TileRefresher()
    private let shipped: ShippedStreets?

    /// Everything that can vary is injectable: the network, the cache folder, the clock the cache
    /// judges freshness by, which site to hit, how many tiles to fetch at once, and (for a test
    /// counting how often it's asked) how the bundle's own GeoJSON is read.
    init(network: ParkingNetworking = URLSessionParkingNetworking(),
         cacheFolder: URL = ParkingStore.defaultCacheFolder,
         now: @escaping @Sendable () -> Date = { Date() },
         baseURL: URL = ParkingStore.liveBaseURL,
         tileConcurrency: Int = 6,
         tileMemoryLimit: Int = 48,
         shipped: ShippedStreets? = nil,
         bundleData: @escaping @Sendable (_ name: String, _ ext: String) throws -> Data = ParkingStore.readBundleData) {
        self.network = network
        self.cache = ParkingDiskCache(folder: cacheFolder, now: now)
        self.tileMemory = ParkingTileMemoryCache(limit: tileMemoryLimit)
        self.bundleData = bundleData
        self.baseURL = baseURL
        self.tileConcurrency = tileConcurrency
        self.now = now
        self.shipped = shipped
    }

    // MARK: - Bundle (no network; parsed once per store and kept — AppModel loads zones on launch
    // and ParkedModel loads them again for "I parked here", and both load no further than this).

    func loadZones() async throws -> [ZoneFeature] {
        let bundleData = self.bundleData
        return try await bundleFeatures.zones {
            try await Task.detached(priority: .userInitiated) {
                let data = try bundleData("zones", "geojson")
                return try parseZones(data)
            }.value
        }
    }

    func loadCongestionZone() async throws -> [[[CLLocationCoordinate2D]]] {
        let bundleData = self.bundleData
        return try await bundleFeatures.congestionZone {
            try await Task.detached(priority: .userInitiated) {
                let data = try bundleData("ccz", "geojson")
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
    }

    private static let readBundleData: @Sendable (_ name: String, _ ext: String) throws -> Data = { name, ext in
        guard let url = Bundle.freePark.url(forResource: name, withExtension: ext) else {
            throw ParkingDataError.missingResource("\(name).\(ext)")
        }
        return try Data(contentsOf: url)
    }

    func bays(in box: GeoBox) async -> [BayFeature] { await BayStore.shared.bays(in: box) }

    // MARK: - Street tiles (network + disk cache)

    /// Every street in `box`, once its tiles are all in. Tiles that failed don't take the rest with them: the
    /// `StreetsIncomplete` thrown has what did load, and asking again only fetches what's missing.
    func streets(in box: GeoBox) async throws -> [StreetFeature] {
        for try await update in streetUpdates(in: box) where update.isComplete {
            if update.missing > 0 { throw StreetsIncomplete(streets: update.streets, missing: update.missing) }
            return update.streets
        }
        throw CancellationError()
    }

    /// The streets in `box` as they arrive: at once when they're all on the phone, otherwise a few times a second
    /// until they're in. One more follows if a newer copy of an old tile turns out to be different; when it's the
    /// same, nothing does, so the map isn't drawn again for nothing. Throws only when it can't tell which tiles there are.
    func streetUpdates(in box: GeoBox) -> AsyncThrowingStream<StreetsUpdate, Error> {
        AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let work = Task {
                do {
                    try await self.load(box) { continuation.yield($0) }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            // Tiles already on their way still arrive and are kept: only the telling stops.
            continuation.onTermination = { _ in work.cancel() }
        }
    }

    private func load(_ box: GeoBox, tell: @escaping @Sendable (StreetsUpdate) -> Void) async throws {
        let index = try await loadTileIndex()
        let keys = tileKeys(for: box, index: index)
        var wanted: [(at: Int, borough: String, key: String)] = []
        for (borough, boroughKeys) in index.boroughKeys {
            for k in keys where boroughKeys.contains(k) { wanted.append((wanted.count, borough, k)) }
        }

        let arrived = ArrivedTiles()
        // After the councils' own streets, so where both have one, a tap finds the council's.
        for (i, key) in keys.enumerated() { await arrived.add(await otherStreets(key), at: wanted.count + i) }
        let ticker = Task {
            while (try? await Task.sleep(nanoseconds: 250_000_000)) != nil {
                if let streets = await arrived.new() { tell(StreetsUpdate(streets: streets, missing: 0, isComplete: false)) }
            }
        }
        let outcomes = await mapLimited(wanted, limit: tileConcurrency) { tile -> Task<Bool, Never>? in
            let (streets, refresh) = try await self.fetchTile(borough: tile.borough, key: tile.key)
            await arrived.add(streets, at: tile.at)
            return refresh
        }
        ticker.cancel()
        await ticker.value     // so nothing it has in hand can land after the whole lot
        try Task.checkCancellation()
        var missing = 0, refreshes: [(at: Int, task: Task<Bool, Never>)] = []
        for (i, outcome) in outcomes.enumerated() {
            switch outcome {
            case .success(let task): if let task { refreshes.append((i, task)) }
            case .failure: missing += 1
            }
        }
        tell(StreetsUpdate(streets: await arrived.all, missing: missing, isComplete: true))

        // All of them, then one update: a mix of old and new tiles is on show for as short a time as possible.
        var isChanged = false
        for (i, task) in refreshes where await task.value {
            guard let (streets, _) = try? await fetchTile(borough: wanted[i].borough, key: wanted[i].key) else { continue }
            await arrived.add(streets, at: i)
            isChanged = true
        }
        if isChanged { tell(StreetsUpdate(streets: await arrived.all, missing: missing, isComplete: true)) }
    }

    /// The streets around here that no council's data has. They only come with the app.
    private func otherStreets(_ key: String) async -> [StreetFeature] {
        guard let shipped else { return [] }
        return (try? await tileMemory.resolve("o/t/\(key)") {
            guard let data = shipped.read("o/t/\(key)") else { return [] }     // a tile with none
            return try parseOtherStreets(data, key: key)
        }) ?? []
    }

    /// The tile, and, when it's an old copy, the fetch of a newer one: true if that's different. By then it's saved,
    /// so asking again gets it.
    private func fetchTile(borough: String, key: String) async throws -> ([StreetFeature], Task<Bool, Never>?) {
        let cacheKey = "\(borough)/t/\(key)"
        let url = baseURL.appendingPathComponent("\(borough)/t/\(key).json")
        let decode: @Sendable (Data) throws -> [StreetFeature] = { try parseStreets($0, borough: borough) }
        // Numbered, so the memory never answers with a copy that has since been replaced.
        let version = await refresher.version(of: cacheKey)
        let streets = try await tileMemory.resolve("\(cacheKey)#\(version)") { [self] in
            try await fetchCachedDecoding(url: url, key: cacheKey, freshness: .tile, decode: decode)
        }
        return (streets, await refreshIfOld(url: url, key: cacheKey, decode: decode))
    }

    private func loadTileIndex() async throws -> ParkingTileIndex {
        let url = baseURL.appendingPathComponent("tiles.json")
        let index = try await fetchCachedDecoding(url: url, key: "tiles", freshness: .index, decode: { try parseTileIndex($0) })
        _ = await refreshIfOld(url: url, key: "tiles", decode: { try parseTileIndex($0) })     // a new one is used from the next move on
        return index
    }

    /// The copy to use: the one that came with the app, which is never old, or else one saved from the website.
    private func newest(_ key: String, freshness: ParkingDiskCache.Freshness) async -> ParkingDiskCache.Hit? {
        if let data = shipped?.read(key) { return .init(data: data, savedAt: now(), isFresh: true) }
        return await cache.read(key, freshness: freshness)
    }

    /// One cached GET: whatever is on the phone is used without waiting for the network, and noted as old if it is. Only with
    /// nothing there, or a file that doesn't decode (dropped), does the caller wait. An answer with the wrong status or
    /// content type (the site's 200-with-index.html for a path that doesn't exist) is an error, never kept.
    private func fetchCachedDecoding<T: Sendable>(
        url: URL, key: String, freshness: ParkingDiskCache.Freshness,
        decode: @escaping @Sendable (Data) throws -> T
    ) async throws -> T {
        if let hit = await newest(key, freshness: freshness) {
            if let value = try? decode(hit.data) {
                if !hit.isFresh { await refresher.isOld(key) }
                return value
            }
            await cache.invalidate(key)
        }
        let response = try await network.fetchData(url)
        try Self.checkJSON(response)
        let value = try decode(response.data)
        await cache.write(key, data: response.data)
        return value
    }

    /// Starts, or joins, the fetch of a newer copy of something old. nil when what's saved is new enough.
    private func refreshIfOld<T: Sendable>(url: URL, key: String, decode: @escaping @Sendable (Data) throws -> T) async -> Task<Bool, Never>? {
        await refresher.refresh(key, now: now()) { [self] in
            guard let response = try? await network.fetchData(url), (try? Self.checkJSON(response)) != nil else { return .failed }
            let isSame = await newest(key, freshness: .tile)?.data == response.data
            guard isSame || (try? decode(response.data)) != nil else { return .failed }
            await cache.write(key, data: response.data)     // the same bytes too: it's their date that's new
            return isSame ? .same : .changed
        }
    }

    private static func checkJSON(_ r: ParkingResponse) throws {
        guard r.statusCode == 200 else { throw ParkingDataError.httpStatus(r.statusCode) }
        guard let ct = r.contentType?.lowercased(), ct.contains("json") else {
            throw ParkingDataError.wrongContentType(r.contentType)
        }
    }
}

/// The streets loaded so far for one part of the map.
struct StreetsUpdate: Sendable {
    let streets: [StreetFeature]
    /// Tiles that couldn't be loaded: streets there aren't shown, which mustn't look like "no restrictions".
    let missing: Int
    /// Every tile has loaded or failed.
    let isComplete: Bool
}

/// Some tiles couldn't be loaded; `streets` is what the others hold.
struct StreetsIncomplete: Error {
    let streets: [StreetFeature]
    let missing: Int
}

/// The tiles of one load as they come in, in any order.
private actor ArrivedTiles {
    private var tiles: [Int: [StreetFeature]] = [:]
    private var hasNew = false

    func add(_ streets: [StreetFeature], at i: Int) { tiles[i] = streets; hasNew = true }

    /// nil when nothing has arrived since the last call.
    func new() -> [StreetFeature]? {
        guard hasNew else { return nil }
        return all
    }

    /// Each street once: one that crosses into another tile is in both.
    var all: [StreetFeature] {
        hasNew = false
        var seen = Set<String>()
        return tiles.sorted { $0.key < $1.key }.flatMap(\.value).filter { seen.insert($0.id).inserted }
    }
}

/// Fetches newer copies of old tiles behind the ones on show: each once at a time, however many ask, and after a
/// failure not again for a minute, so panning about offline doesn't keep trying.
private actor TileRefresher {
    enum Outcome { case changed, same, failed }
    private var old: Set<String> = []
    private var running: [String: Task<Bool, Never>] = [:]
    private var triedAt: [String: Date] = [:]
    private var versions: [String: Int] = [:]

    func version(of key: String) -> Int { versions[key] ?? 0 }
    func isOld(_ key: String) { old.insert(key) }

    func refresh(_ key: String, now: Date, _ fetch: @escaping @Sendable () async -> Outcome) -> Task<Bool, Never>? {
        if let task = running[key] { return task }
        guard old.contains(key) else { return nil }
        if let last = triedAt[key], now.timeIntervalSince(last) < 60 { return nil }
        triedAt[key] = now
        let task = Task(priority: .utility) { self.finish(key, await fetch()) }
        running[key] = task
        return task
    }

    private func finish(_ key: String, _ outcome: Outcome) -> Bool {
        running[key] = nil
        if outcome != .failed { old.remove(key) }
        if outcome == .changed { versions[key, default: 0] += 1 }
        return outcome == .changed
    }
}

/// Keeps the one parse of zones.geojson and ccz.geojson a `ParkingStore` ever needs to do: both are
/// fixed for the life of the process, bundled with the app, and more than one caller can ask for
/// them in a session (the map on launch, a parked car's rules worked out before the map is even
/// shown). A concurrent second caller shares the first's in-flight parse rather than starting its own.
private actor BundleFeatureCache {
    private var zonesTask: Task<[ZoneFeature], Error>?
    private var congestionZoneTask: Task<[[[CLLocationCoordinate2D]]], Error>?

    func zones(_ load: @escaping @Sendable () async throws -> [ZoneFeature]) async throws -> [ZoneFeature] {
        if let zonesTask { return try await zonesTask.value }
        let task = Task { try await load() }
        zonesTask = task
        do { return try await task.value } catch { zonesTask = nil; throw error }
    }

    func congestionZone(_ load: @escaping @Sendable () async throws -> [[[CLLocationCoordinate2D]]]) async throws -> [[[CLLocationCoordinate2D]]] {
        if let congestionZoneTask { return try await congestionZoneTask.value }
        let task = Task { try await load() }
        congestionZoneTask = task
        do { return try await task.value } catch { congestionZoneTask = nil; throw error }
    }
}

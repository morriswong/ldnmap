import CoreLocation
import Foundation

/// One parking bay or yellow line, with what its own sign should say. Only what the council's data gives is
/// filled in: a missing max stay means "not in the data", never "no limit".
struct BayFeature: Identifiable, @unchecked Sendable {
    let id: Int
    let borough: String
    let kind: String            // see `names` below, and tools/build_bays.py
    let ruleKey: String?        // nil: a kind that's never for ordinary parking
    let street: String?
    let zone: String?
    let hours: String?
    let maxStayMin: Int?
    let noReturnMin: Int?
    let price: String?
    let payCode: String?
    let text: String?
    let asOf: String?
    let source: String
    let lines: [[CLLocationCoordinate2D]]
    let box: GeoBox
    /// The driver's own permit is good here.
    var isCovered = false
    /// What its colour goes by.
    var colourRule: String? { isCovered ? ruleKey.map(PermitCover.marked) : ruleKey }
    func covered(by permit: PermitZone?) -> BayFeature { var bay = self; bay.isCovered = permit?.covers(self) ?? false; return bay }

    var isLine: Bool { ["single_yellow", "double_yellow", "red", "no_stopping"].contains(kind) }
    /// Ordinary cars may use it, at some time of day.
    var takesCars: Bool { ["paid", "shared", "permit", "free", "limited"].contains(kind) }
    var centre: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: (box.south + box.north) / 2, longitude: (box.west + box.east) / 2)
    }

    static let names = [
        "paid": "Pay to park", "shared": "Pay or permit", "permit": "Permit holders", "free": "Free parking",
        "limited": "Free, time limited", "disabled": "Blue Badge", "loading": "Loading", "motorcycle": "Motorcycles",
        "ev": "Electric car charging", "carclub": "Car club", "taxi": "Taxis", "bus": "Buses", "other": "Special use",
        "single_yellow": "Single yellow line", "double_yellow": "Double yellow line", "red": "Red route",
        "no_stopping": "No stopping",
    ]
    var name: String { Self.names[kind] ?? "Special use" }

    /// The bay's colour, from its rule's status (parking-rules.js) at the chosen time.
    func status(_ statuses: [String: ParkingStatus]) -> ParkingStatus {
        switch kind {
        case "double_yellow", "red", "no_stopping": return .tfl
        case "single_yellow":
            let s = ruleKey.flatMap { statuses[$0] } ?? .unknown
            return s == .ctrl ? .tfl : s
        default:
            guard let colourRule else { return .reserved }
            return statuses[colourRule] ?? .unknown
        }
    }
}

struct BaySource: Decodable, Sendable, Identifiable {
    let name: String?, url: String?, publisher: String?, licence: String?, asOf: String?
    var id: String { (url ?? "") + (name ?? "") }
}

/// The bays bundled with the app (data/bays, made by tools/build_bays.py), read a tile at a time.
actor BayStore {
    static let shared = BayStore()

    struct Index: Decodable, Sendable {
        let lng, lat: Double
        let sources: [String: BaySource]
        let covered: [String: [Int]]
        let complete: Set<String>
        let tiles: Set<String>
    }

    static let folder = Bundle.freePark.url(forResource: "bays", withExtension: nil)
    static let index: Index? = folder.flatMap { try? Data(contentsOf: $0.appendingPathComponent("index.json")) }
        .flatMap { try? JSONDecoder().decode(Index.self, from: $0) }
    /// Ids of street pieces whose bays are known: their zone's colour is left out where bays show.
    static let coveredStreets: Set<String> = Set((index?.covered ?? [:]).flatMap { b, ns in ns.map { "\(b):\($0)" } })

    /// Where bays are known, a street's zone colour would contradict them, or promise bays that aren't there. Close in the
    /// bays show instead of the street; further out it's coloured by its own bays (`AppModel.bayStatuses(on:)`).
    static func hidesZoneColour(_ s: StreetFeature) -> Bool {
        !s.isRedRoute && s.noZone == nil && (coveredStreets.contains(s.id) || index?.complete.contains(s.borough) == true)
    }

    /// Every street's bays are known here, not just some.
    static func knowsBays(in borough: String) -> Bool { index?.complete.contains(borough) == true }

    private var loaded: [String: [BayFeature]] = [:]

    func bays(in box: GeoBox) -> [BayFeature] {
        guard let index = Self.index, let folder = Self.folder else { return [] }
        if loaded.count > 40 { loaded = [:] }
        var seen = Set<Int>(), out: [BayFeature] = []
        for x in Int((box.west / index.lng).rounded(.down))...Int((box.east / index.lng).rounded(.down)) {
            for y in Int((box.south / index.lat).rounded(.down))...Int((box.north / index.lat).rounded(.down)) {
                let key = "\(x)_\(y)"
                guard index.tiles.contains(key) else { continue }
                if loaded[key] == nil {
                    let rows = (try? Data(contentsOf: folder.appendingPathComponent(key + ".json")))
                        .flatMap { try? JSONDecoder().decode([Row].self, from: $0) } ?? []
                    loaded[key] = rows.compactMap(\.bay)
                }
                for bay in loaded[key] ?? [] where bay.box.intersects(box) && seen.insert(bay.id).inserted { out.append(bay) }
            }
        }
        return out
    }

    private struct Row: Decodable {
        let i: Int, b: String, o: String, k: String
        let r: String?, s: String?, z: String?, h: String?, p: String?, c: String?, t: String?, d: String?
        let m: Double?, nr: Double?
        let g: [[[Double]]]

        var bay: BayFeature? {
            let lines = g.map { $0.compactMap { $0.count == 2 ? CLLocationCoordinate2D(latitude: $0[1], longitude: $0[0]) : nil } }
            let all = lines.flatMap { $0 }
            guard let first = all.first else { return nil }
            let box = all.reduce(GeoBox(west: first.longitude, south: first.latitude, east: first.longitude, north: first.latitude)) {
                GeoBox(west: min($0.west, $1.longitude), south: min($0.south, $1.latitude),
                       east: max($0.east, $1.longitude), north: max($0.north, $1.latitude))
            }
            return BayFeature(id: i, borough: b, kind: k, ruleKey: r, street: s, zone: z, hours: h, maxStayMin: m.map { Int($0) },
                              noReturnMin: nr.map { Int($0) }, price: p, payCode: c, text: t, asOf: d, source: o, lines: lines, box: box)
        }
    }
}

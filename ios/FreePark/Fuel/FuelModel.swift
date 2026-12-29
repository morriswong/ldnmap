import CoreLocation
import Foundation
import Observation

/// What the map is showing.
enum MapMode: String, CaseIterable, Sendable { case parking, fuel }

/// The fuels London's stations sell. Raw values are the website's (/api/fuel?fuel=).
enum FuelKind: String, CaseIterable, Identifiable, Sendable {
    case e10 = "E10", e5 = "E5", diesel = "B7_STANDARD", premiumDiesel = "B7_PREMIUM"
    static let key = "fuel.kind"
    var id: String { rawValue }
    var name: String {
        switch self {
        case .e10: return "Petrol"
        case .e5: return "Super petrol"
        case .diesel: return "Diesel"
        case .premiumDiesel: return "Premium diesel"
        }
    }
    /// As the pump labels it.
    var pumpLabel: String {
        switch self {
        case .e10: return "E10"
        case .e5: return "E5"
        case .diesel, .premiumDiesel: return "B7"
        }
    }
    var isDiesel: Bool { self == .diesel || self == .premiumDiesel }
}

struct FuelStation: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let brand: String?
    let address: String?
    let postcode: String?
    let borough: String?        // nil outside London
    let latitude, longitude: Double
    let pence: Double           // per litre
    /// When the station reported this price.
    let updated: Date?
    var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
}

/// One fuel's prices across London.
struct FuelPrices: Equatable, Sendable {
    let kind: FuelKind
    let stations: [FuelStation]
    /// The median price.
    let typical: Double?
    let fetched: Date?
    /// The prices may be out of date: the source couldn't be refreshed, or these are the phone's saved copy.
    let isStale: Bool
}

/// One week's UK average pump prices.
struct FuelWeek: Equatable, Sendable {
    let date: Date              // the Monday, midnight UTC
    let petrol, diesel: Double  // pence per litre
}

/// How a price compares with London's typical one.
enum FuelLevel: CaseIterable, Sendable {
    case low, typical, high
    /// Pence from the typical price that count as clearly cheaper or dearer.
    static let margin = 3.0
    init(_ pence: Double, typical: Double?) {
        guard let typical else { self = .typical; return }
        self = pence <= typical - Self.margin ? .low : pence >= typical + Self.margin ? .high : .typical
    }
}

protocol FuelDataProviding: AnyObject, Sendable {
    func prices(_ kind: FuelKind) async throws -> FuelPrices
    /// Oldest first.
    func weeks() async throws -> [FuelWeek]
}

/// Fuel mode's state. Views read it; only its methods change what's loaded.
@MainActor @Observable final class FuelModel {
    let data: FuelDataProviding
    private let now: () -> Date

    var mode = MapMode.parking
    private(set) var kind: FuelKind
    private(set) var prices: FuelPrices?
    private(set) var isLoading = false
    private(set) var error: String?
    private(set) var weeks: [FuelWeek] = []
    private(set) var isLoadingWeeks = false
    private(set) var weeksError: String?
    /// The part of the map on show.
    private(set) var box: GeoBox?
    var selectedID: String?
    var showsTrends = false

    private var seq = 0          // the newest request wins
    private var loadedAt = Date.distantPast

    init(data: FuelDataProviding, kind: FuelKind = .e10, now: @escaping () -> Date = Date.init) {
        self.data = data; self.kind = kind; self.now = now
    }

    var isOn: Bool { mode == .fuel }
    var stations: [FuelStation] { prices?.stations ?? [] }
    var selected: FuelStation? { selectedID.flatMap { id in stations.first { $0.id == id } } }
    func level(_ s: FuelStation) -> FuelLevel { FuelLevel(s.pence, typical: prices?.typical) }

    /// Stations on the visible map, cheapest first.
    var inView: [FuelStation] {
        guard let box else { return [] }
        return stations.filter { box.contains($0.coordinate) }.sorted { ($0.pence, $0.id) < ($1.pence, $1.id) }
    }

    func mapMoved(to box: GeoBox) { self.box = box }

    func show(_ mode: MapMode) async {
        self.mode = mode
        selectedID = nil
        if mode == .fuel { await refresh() }
    }

    func choose(_ kind: FuelKind) async {
        guard kind != self.kind else { return }
        self.kind = kind
        prices = nil             // never one fuel's prices under another's name
        await load()
    }

    /// Fetches again when what's shown is over ten minutes old.
    func refresh() async {
        guard prices == nil || now().timeIntervalSince(loadedAt) > 600 else { return }
        await load()
    }

    func load() async {
        seq += 1
        let mine = seq, wanted = kind
        isLoading = true; error = nil
        do {
            let found = try await data.prices(wanted)
            guard mine == seq else { return }
            prices = found; loadedAt = now()
            if let id = selectedID, !found.stations.contains(where: { $0.id == id }) { selectedID = nil }
        } catch {
            guard mine == seq else { return }
            self.error = "Couldn’t load fuel prices. Check your connection."
        }
        isLoading = false
    }

    func loadWeeks() async {
        guard weeks.isEmpty, !isLoadingWeeks else { return }
        isLoadingWeeks = true; weeksError = nil
        do { weeks = try await data.weeks() } catch { weeksError = "Couldn’t load the price history. Check your connection." }
        isLoadingWeeks = false
    }
}

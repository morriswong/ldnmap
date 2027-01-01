import CoreLocation
import Foundation

/// What a zone or street means for a driver at one moment. Raw values are `isControlled()`'s
/// in parking-rules.js, plus `tfl` (red route: no parking).
enum ParkingStatus: String, CaseIterable, Sendable {
    case ctrl, free, permit, unknown, tfl
    /// A bay that's never for ordinary parking (Blue Badge, loading, car club…).
    case reserved
}

/// A London day and time, in the form parking-rules.js takes.
struct ParkingMoment: Hashable, Sendable {
    var day: Int            // 0 = Sunday … 6 = Saturday
    var minutes: Int        // after midnight, London
    var isEventDay = false
    /// "MM-DD" on a bank holiday found from the calendar; "" for one ticked by hand; nil otherwise.
    var bankHoliday: String?
}

struct GeoBox: Hashable, Sendable {
    var west, south, east, north: Double
    func intersects(_ o: GeoBox) -> Bool {
        west <= o.east && east >= o.west && south <= o.north && north >= o.south
    }
    func contains(_ c: CLLocationCoordinate2D) -> Bool {
        c.longitude >= west && c.longitude <= east && c.latitude >= south && c.latitude <= north
    }
}

struct ZoneFeature: Identifiable, @unchecked Sendable {
    let id: Int                 // index in zones.geojson
    let borough: String
    let zone: String
    let ruleKey: String?
    /// A borough that publishes no zone boundaries: drawn as a dashed outline, never coloured.
    let isOutline: Bool
    let label: CLLocationCoordinate2D?
    /// Polygons → rings (first is the outer ring, the rest are holes) → points.
    let polygons: [[[CLLocationCoordinate2D]]]
    let box: GeoBox
}

struct StreetFeature: Identifiable, @unchecked Sendable {
    let id: String              // "<borough>:<n>"
    let borough: String
    let name: String?
    let zone: String
    let ruleKey: String
    let isRedRoute: Bool
    let roadClass: Int          // 1 main road … 5 service road
    let lines: [[CLLocationCoordinate2D]]
    let box: GeoBox
    /// Set on a street the councils' data hasn't got. Its rules aren't known, which is never the same as free.
    var noZone: NoZone? = nil

    enum NoZone: Sendable {
        case noneKnown
        /// Its council has zones that aren't on the map, so it could be in one.
        case notAllMapped
        /// No parking at any time on either side, says OpenStreetMap. Left off the map, but a tap still finds it.
        case noParking
    }
}

enum MapSelection: @unchecked Sendable, Equatable {
    case zone(ZoneFeature)
    case street(StreetFeature, at: CLLocationCoordinate2D)
    case bay(BayFeature)

    static func == (a: Self, b: Self) -> Bool {
        switch (a, b) {
        case let (.zone(x), .zone(y)): return x.id == y.id
        case let (.street(x, p), .street(y, q)):
            return x.id == y.id && p.latitude == q.latitude && p.longitude == q.longitude
        case let (.bay(x), .bay(y)): return x.id == y.id
        default: return false
        }
    }
}

/// Everything the details card shows, already worded. nil = leave that line out.
struct ParkingCard: Equatable, Sendable {
    struct Row: Equatable, Sendable { let label: String; let value: String }
    var title: String
    var subtitle: String?       // zone and borough
    var status: ParkingStatus
    var statusText: String      // "Pay to park", "Free", "Permit holders only", "Hours unknown", "Red route"
    var headline: String?       // "Free from 6:30pm", "Up to 4 hours"
    var rows: [Row]             // hours, price, max stay, pay-by-phone, notes
    var sourceURL: URL?
    var checked: String?        // when the council's page was last checked
    /// A bay's rules as its sign words them; nil for a zone, a street or a bay with no hours.
    var sign: ParkingSign?
    /// The chosen day from midnight to midnight.
    var day: [DaySpan] = []
    /// What a street's own bays are, for the ones loaded.
    var bayCounts: [BayCount] = []
    /// The driver's own permit is why it's fine to park here.
    var permitZone: String?

    /// The rows the sign and the bay strip don't already say.
    var otherRows: [Row] {
        var said: Set<String> = bayCounts.isEmpty ? [] : ["Bays shown here"]
        if let sign {
            said.formUnion(["Bay", "Line", "Hours"])
            if sign.maxStay != nil { said.insert("Max stay") }
            if sign.noReturn != nil { said.insert("No return within") }
            if sign.payCode != nil { said.insert("Pay by phone") }
        }
        return rows.filter { !said.contains($0.label) }
    }
}

struct ParkingSign: Equatable, Sendable {
    enum Symbol: Equatable, Sendable { case parking, noWaiting, named(String) }
    var symbol: Symbol
    var who: String
    var hours: String
    var maxStay, noReturn, payCode: String?
}

/// Minutes after midnight, `to` not included.
struct DaySpan: Equatable, Sendable { let from, to: Int; let status: ParkingStatus }
struct BayCount: Equatable, Sendable { let status: ParkingStatus; let count: Int
}

/// What paying comes to, from the website's ruleTariff() or tariffForCar(). It often depends on the car, so it's a range.
struct Tariff: Equatable, Sendable {
    var min: Double
    var max: Double?        // nil when only the lowest price is known
    /// One price, and the council says so. Never true for an estimate.
    var exact: Bool
    var by: String?         // what a range depends on: "emissions", "fuel", "street and fuel"
    /// Knowing the driver's car made this narrower than the council's whole range.
    var forCar = false
    /// The council charges diesels more than this says.
    var dieselsPayMore = false

    var rate: HourlyRate { HourlyRate(min: min, max: max) }
}

struct CongestionStatus: Equatable, Sendable {
    var isCharging: Bool
    var text: String
    /// "£18", while it's charging.
    var price: String?
    /// "7am Thu", while it isn't.
    var freeUntil: String?
}

import Foundation

/// Turns the `/api/fuel` JSON into `FuelPrices`. Built on `JSONSerialization`, not `Decodable`:
/// `JSONDecoder` fails a whole array on one bad element, and one bad station must not take down
/// the other several hundred.
enum FuelDataDecoding {
    private static let freshFor: TimeInterval = 60 * 60 * 6

    /// `kind` comes from the caller, not the body, so there's never a mismatch to reconcile.
    /// `isSaved`: it's the phone's own copy.
    static func prices(from data: Data, kind: FuelKind, now: Date = Date(), isSaved: Bool = false) throws -> FuelPrices {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw FuelDataError.decode
        }
        if let message = obj["error"] as? String { throw FuelDataError.serverError(message) }

        let rawStations = obj["stations"] as? [[String: Any]] ?? []
        guard !rawStations.isEmpty else { throw FuelDataError.noStations }

        let stations = rawStations.compactMap(station(from:))
        let typical = obj["typical_ppl"] as? Double
        let fetched = (obj["data_fetched_at"] as? String).flatMap(parseISODate)
        // A "warning" (any value but null) means the last refresh failed. The prices it has can still be minutes old, and
        // stations change theirs every few days, so only hours without a refresh make them stale.
        let hasWarning = obj["warning"].map { !($0 is NSNull) } ?? false
        let isOld = fetched.map { now.timeIntervalSince($0) > freshFor } ?? true
        return FuelPrices(kind: kind, stations: stations, typical: typical, fetched: fetched, isStale: (hasWarning || isSaved) && isOld, isSaved: isSaved)
    }

    /// Drops a station with an impossible price or no coordinates; tidies the rest for display.
    private static func station(from d: [String: Any]) -> FuelStation? {
        guard let id = d["node_id"] as? String,
              let rawName = d["name"] as? String,
              let latitude = d["latitude"] as? Double,
              let longitude = d["longitude"] as? Double,
              let price = d["price_ppl"] as? Double,
              (80...350).contains(price)
        else { return nil }
        return FuelStation(
            id: id,
            name: FuelDataNaming.tidyStationName(rawName),
            brand: d["brand"] as? String,
            address: FuelDataNaming.tidyAddress(d["address"] as? String),
            postcode: d["postcode"] as? String,
            borough: d["borough"] as? String,
            latitude: latitude, longitude: longitude,
            pence: price,
            updated: (d["price_updated"] as? String).flatMap(parseISODate))
    }
}

private let isoWithFraction: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f
}()
private let isoPlain: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    return f
}()

func parseISODate(_ s: String) -> Date? { isoWithFraction.date(from: s) ?? isoPlain.date(from: s) }

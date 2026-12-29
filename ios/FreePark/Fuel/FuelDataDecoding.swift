import Foundation

/// Turns the `/api/fuel` JSON into `FuelPrices`. Built on `JSONSerialization`, not `Decodable`:
/// `JSONDecoder` fails a whole array on one bad element, and one bad station must not take down
/// the other several hundred.
enum FuelDataDecoding {
    /// `kind` comes from the caller, not the body, so there's never a mismatch to reconcile.
    static func prices(from data: Data, kind: FuelKind) throws -> FuelPrices {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw FuelDataError.decode
        }
        if let message = obj["error"] as? String { throw FuelDataError.serverError(message) }

        let rawStations = obj["stations"] as? [[String: Any]] ?? []
        guard !rawStations.isEmpty else { throw FuelDataError.noStations }

        let stations = rawStations.compactMap(station(from:))
        let typical = obj["typical_ppl"] as? Double
        let fetched = (obj["data_fetched_at"] as? String).flatMap(parseISODate)
        // A present, non-null "warning" (any value) makes these prices stale; absent or explicit
        // JSON null does not.
        let isStale: Bool
        if let warning = obj["warning"], !(warning is NSNull) { isStale = true } else { isStale = false }
        return FuelPrices(kind: kind, stations: stations, typical: typical, fetched: fetched, isStale: isStale)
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

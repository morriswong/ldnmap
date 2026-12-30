import Foundation

/// The last MOT on DVSA's record.
struct MOTTest: Codable, Equatable, Sendable {
    let date: String      // "2026-02-14"
    let passed: Bool
    var mileage: Int? = nil
    var mileageUnit: String? = nil      // "mi" or "km"
    var advisories: [String]? = nil     // in DVSA's own words
}

extension MOTTest {
    init(from decoder: Decoder) throws {
        let c = try Loose(decoder)
        date = try c.need("date")
        passed = try c.need("passed")
        mileage = c.get("mileage")
        mileageUnit = c.get("mileageUnit")
        advisories = c.get("advisories")
    }
}

extension PlateRecord {
    /// Only the plate is needed. Anything else that's missing or not as expected is left out, so a change on the server,
    /// or a car saved by an older version, never costs the driver their car.
    init(from decoder: Decoder) throws {
        let c = try Loose(decoder)
        self.init(registration: try c.need("registration"),
                  make: c.get("make"), model: c.get("model"), colour: c.get("colour"), year: c.get("year"),
                  taxStatus: c.get("taxStatus"), taxDue: c.get("taxDue"), motStatus: c.get("motStatus"), motExpiry: c.get("motExpiry"),
                  fuel: c.get("fuel"), engineSize: c.get("engineSize"), firstUsed: c.get("firstUsed"), co2: c.get("co2"), euro: c.get("euro"),
                  recall: c.get("recall"), lastTest: c.get("lastTest"))
    }

    var facts: CarFacts { CarFacts(fuel: fuel, engineSize: engineSize, firstUsed: firstUsed, co2: co2, euro: euro, made: year) }
}

extension PlateRecord {
    /// DVSA's recall service can be down, and DVLA can answer when all of DVSA is. A recall that was still to be fixed stands
    /// until DVSA says it isn't, and so does the last test when DVSA has said nothing. What only the service that's down
    /// knows stands too, or a bad minute would cost the driver their tax reminders for a day.
    func keeping(_ old: PlateRecord?) -> PlateRecord {
        guard let old, old.registration == registration else { return self }
        var new = self
        if recall == nil {
            if lastTest == nil { new.lastTest = old.lastTest }
            if old.recall == true { new.recall = true }
        }
        if taxStatus == nil, taxDue == nil {      // nothing from DVLA
            new.taxStatus = old.taxStatus; new.taxDue = old.taxDue
            new.co2 = co2 ?? old.co2; new.euro = euro ?? old.euro
        }
        if model == nil {      // nothing from DVSA
            new.model = old.model
            new.fuel = fuel ?? old.fuel; new.engineSize = engineSize ?? old.engineSize
            if firstUsed.map({ old.firstUsed?.hasPrefix($0) == true }) ?? true { new.firstUsed = old.firstUsed }      // DVLA has only the month
            // DVLA hears of a new MOT late, and doesn't know when a new car's first one is due.
            if let expiry = old.motExpiry, motExpiry.map({ $0 < expiry }) ?? (motStatus != "Not valid") { new.motExpiry = expiry; new.motStatus = old.motStatus }
        }
        return new
    }
}

extension MOTTest {
    /// "14 Feb 2026"
    var day: String? { CarText.date(date).map(CarText.full) }
    /// "48,211 miles", or nil without a unit to go with the number.
    var mileageText: String? {
        guard let mileage, mileage > 0, let unit = ["mi": "miles", "km": "km"][mileageUnit ?? ""] else { return nil }
        return "\(mileage.formatted(.number.locale(Locale(identifier: "en_GB")))) \(unit)"
    }
}

/// Reads an answer's fields one by one: a missing one, or one that isn't what was expected, is nil.
private struct Loose {
    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
    private let fields: KeyedDecodingContainer<Key>

    init(_ decoder: Decoder) throws { fields = try decoder.container(keyedBy: Key.self) }
    func need<T: Decodable>(_ name: String) throws -> T { try fields.decode(T.self, forKey: Key(stringValue: name)) }
    func get<T: Decodable>(_ name: String) -> T? { try? fields.decode(T.self, forKey: Key(stringValue: name)) }
}

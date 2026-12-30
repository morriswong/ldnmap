import Foundation

/// Whether TfL's Ultra Low Emission Zone charge probably applies to a car, going by what DVSA and DVLA hold on it. Always an
/// estimate: TfL goes by each vehicle's own declared emissions, which only its checker knows, so every answer comes with
/// a link to it (its public API has closed). What can't be told is left to TfL.
///
/// Rules and price read on 30 Dec 2026 from TfL's pages:
/// - https://tfl.gov.uk/modes/driving/ultra-low-emission-zone (£12.50 a day, every day but Christmas Day)
/// - https://tfl.gov.uk/modes/driving/ultra-low-emission-zone/ways-to-meet-the-standard (petrol Euro 4, diesel Euro 6)
/// - https://tfl.gov.uk/modes/driving/ultra-low-emission-zone/cars (petrol after 2005, some since 2001; diesel after September 2015)
/// - https://tfl.gov.uk/modes/driving/ultra-low-emission-zone/vans-minibuses-and-more (petrol from January 2006; diesel from
///   September 2016, some since 2013)
/// - https://tfl.gov.uk/modes/driving/ultra-low-emission-zone/discounts-and-exemptions (built before 1973, and historic tax class)
struct ULEZ: Equatable {
    enum Answer { case noCharge, charge, check }
    let answer: Answer
    let why: String

    static let price = "£12.50"
    static let checker = URL(string: "https://tfl.gov.uk/modes/driving/check-your-vehicle/")!

    var headline: String {
        switch answer {
        case .noCharge: return "Probably no charge"
        case .charge: return "Probably \(Self.price) a day"
        case .check: return "Check with TfL"
        }
    }

    /// Nil when nothing useful is known about the car.
    init?(_ car: CarFacts, now: Date) {
        guard car.fuel != nil || car.euro != nil || car.firstUsed != nil else { return nil }
        let fuel = Fuel(car.fuel), euro = Self.euro(car.euro)
        var month = Self.month(car.firstUsed)      // "2016-09", so months compare as text
        let firstYear = month.flatMap { Int($0.prefix(4)) }, built = car.made ?? firstYear
        // First used well after it was built, as an import can be: that date says little about its engine.
        if let made = car.made, let firstYear, firstYear - made > 1 { month = nil }

        let result: (Answer, String)
        if let built, built < 1973 {
            result = (.noCharge, "Vehicles built before 1973 are exempt.")
        } else if fuel == .electric {
            result = (.noCharge, "Electric cars meet the standard.")
        } else if let euro, euro >= (fuel == .petrol ? 4 : 6) {
            result = (.noCharge, "It’s listed as Euro \(euro), which meets the standard.")
        } else if euro == nil, fuel == .petrol, let month, month >= "2006-01" {
            result = (.noCharge, "Petrol cars first used after 2005 nearly all meet the standard.")
        } else if euro == nil, fuel == .diesel || fuel == .mixed, let month, month >= "2016-10" {
            // The later of TfL's two diesel dates, as this could be a van. In between, it's one for TfL.
            result = (.noCharge, "Cars and vans first used after September 2016 nearly all meet the standard.")
        } else if let built, ParkedText.london.component(.year, from: now) - built >= 40 {
            result = (.check, "Vehicles over 40 years old are exempt if they’re taxed as historic.")
        } else if fuel == .diesel, let euro {
            result = (.charge, "It’s listed as Euro \(euro), and diesels need Euro 6. Some drivers and vehicles are exempt.")
        } else if euro == nil, fuel == .diesel, let month, month < "2013-01" {
            result = (.charge, "Diesels first used before 2013 rarely meet the standard. Some drivers and vehicles are exempt.")
        } else if fuel == .petrol, let euro, euro < 3 {      // some Euro 3 cars are clean enough, so those are one for TfL
            result = (.charge, "It’s listed as Euro \(euro), and petrol cars need Euro 4. Some drivers and vehicles are exempt.")
        } else if euro == nil, fuel == .petrol, let month, month < "2001-01" {
            result = (.charge, "Petrol cars first used before 2001 rarely meet the standard. Some drivers and vehicles are exempt.")
        } else {
            result = (.check, "The records we can see don’t settle it for this car.")
        }
        (answer, why) = result
    }

    /// DVSA's and DVLA's many words, sorted by which standard applies.
    private enum Fuel {
        case petrol, diesel, electric
        /// Hybrids and gas: the engine could be petrol or diesel, so only what satisfies both counts.
        case mixed
        case unknown

        init(_ text: String?) {
            let name = (text ?? "").lowercased().split { !$0.isLetter }.joined(separator: " ")
            switch name {
            case "petrol": self = .petrol
            case "diesel", "heavy oil", "electric diesel", "diesel electric": self = .diesel
            case "electric", "electricity", "fuel cell", "fuel cells": self = .electric
            default:
                let words = Set(name.split(separator: " ").map(String.init))
                self = words.isDisjoint(with: ["hybrid", "gas", "lpg", "cng", "lng"]) ? .unknown : .mixed
            }
        }
    }

    /// "EURO 6 AD", "Euro 5" → 6, 5.
    private static func euro(_ text: String?) -> Int? {
        let name = (text ?? "").lowercased().filter { !$0.isWhitespace }
        let rest = name.hasPrefix("euro") ? name.dropFirst(4) : name[...]
        guard let digit = rest.first.flatMap({ Int(String($0)) }), digit > 0, rest.dropFirst().first?.isNumber != true else { return nil }
        return digit
    }

    /// "2016-09-14" or "2016-09" → "2016-09"; nil for anything else.
    private static func month(_ text: String?) -> String? {
        let parts = (text ?? "").split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3, parts[0].count == 4, parts[1].count == 2,
              Int(parts[0]) != nil, let month = Int(parts[1]), (1...12).contains(month) else { return nil }
        return "\(parts[0])-\(parts[1])"
    }
}

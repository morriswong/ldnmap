import Foundation

enum BayText {
    /// One price a line: councils run them together with " / ", which also appears inside brackets.
    static func prices(_ text: String) -> String {
        var depth = 0, out = ""
        let c = Array(text)
        var i = 0
        while i < c.count {
            if c[i] == "(" { depth += 1 } else if c[i] == ")" { depth -= 1 }
            if depth == 0, i + 2 < c.count, c[i] == " ", c[i + 1] == "/", c[i + 2] == " " { out += "\n"; i += 3; continue }
            out.append(c[i]); i += 1
        }
        return out
    }

    /// Camden's hourly prices, "EV: £4.05 / 1: £4.87 (AQ surcharge: Petrol: £1.21 / Diesel: £2.43)", from the cheapest car
    /// to the dearest with its surcharge.
    static func hourlyRate(_ text: String) -> HourlyRate? {
        let bands = prices(text).split(separator: "\n").compactMap { line -> (Double, Double)? in
            let parts = line.split(separator: "(", maxSplits: 1)
            let amounts = parts.map { $0.matches(of: /£(\d+(?:\.\d+)?)/).compactMap { Double($0.1) } }
            guard let base = amounts.first?.first else { return nil }
            return (base, base + (amounts.dropFirst().first?.max() ?? 0))
        }
        guard let min = bands.map(\.0).min(), let max = bands.map(\.1).max() else { return nil }
        return HourlyRate(min: min, max: max)
    }

    /// Each set of days on its own line, as on a sign.
    static func signHours(_ text: String) -> String {
        hours(text.replacingOccurrences(of: #"^[Zz]one\s+[A-Z0-9]{1,4}\s+"#, with: "", options: .regularExpression))
            .replacingOccurrences(of: ", ", with: "\n").replacingOccurrences(of: "; ", with: "\n")
            .replacingOccurrences(of: " and ", with: "\nand ").replacingOccurrences(of: " & ", with: "\n& ")
    }

    static func duration(_ minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        let hours = h == 0 ? nil : h == 1 ? "1 hour" : "\(h) hours"
        let mins = m == 0 ? nil : "\(m) minutes"
        return [hours, mins].compactMap { $0 }.joined(separator: " ")
    }

    /// "mon-fri 08:30-18:30" → "Mon-Fri 08:30-18:30". Only the case changes: the wording stays the council's.
    static func hours(_ text: String) -> String {
        guard text == text.lowercased() else { return text }
        let named = text.replacingOccurrences(of: #"\b(mon|tue|wed|thu|fri|sat|sun)"#, with: "\u{1}$1", options: .regularExpression)
        let parts = named.components(separatedBy: "\u{1}")
        let out = parts[0] + parts.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
        return out.prefix(1).uppercased() + out.dropFirst()
    }
}

/// Puts a street's own bays on its card. The zone's rule alone can say "Pay to park" on a street whose bays
/// are mostly for permit holders.
enum StreetBays {
    static func add(_ bays: [BayFeature], on street: StreetFeature, statuses: [String: ParkingStatus], to card: ParkingCard) -> ParkingCard {
        guard let name = street.name else { return card }
        let own = bays.filter { !$0.isLine && $0.borough == street.borough && $0.street?.caseInsensitiveCompare(name) == .orderedSame }
        let words: [ParkingStatus: String] = [.ctrl: "pay to park", .free: "free now", .permit: "permit holders only",
                                              .reserved: "special use", .unknown: "check the sign", .tfl: "no parking"]
        let counts = Dictionary(grouping: own) { $0.status(statuses) }.mapValues(\.count)
        let order: [ParkingStatus] = [.free, .ctrl, .permit, .reserved, .unknown, .tfl]
        let lines = order.compactMap { s in counts[s].map { "\($0) \(words[s]!)" } }
        var card = card
        card.bayCounts = order.compactMap { s in counts[s].map { BayCount(status: s, count: $0) } }
        if !own.isEmpty {
            card.rows.insert(.init(label: "Bays shown here", value: lines.joined(separator: "\n") + "\nTap a bay for its rules"), at: 0)
            // The bays' own limits beat the zone's, which is often missing.
            let stays = Set(own.filter { ["paid", "shared", "limited"].contains($0.kind) }.compactMap(\.maxStayMin)).sorted()
            if !stays.isEmpty {
                card.rows.removeAll { $0.label == "Max stay" }
                card.rows.append(.init(label: "Max stay", value: stays.map(BayText.duration).joined(separator: " or ") + ", by bay"))
            }
        } else if !bays.isEmpty, !street.isRedRoute, BayStore.index?.complete.contains(street.borough) == true {
            card.rows.insert(.init(label: "Bays shown here", value: "None in the council’s data. The zone’s rules are below."), at: 0)
        }
        return card
    }
}

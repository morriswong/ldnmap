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

    /// "£4.25–£9/hour", "from £4.25/hour", "£3/hour".
    static func hourly(_ rate: HourlyRate) -> String {
        func money(_ x: Double) -> String { x == x.rounded() ? "£\(Int(x))" : String(format: "£%.2f", x) }
        guard let max = rate.max else { return "from \(money(rate.min))/hour" }
        return (max == rate.min ? money(max) : "\(money(rate.min))–\(money(max))") + "/hour"
    }

    /// Where the council's data has no price.
    static let seePrice = "see sign for price"
    /// Said under an answer that can be wrong on a match or event day.
    static let eventHoursDiffer = "Hours can differ on match or event days: check the sign"
    /// Why a zone is grey.
    static let noColour = "This map couldn’t turn the council’s hours into a colour, so check the signs."

    /// A council's own wording that says match or event days are different ("Emirates Stadium events."). Haringey's
    /// "(event days too)" says they're the same, and a zone merely named after a stadium says nothing.
    static func mentionsEventDays(_ text: String?) -> Bool {
        guard let text = text?.lowercased(), text.contains("match") || text.contains("event") else { return false }     // most, and it's far quicker
        return text.replacingOccurrences(of: #"\b(match|event) days too\b"#, with: "", options: .regularExpression)
            .range(of: #"\b(match|event)(es|s|days?)?\b"#, options: .regularExpression) != nil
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
    /// `bays`: the ones in view. `knownRules`: the rules of all the street's bays that the map's colours go by, which can
    /// reach out of view. `bayCard`: a bay's own card, for the times and prices the street's bays share.
    static func add(_ bays: [BayFeature], on street: StreetFeature, statuses: [String: ParkingStatus], to card: ParkingCard,
                    knownRules: Set<String> = [], bayCard: ((BayFeature) -> ParkingCard)? = nil) -> ParkingCard {
        guard let name = street.name else { return card }
        let own = on(street, name, bays)
        let words: [ParkingStatus: String] = [.ctrl: "pay to park", .free: "free now", .permit: "permit holders only",
                                              .reserved: "special use", .unknown: "check the sign", .tfl: "no parking"]
        let counts = Dictionary(grouping: own) { $0.status(statuses) }.mapValues(\.count)
        let order: [ParkingStatus] = [.free, .ctrl, .permit, .reserved, .unknown, .tfl]
        let lines = order.compactMap { s in counts[s].map { "\($0) \(words[s]!)" } }
        var card = card
        card.bayCounts = order.compactMap { s in counts[s].map { BayCount(status: s, count: $0) } }

        // The map colours a street by these same rules, so the card's answer is always its colour's.
        let ownRules = BaysByStreet.rules(own).values.reduce(into: Set<String>()) { $0.formUnion($1) }
        let allRules = BayStore.hidesZoneColour(street) ? ownRules.union(knownRules) : []
        let found = Set(allRules.map { statuses[$0] ?? .unknown })
        if !found.isEmpty {
            answer(found, own.filter(\.takesCars), seesAll: allRules == ownRules, bayCard: bayCard, on: &card)
        } else if !own.isEmpty, BayStore.hidesZoneColour(street) {
            onlySpecialBays(on: &card)
        }

        if !own.isEmpty {
            card.rows.insert(.init(label: "Bays shown here", value: lines.joined(separator: "\n") + "\nTap a bay for its rules"), at: 0)
            // The bays' own limits beat the zone's, which is often missing.
            let stays = Set(own.filter { ["paid", "shared", "limited"].contains($0.kind) }.compactMap(\.maxStayMin)).sorted()
            if !stays.isEmpty {
                card.rows.removeAll { $0.label == "Max stay" }
                card.rows.append(.init(label: "Max stay", value: stays.map(BayText.duration).joined(separator: " or ") + ", by bay"))
            }
            // So do their own prices, which a borough that prices street by street has only on its bays.
            if counts[.ctrl] != nil, let rate = rate(own) {
                let price = BayText.hourly(rate)
                card.headline = card.headline?.replacingOccurrences(of: BayText.seePrice, with: price, options: .caseInsensitive)
                card.rows.removeAll { $0.label == "Price" }
                card.rows.append(.init(label: "Price", value: price + ", by bay"))
            }
        } else if found.isEmpty, !bays.isEmpty, !street.isRedRoute, BayStore.index?.complete.contains(street.borough) == true {
            card.rows.insert(.init(label: "Bays shown here", value: "None in the council’s data. The zone’s rules are below."), at: 0)
        }
        return card
    }

    /// Those of `bays` that are on a street: all but the lines, which aren't for parking.
    static func on(_ street: StreetFeature, _ name: String, _ bays: [BayFeature]) -> [BayFeature] {
        bays.filter { !$0.isLine && $0.borough == street.borough && $0.street?.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// From the cheapest to the dearest of the prices these bays give.
    private static func rate(_ bays: [BayFeature]) -> HourlyRate? {
        let rates = bays.filter { ["paid", "shared"].contains($0.kind) }.compactMap { $0.price.flatMap(BayText.hourlyRate) }
        guard let min = rates.map(\.min).min(), let max = rates.compactMap(\.max).max() else { return nil }
        return HourlyRate(min: min, max: max)
    }

    /// Every bay known here is for Blue Badges, loading and the like, so the zone's "Pay to park" would send a driver to none.
    /// The data can miss one, so it isn't a "no" either.
    private static func onlySpecialBays(on card: inout ParkingCard) {
        card.status = .unknown
        card.statusText = "Check the signs"
        card.headline = (["No ordinary bays here that we know of"] + eventLines(card)).joined(separator: "\n")
        card.day = []
        card.rows.removeAll { ["Price", "Max stay"].contains($0.label) || $0.value == BayText.noColour }
        nameZoneHours(&card)
    }

    /// Said about the zone, and still true of its bays: that match or event days are different.
    private static func eventLines(_ card: ParkingCard) -> [String] {
        (card.headline ?? "").components(separatedBy: "\n").filter { BayText.mentionsEventDays($0) }
    }

    /// Makes the card's answer the bays' and not the zone's. `bays`: those in view that ordinary cars can use.
    private static func answer(_ found: Set<ParkingStatus>, _ bays: [BayFeature], seesAll: Bool,
                               bayCard: ((BayFeature) -> ParkingCard)?, on card: inout ParkingCard) {
        let zoneStatus = card.status, eventLines = Self.eventLines(card)
        card.rows.removeAll { $0.value == BayText.noColour }
        if !found.contains(.ctrl) { card.rows.removeAll { $0.label == "Price" } }
        if seesAll, !bays.contains(where: { ["paid", "shared", "limited"].contains($0.kind) }) { card.rows.removeAll { $0.label == "Max stay" } }

        guard found.count == 1, let status = found.first else {
            let words: [(ParkingStatus, String)] = [(.free, "free"), (.ctrl, "pay to park"), (.permit, "for permit holders only"), (.unknown, "unclear in the data")]
            let some = words.filter { found.contains($0.0) }.map { "some are \($0.1)" }
            card.status = .unknown
            card.statusText = "Depends on the bay"
            card.headline = (["Bays here differ: " + some.joined(separator: ", ")] + eventLines).joined(separator: "\n")
            card.day = []
            nameZoneHours(&card)
            return
        }
        card.status = status
        let answers: [ParkingStatus: String] = [.free: "Free", .ctrl: "Pay to park", .permit: "Permit holders only"]
        card.statusText = answers[status] ?? "Check the sign"

        // One card for each kind of bay here: a street can have dozens alike.
        var seen: Set<String> = []
        let kinds = bays.filter { seen.insert([$0.kind, $0.ruleKey ?? "", $0.zone ?? "", $0.price ?? "", "\($0.maxStayMin ?? 0)"].joined(separator: "|")).inserted }
        let cards = bayCard.map { kinds.map($0) } ?? []
        guard let first = cards.first else {
            // Nothing says when the bays' answer changes. The zone's own words are only of use where it gives the same one.
            if status != zoneStatus {
                card.headline = eventLines.isEmpty ? nil : eventLines.joined(separator: "\n")
                card.day = []
                nameZoneHours(&card)
            }
            return
        }
        let sharesDay = seesAll && cards.allSatisfy { $0.day == first.day }
        card.day = sharesDay ? first.day : []
        let hours = Set(cards.map { c in c.rows.first { $0.label == "Hours" }?.value })
        if seesAll, hours.count == 1, let shared = hours.first ?? nil, let i = card.rows.firstIndex(where: { $0.label == "Hours" }) {
            card.rows[i] = .init(label: "Hours", value: shared)
        } else { nameZoneHours(&card) }
        if status == .ctrl, !card.rows.contains(where: { $0.label == "Price" }), let price = first.rows.first(where: { $0.label == "Price" }),
           cards.allSatisfy({ $0.rows.contains(price) }) { card.rows.append(price) }
        // A bay's own sign can mention events where its zone's entry doesn't.
        let fromBays = cards.compactMap { $0.headline?.components(separatedBy: "\n").first { BayText.mentionsEventDays($0) } }.prefix(1)
        let headline = ([shared(cards, bays, seesAll: seesAll)] + (eventLines.isEmpty ? Array(fromBays) : eventLines)).filter { !$0.isEmpty }
        card.headline = headline.isEmpty ? nil : headline.joined(separator: "\n")
    }

    /// The zone's hours are still worth having, but not as if they were the bays'.
    private static func nameZoneHours(_ card: inout ParkingCard) {
        card.rows = card.rows.map { $0.label == "Hours" ? .init(label: "Zone hours", value: $0.value) : $0 }
    }

    /// What the bays' own headlines agree on, and what they don't.
    private static func shared(_ cards: [ParkingCard], _ bays: [BayFeature], seesAll: Bool) -> String {
        let all = cards.map { card -> (stay: String?, price: String?, change: String?) in
            // The first line only: any other is about event days.
            let bits = (card.headline ?? "").components(separatedBy: "\n")[0].components(separatedBy: " · ").filter { !$0.isEmpty && !BayText.mentionsEventDays($0) }
            let stay = bits.first { $0.lowercased().hasPrefix("up to ") }
            let price = bits.first { $0.contains("£") || $0.lowercased() == BayText.seePrice }
            return (stay, price, bits.first { $0 != stay && $0 != price })
        }
        func agreed(_ values: [String?], orElse differ: String) -> String? {
            let first = values.first ?? nil
            guard seesAll, values.allSatisfy({ $0?.lowercased() == first?.lowercased() }) else { return values.contains { $0 != nil } ? differ : nil }
            return first
        }
        let isPriced = bays.allSatisfy { $0.price.flatMap(BayText.hourlyRate) != nil }
        let range = seesAll && isPriced ? rate(bays).map(BayText.hourly) : nil
        let bits = [agreed(all.map(\.stay), orElse: "max stay can differ by bay"), agreed(all.map(\.price), orElse: range ?? "price can differ by bay"),
                    agreed(all.map(\.change), orElse: "times can differ by bay")].compactMap { $0 }
        let text = bits.map { $0.prefix(1).lowercased() + $0.dropFirst() }.joined(separator: " · ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}

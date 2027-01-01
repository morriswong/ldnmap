import Foundation

/// The zone a driver's parking permit is for, as the map knows it.
struct PermitZone: Codable, Equatable, Hashable, Sendable {
    let borough, zone, ruleKey: String

    init?(_ zone: ZoneFeature?) {
        guard let zone, !zone.isOutline, let rule = zone.ruleKey else { return nil }
        borough = zone.borough; self.zone = zone.zone; ruleKey = rule
    }
    init(borough: String, zone: String, ruleKey: String) { self.borough = borough; self.zone = zone; self.ruleKey = ruleKey }

    /// The zone without the number of its part: "B (1)" and "B (2)" have their own hours, and take the same permit. Words
    /// stay, as "B (Inner area)" is a permit of its own.
    private var whole: String { zone.replacingOccurrences(of: #"\s*\(\d+\)$"#, with: "", options: .regularExpression) }
    /// As the signs have it: Camden's map says CAB and its signs CA-B.
    var onSigns: String {
        let name = whole
        return borough == "camden" && name.count == 3 && name.hasPrefix("CA") ? "CA-" + name.suffix(1) : name
    }
    /// For comparing names that are written in more ways than one.
    private static func plain(_ name: String) -> String { name.uppercased().filter { $0.isLetter || $0.isNumber } }

    /// Whether a zone's rule is this permit's, in whichever part.
    func covers(rule: String) -> Bool {
        let own = borough + ":" + whole
        guard rule.hasPrefix(own) else { return false }
        return rule.dropFirst(own.count).wholeMatch(of: /\s*\(\d+\)|/) != nil
    }

    /// Whether a bay takes this permit, going by its own words. Plenty in a zone don't: estate and car club bays, and pay
    /// only ones. Anything it doesn't say clearly is a no, as a wrong yes ends in a fine.
    func covers(_ bay: BayFeature) -> Bool {
        let mine = Self.plain(whole)
        guard bay.borough == borough, bay.ruleKey != nil, ["permit", "shared"].contains(bay.kind), let text = bay.text?.uppercased() else { return false }
        if let list = text.range(of: "VALID PERMITS:") {
            return text[list.upperBound...].components(separatedBy: CharacterSet(charactersIn: ";,/ ")).contains { Self.plain($0) == mine }
        }
        if ["ESTATE", "CAR CLUB", "BUSINESS", "DOCTOR"].contains(where: text.contains) { return false }
        let named = Self.zones(in: text)
        if !named.isEmpty { return named.contains { Self.plain($0) == mine } }
        // "Paid-for / resident permit holders": its zone's.
        return text.contains("PERMIT HOLDERS") && bay.zone.map(Self.plain) == mine
    }

    /// "4HR CHARGEABLE OR ZONE G2 PERMIT" gives G2.
    private static func zones(in text: String) -> [String] {
        guard let find = try? NSRegularExpression(pattern: #"\bZONE\s+([A-Z0-9-]+)"#) else { return [] }
        return find.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range(at: 1), in: text).map { String(text[$0]) } }
    }
}

/// What a permit changes: in its zone, permit and shared places are fine to park in.
enum PermitCover {
    /// Added to a bay's rule when the driver's permit covers the bay. Bays all over London share a rule, so the rule alone can't say.
    private static let mark = "*"

    static func marked(_ rule: String) -> String { rule + mark }
    static func isMarked(_ rule: String) -> Bool { rule.hasSuffix(mark) }
    static func plain(_ rule: String) -> String { isMarked(rule) ? String(rule.dropLast()) : rule }

    static func status(_ status: ParkingStatus) -> ParkingStatus { status == .permit || status == .ctrl ? .free : status }

    /// Every rule's status for a driver with this permit: its zone's own, and a marked one for each rule bays have.
    static func apply(_ permit: PermitZone?, to statuses: [String: ParkingStatus]) -> [String: ParkingStatus] {
        guard let permit else { return statuses }
        var all = statuses
        for (rule, now) in statuses {
            if rule.hasPrefix("bay:") { all[marked(rule)] = status(now) } else if permit.covers(rule: rule) { all[rule] = status(now) }
        }
        return all
    }

    /// The same over a day.
    static func apply(to day: [DaySpan]) -> [DaySpan] {
        day.reduce(into: []) { out, span in
            let now = status(span.status)
            if let last = out.last, last.status == now, last.to == span.from { out[out.count - 1] = DaySpan(from: last.from, to: span.to, status: now) }
            else { out.append(DaySpan(from: span.from, to: span.to, status: now)) }
        }
    }

    /// A card for somewhere the permit covers.
    static func apply(_ permit: PermitZone, to card: ParkingCard) -> ParkingCard {
        guard status(card.status) != card.status else { return card }
        var card = card
        card.status = .free
        card.statusText = "OK with your permit"
        card.headline = "Look for zone \(permit.onSigns) on the sign"
        card.day = apply(to: card.day)
        card.permitZone = permit.onSigns
        card.rows.insert(.init(label: "Your permit", value: "Zone \(permit.onSigns)"), at: 0)
        return card
    }
}

/// The home page's one line about home and the permit. nil: nothing to say.
struct PermitWords: Equatable {
    var title: String
    var detail: String
    var isUrgent = false
    var isAtHome = false

    /// The way into the setup, for who hasn't done it or said no.
    static let setup = PermitWords(title: "Where do you park at home?", detail: "Set up")
    private init(title: String, detail: String) { self.title = title; self.detail = detail }

    init?(_ car: MyCar, isAtHome: Bool, hasNoPermit: Bool = false, now: Date) {
        self.isAtHome = isAtHome
        let left = car.daysLeft(.permit, now: now), date = car.date(.permit)
        isUrgent = left.map { $0 <= 30 } ?? false
        guard isAtHome || isUrgent else { return nil }
        title = isAtHome ? "Parked at home" : "Your permit"
        switch left {
        case let left?:
            let permit = isAtHome ? "permit " : ""
            switch left {
            case ..<0: detail = permit + "ran out \(CarText.short(date!))"
            case 0: detail = permit + "ends today"
            case 1: detail = permit + "ends tomorrow"
            case 2...30: detail = permit + "ends in \(left) days"
            default: detail = permit + "to \(CarText.short(date!))"
            }
        case nil: detail = car.permitZone.map { "permit zone \($0.onSigns)" } ?? (hasNoPermit ? "" : "add your permit")
        }
    }
}

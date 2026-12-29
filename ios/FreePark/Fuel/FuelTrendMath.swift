import Foundation
import SwiftUI

/// The two lines the government publishes: ordinary unleaded petrol and ordinary diesel.
/// `FuelKind` has four pump grades; the government only tracks the plain ones, so E5 and
/// premium diesel borrow their ordinary cousin's history.
enum FuelFamily: Sendable {
    case petrol, diesel
    init(_ kind: FuelKind) { self = kind.isDiesel ? .diesel : .petrol }
    var name: String { self == .petrol ? "Petrol" : "Diesel" }
    /// What the government calls it, for the chart's source line.
    var govName: String { self == .petrol ? "ordinary unleaded petrol" : "ordinary diesel" }
}

extension FuelFamily {
    /// Indigo and teal: apart for colour-blind readers in both themes (validated with the dataviz
    /// skill's palette checker), and neither one is FuelLevel's green/orange or a parking status colour.
    var uiColor: UIColor {
        switch self {
        case .petrol: return .themed(0x4338ca, 0x818cf8)
        case .diesel: return .themed(0x14b8c4, 0x0d9488)
        }
    }
    /// For ordinary SwiftUI views: resolves against the trait collection, like every other status colour.
    var color: Color { Color(uiColor) }

    /// Swift Charts resolves a mark's `.foregroundStyle(Color(UIColor))` once, against a fixed
    /// environment, rather than per-draw like an ordinary view — so a trait-collection-dependent
    /// dynamic colour collapses to one branch for every mark. Marks need a colour already literal
    /// for the active appearance; read it from `colorScheme` instead of handing Charts a dynamic one.
    func lineColor(for scheme: ColorScheme) -> Color {
        let hex: UInt32
        switch (self, scheme) {
        case (.petrol, .dark): hex = 0x818cf8
        case (.petrol, _): hex = 0x4338ca
        case (.diesel, .dark): hex = 0x0d9488
        case (.diesel, _): hex = 0x14b8c4
        }
        return Color(UIColor(hex: hex))
    }
}

/// How far back a range reaches. Petrol and diesel are always both drawn; this only slices the window.
enum FuelRange: String, CaseIterable, Identifiable, Sendable {
    case threeMonths, oneYear, fiveYears, all
    var id: String { rawValue }
    var label: String {
        switch self {
        case .threeMonths: return "3 months"
        case .oneYear: return "1 year"
        case .fiveYears: return "5 years"
        case .all: return "All"
        }
    }
    /// nil means "from whenever the data starts".
    func start(before date: Date, calendar: Calendar = .gmtWeeks) -> Date? {
        switch self {
        case .threeMonths: return calendar.date(byAdding: .month, value: -3, to: date)
        case .oneYear: return calendar.date(byAdding: .year, value: -1, to: date)
        case .fiveYears: return calendar.date(byAdding: .year, value: -5, to: date)
        case .all: return nil
        }
    }
}

extension Calendar {
    /// `FuelWeek.date` is the Monday, midnight UTC; use the same calendar to slice it so a
    /// local timezone never nudges a week to the wrong side of a range boundary.
    static let gmtWeeks: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
}

enum FuelTrendMath {
    /// How many weeks back the headline looks for its "recent spell", when the data allows it.
    static let spellWeeks = 4

    static func pence(_ week: FuelWeek, _ family: FuelFamily) -> Double {
        family == .petrol ? week.petrol : week.diesel
    }

    /// The weeks within `range` of `now`, oldest first. `weeks` must already be oldest-first.
    static func slice(_ weeks: [FuelWeek], range: FuelRange, now: Date) -> [FuelWeek] {
        guard let start = range.start(before: now) else { return weeks }
        return weeks.filter { $0.date >= start }
    }

    /// The latest figure and how it has moved over a recent spell (not necessarily the range shown).
    struct Headline: Equatable {
        let latestPence: Double
        let latestWeek: Date
        /// Pence moved since `weeksBack` weeks ago; 0 weeks back means there is nothing to compare.
        let deltaPence: Double
        let weeksBack: Int
    }

    /// `weeks` oldest first, the whole series (not range-sliced): the spell looks back from the
    /// latest point regardless of which range is on screen.
    static func headline(_ weeks: [FuelWeek], family: FuelFamily) -> Headline? {
        guard let last = weeks.last else { return nil }
        let latest = pence(last, family)
        let back = min(spellWeeks, weeks.count - 1)
        guard back > 0 else { return Headline(latestPence: latest, latestWeek: last.date, deltaPence: 0, weeksBack: 0) }
        let prior = pence(weeks[weeks.count - 1 - back], family)
        return Headline(latestPence: latest, latestWeek: last.date, deltaPence: latest - prior, weeksBack: back)
    }

    /// "UK petrol is 148.3p, down 9.2p in 3 weeks." Says what the numbers show; no forecast.
    static func headlineSentence(_ h: Headline, family: FuelFamily) -> String {
        let latest = FuelText.pence(h.latestPence)
        guard h.weeksBack > 0 else { return "UK \(family.name.lowercased()) is \(latest)." }
        let weeksText = h.weeksBack == 1 ? "1 week" : "\(h.weeksBack) weeks"
        if abs(h.deltaPence) < 0.05 { return "UK \(family.name.lowercased()) is \(latest), unchanged over \(weeksText)." }
        let dir = h.deltaPence > 0 ? "up" : "down"
        return "UK \(family.name.lowercased()) is \(latest), \(dir) \(FuelText.pence(abs(h.deltaPence))) in \(weeksText)."
    }

    /// E5 and premium diesel aren't tracked separately by government figures; say what's shown instead.
    static func familyNote(for kind: FuelKind) -> String? {
        switch kind {
        case .e5: return "E5 isn’t tracked separately, so this shows ordinary unleaded (E10) instead."
        case .premiumDiesel: return "Premium diesel isn’t tracked separately, so this shows ordinary diesel instead."
        case .e10, .diesel: return nil
        }
    }

    struct Extreme: Equatable { let pence: Double; let date: Date }

    /// The lowest and highest point for one family across `weeks`. nil for an empty range.
    static func lowHigh(_ weeks: [FuelWeek], family: FuelFamily) -> (low: Extreme, high: Extreme)? {
        guard let first = weeks.first else { return nil }
        var low = (pence: pence(first, family), date: first.date)
        var high = low
        for w in weeks.dropFirst() {
            let p = pence(w, family)
            if p < low.pence { low = (p, w.date) }
            if p > high.pence { high = (p, w.date) }
        }
        return (Extreme(pence: low.pence, date: low.date), Extreme(pence: high.pence, date: high.date))
    }

    /// The week closest to a touch point on the chart.
    static func nearest(_ weeks: [FuelWeek], to date: Date) -> FuelWeek? {
        weeks.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
    }

    /// True when the newest week is old enough that it's worth saying so (government figures
    /// publish weekly; a few days' lag before the new one lands is normal).
    static func isStale(_ weeks: [FuelWeek], now: Date, thresholdDays: Double = 21) -> Bool {
        guard let last = weeks.last else { return false }
        return now.timeIntervalSince(last.date) > thresholdDays * 86400
    }
}

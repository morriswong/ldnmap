import Foundation

/// How much of the street length around a place is what, at one moment. Adds up to 1.
struct AreaShares: Equatable {
    var pay = 0.0, free = 0.0, permit = 0.0, noParking = 0.0
    /// In a zone whose hours aren't known.
    var unknown = 0.0
    /// In no zone that's known of.
    var noZone = 0.0
}

/// What parking is like around a place, in one word. Later ones are more cautious.
/// The cut-offs were tried out on 332 places: tools/design-check has the same rules in design-v2.mjs, and its scores.
enum AreaAnswer: Int, CaseIterable, Sendable {
    case free, some, pay, permit, signs

    init(_ s: AreaShares) {
        if s.noZone + s.unknown >= 0.5 { self = .signs }
        else if s.free >= 0.5 { self = .free }
        else if s.free >= 0.25 || (s.free >= 0.1 && s.pay < 0.1) { self = .some }
        else { self = s.pay >= 0.1 ? .pay : .permit }
    }

    var headline: String {
        switch self {
        case .free: "Mostly free"
        case .some: "Some streets free"
        case .pay: "Pay to park"
        case .permit: "Permit holders only"
        case .signs: "Check the signs"
        }
    }
}

struct AreaWords: Equatable {
    let answer: AreaAnswer
    let title: String
    let detail: String
}

/// Parking around a place, a quarter of an hour at a time, for the two weeks from the start of today in London. Two weeks,
/// so that the last day that can be picked still knows when its answer changes.
struct AreaDay: Equatable {
    static let quarters = 96, days = 14
    private static let week = 7 * quarters

    let answers: [AreaAnswer]
    /// 0 for Sunday.
    let weekday: Int
    /// When there's nothing to go on, it's for want of a zone rather than of a zone's hours.
    var isOutsideZones = false
    /// Enough of these streets have other hours on match or event days.
    var hasEventDays = false
    /// The quarters it's only mostly free in because of the driver's permit.
    var byPermit: Set<Int> = []

    /// Nothing but signs to go by, whenever it is: there's no day to show.
    var isAllSigns: Bool { answers.allSatisfy { $0 == .signs } }

    /// `q`: quarters of an hour since the start of today.
    func words(at q: Int) -> AreaWords {
        let now = answers[q]
        if answers[q..<q + Self.quarters].allSatisfy({ $0 == .signs }) {
            return AreaWords(answer: .signs, title: now.headline, detail: isOutsideZones ? "No parking zone we know of" : "Hours not known here")
        }
        let change = (1..<Self.week).first { (answers[q + $0] == .free) != (now == .free) }
        let detail: String
        switch (now, change) {
        case (.free, nil): detail = "At any time"
        case let (.free, later?): detail = "Until " + time(q + later, isSoon: later < Self.quarters, isEnd: true)
        case (_, nil): detail = "Day and night"
        case let (_, later?):
            detail = (now == .permit ? "Free from " : "Mostly free from ") + time(q + later, isSoon: later < Self.quarters, isEnd: false)
        }
        return AreaWords(answer: now, title: byPermit.contains(q) ? "OK with your permit" : now.headline, detail: detail)
    }

    static func clock(_ q: Int) -> String { ClockText.short(q % quarters * 15) }

    /// "8:30am", or "Mon 8:30am" from a day away. "Until Mon midnight" could be either end of Monday, so those are in words.
    private func time(_ q: Int, isSoon: Bool, isEnd: Bool) -> String {
        if isSoon { return Self.clock(q) }
        func name(_ day: Int) -> String { ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"][(weekday + day) % 7] }
        let day = q / Self.quarters
        if q % Self.quarters == 0 { return isEnd ? "the end of " + name(day - 1) : name(day) }
        return name(day) + " " + Self.clock(q)
    }
}

/// A day of it as a bar: at most five blocks, and the times that matter under it.
struct DayStrip: Equatable {
    struct Block: Equatable { var answer: AreaAnswer; let from: Int; var length: Int }
    struct Tick: Equatable { let at: Int; let text: String }
    private(set) var blocks: [Block] = []
    private(set) var ticks: [Tick] = []

    /// `start`: quarters of an hour since the start of today. `textScale`: how much bigger than usual the times are.
    init(_ day: AreaDay, from start: Int, textScale: Double = 1) {
        for (i, answer) in day.answers[start..<start + AreaDay.quarters].enumerated() {
            if blocks.last?.answer == answer { blocks[blocks.count - 1].length += 1 }
            else { blocks.append(Block(answer: answer, from: i, length: 1)) }
        }
        while blocks.count > 5 { joinShortest() }
        // When it turns free, and when that ends. The rest shows in the colours.
        for (before, block) in zip(blocks, blocks.dropFirst()) where before.answer == .free || block.answer == .free {
            let tick = Tick(at: block.from, text: AreaDay.clock(start + block.from))
            if let last = ticks.last, Double(tick.at - last.at) < Double(tick.text.count + last.text.count) * textScale + 1 { continue }
            ticks.append(tick)
        }
    }

    /// Too many to read: the shortest joins its shorter neighbour, and the more cautious answer of the two wins, so it never
    /// says free where it isn't.
    private mutating func joinShortest() {
        let k = blocks.indices.min { blocks[$0].length < blocks[$1].length }!
        let j = k == 0 ? 1 : k == blocks.count - 1 ? k - 1 : blocks[k - 1].length <= blocks[k + 1].length ? k - 1 : k + 1
        let a = blocks[min(j, k)], b = blocks[max(j, k)]
        let both = Block(answer: a.answer.rawValue > b.answer.rawValue ? a.answer : b.answer, from: a.from, length: a.length + b.length)
        blocks.replaceSubrange(min(j, k)...max(j, k), with: [both])
        for i in blocks.indices.dropFirst().reversed() where blocks[i].answer == blocks[i - 1].answer {
            blocks[i - 1].length += blocks[i].length
            blocks.remove(at: i)
        }
    }
}

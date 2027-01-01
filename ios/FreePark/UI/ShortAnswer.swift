import SwiftUI

/// A card's answer in as few words as it takes. The day bar under it shows what comes next, so words are only for what can
/// catch a driver out: the price, the longest stay, a change to paying or permits, and hours that differ on match days.
/// Made from the card's own headline, and anything in that it doesn't know is kept as it is, never dropped.
struct ShortAnswer: Equatable {
    let status: ParkingStatus
    let title: String
    private(set) var detail: String?

    /// `day`: the one the card is for, 0 for Sunday.
    init(card: ParkingCard, day: Int) {
        status = card.status
        if card.permitZone != nil {
            title = card.statusText
            detail = card.headline
            return
        }
        let lines = (card.headline ?? "").components(separatedBy: "\n").filter { !$0.isEmpty }
        let events = lines.first(where: BayText.mentionsEventDays).map { $0 == BayText.eventHoursDiffer ? "Match or event day? Check the sign" : $0 }
        let bits = (lines.first { !BayText.mentionsEventDays($0) } ?? "").components(separatedBy: " · ").filter { !$0.isEmpty }
        let words: [ParkingStatus: String] = [.ctrl: "Pay", .free: "Free", .permit: "Permit only"]
        guard let word = words[card.status] else {
            title = card.statusText
            detail = Self.lines(bits.joined(separator: ", "), events)
            return
        }
        var price: String?, stay: String?, change: (word: String, at: String)?, others: [String] = []
        for bit in bits {
            if bit.lowercased().hasPrefix("up to ") { stay = bit.dropFirst(6) + " max" }
            else if bit.contains("£") { price = bit.replacingOccurrences(of: "/hour", with: " an hour") }
            else if let from = bit.range(of: " from ") { change = (bit[..<from.lowerBound].lowercased(), String(bit[from.upperBound...])) }
            else { others.append(bit) }
        }
        title = change.map { "\(word) until \(Self.until($0.at, day: day))" } ?? card.statusText
        var next: String?
        switch change?.word {
        case nil: break
        // What the bar shows in green needs no words; nor does a permit bay that opens to everyone, but that's good news.
        case "free": next = card.status == .permit || card.day.isEmpty ? "Then free" : nil
        case "pay to park": next = "Then you pay"
        case "permit holders only": next = "Then permit only"
        case let other?: next = "Then \(other)"
        }
        let now = ([price, stay].compactMap { $0 } + others).enumerated().map { $0 == 0 ? $1 : $1.prefix(1).lowercased() + $1.dropFirst() }
        detail = Self.lines(now.joined(separator: ", "), next, events)
    }

    /// "Mon midnight" is when Monday starts, but "until Mon midnight" reads as when it ends.
    private static func until(_ time: String, day: Int) -> String {
        let days = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        guard time.hasSuffix(" midnight"), let next = days.firstIndex(of: String(time.prefix(3))) else { return time }
        let last = (next + 6) % 7
        return last == day ? "midnight" : "the end of \(days[last])"
    }

    private static func lines(_ all: String?...) -> String? {
        let said = all.compactMap { $0 }.filter { !$0.isEmpty }.map { $0.prefix(1).uppercased() + $0.dropFirst() }
        return said.isEmpty ? nil : said.joined(separator: "\n")
    }

    /// A longer answer takes its room from the photo, so the button stays clear of the edge of a half-height sheet.
    var isLong: Bool { detail.map { $0.contains("\n") || $0.count > 44 } ?? false }
}

/// The answer in its colour.
struct ShortAnswerCard: View {
    let answer: ShortAnswer
    var isUnderPhoto = false
    var body: some View { StatusCard(status: answer.status, title: answer.title, detail: answer.detail, isUnderPhoto: isUnderPhoto, padding: 10) }
}

/// The answer, then the day it's about. The same wherever it's shown, so a street never seems to have two answers.
struct ParkingDay: View {
    let card: ParkingCard
    let model: AppModel
    var body: some View {
        if !card.day.isEmpty {
            DayBarView(spans: card.day, moment: model.moment, label: model.isNow ? "Now" : ClockText.moment(model.moment))
        } else if !model.isNow {
            Text("For \(ClockText.moment(model.moment)), the time set for the map.").font(.footnote).foregroundStyle(.secondary)
        }
    }
}

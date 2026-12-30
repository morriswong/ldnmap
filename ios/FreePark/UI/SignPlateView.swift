import SwiftUI

/// A bay's rules, laid out like the plate on the street so the two are easy to compare. It stays white
/// with black lettering in dark mode, as the real one does.
struct SignPlateView: View {
    let sign: ParkingSign
    @ScaledMetric(relativeTo: .title2) private var symbolSize = 58.0
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 14) {
                // Large text gets the plate's full width, and may only break after a dash, never inside a time.
                let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
                layout {
                    symbol
                    VStack(alignment: .leading, spacing: 4) {
                        Text(sign.hours.replacingOccurrences(of: "-", with: "-\u{200B}")).font(.title2.weight(.heavy)).fixedSize(horizontal: false, vertical: true)
                        Text(sign.who).font(.headline)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if sign.maxStay != nil || sign.noReturn != nil || sign.payCode != nil {
                    Rectangle().fill(.black).frame(height: 1.5)
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 20) { facts; Spacer(minLength: 0) }
                        VStack(alignment: .leading, spacing: 10) { facts }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .foregroundStyle(.black)
            .padding(16)
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.black, lineWidth: 2.5).padding(4))
            .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(.white))
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(.black.opacity(0.12)))
            .accessibilityElement(children: .combine)
            Text("From the council’s records. If the sign on the street differs, follow the sign.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var facts: some View {
        if let v = sign.maxStay { fact("Max stay", v) }
        if let v = sign.noReturn { fact("No return within", v) }
        if let v = sign.payCode { fact("Phone location", v) }
    }

    private func fact(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.footnote)
            Text(value).font(.headline).monospacedDigit().textSelection(.enabled)
        }
    }

    @ViewBuilder private var symbol: some View {
        Group {
            switch sign.symbol {
            case .parking: tile { Text("P").font(.system(size: symbolSize * 0.76, weight: .bold)) }
            case .named(let name): tile { Image(systemName: name).font(.system(size: symbolSize * 0.5, weight: .semibold)) }
            case .noWaiting:   // the "no waiting" roundel: blue, with a red ring and bar
                Circle().fill(Color(UIColor.signBlue))
                    .overlay(Rectangle().fill(Color(UIColor(hex: 0xdc2626))).frame(width: symbolSize * 0.13).rotationEffect(.degrees(-45)))
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(Color(UIColor(hex: 0xdc2626)), lineWidth: symbolSize * 0.13))
            }
        }
        .frame(width: symbolSize, height: symbolSize)
        .accessibilityHidden(true)
    }

    private func tile(@ViewBuilder _ content: () -> some View) -> some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color(UIColor.signBlue)).overlay(content().foregroundStyle(.white))
    }
}

/// The chosen day from midnight to midnight, each stretch named, with a pointer at the time. The bar looks the same all day:
/// only the pointer moves, and it's above the bar, as a line through a stretch would make it look like two.
struct DayBarView: View {
    let spans: [DaySpan]
    let moment: ParkingMoment
    /// "Now", or the time set for the map.
    let label: String
    private static let days = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    var body: some View {
        DayBar(spans: spans, minutes: moment.minutes, label: label)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Self.days[moment.day] + ": " + spans.map { "\($0.status.plainName) \(ClockText.short($0.from)) to \(ClockText.short($0.to))" }.joined(separator: ", "))
    }
}

private struct DayBar: View {
    let spans: [DaySpan]
    let minutes: Int
    let label: String
    @ScaledMetric(relativeTo: .caption2) private var scale = 1.0

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            pointer
            GeometryReader { g in
                let minute = g.size.width / 1440
                HStack(spacing: 2) {
                    ForEach(Array(spans.enumerated()), id: \.offset) { _, s in
                        let width = max(2, Double(s.to - s.from) * minute - 2)
                        Rectangle().fill(Color(s.status.uiColor)).frame(width: width).overlay { name(s.status, in: width) }
                    }
                }
                .clipShape(Capsule())
            }
            .frame(height: 18 * scale)
            // The middle three at their true places, so the pointer can be read against them.
            HStack { Text("Midnight"); Spacer(); Text("Midnight") }
                .overlay { GeometryReader { g in
                    ForEach([(0.25, "6am"), (0.5, "Noon"), (0.75, "6pm")], id: \.0) { at, text in
                        Text(text).fixedSize().position(x: g.size.width * at, y: g.size.height / 2)
                    }
                } }
                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    /// Always in the middle of its stretch, and left off one too short for it.
    @ViewBuilder private func name(_ status: ParkingStatus, in width: Double) -> some View {
        let word = switch status { case .ctrl: "Pay"; case .free: "Free"; case .permit: "Permit only"; case .tfl: "No parking"; default: "Check" }
        if width > (Double(word.count) * 6.5 + 6) * scale {
            Text(word).font(.caption2.bold()).foregroundStyle(Color(UIColor.onStatus)).fixedSize()
        }
    }

    /// The word goes on the side with room.
    private var pointer: some View {
        GeometryReader { g in
            let isLate = minutes > 20 * 60, half = 5 * scale, side = 80 * scale
            let tip = min(max(half, g.size.width * Double(minutes) / 1440), g.size.width - half)
            Path { p in
                p.move(to: .init(x: tip - half, y: half)); p.addLine(to: .init(x: tip + half, y: half))
                p.addLine(to: .init(x: tip, y: 12 * scale)); p.closeSubpath()
            }
            .fill(Color(UIColor.label))
            Text(label).font(.caption2.bold()).fixedSize()
                .frame(width: side, alignment: isLate ? .trailing : .leading)
                .position(x: tip + (side / 2 + 9 * scale) * (isLate ? -1 : 1), y: 6 * scale)
        }
        .frame(height: 12 * scale)
    }
}

/// How a street's bays split, widest first to use.
struct BayStripView: View {
    let counts: [BayCount]
    /// The bays themselves only show close in; their counts, from further out.
    var areDrawn = true

    var body: some View {
        let total = max(1, counts.reduce(0) { $0 + $1.count })
        VStack(alignment: .leading, spacing: 10) {
            Text("Bays on this street").font(.headline)
            GeometryReader { g in
                HStack(spacing: 3) {
                    ForEach(counts, id: \.status) { c in
                        Rectangle().fill(Color(c.status.uiColor))
                            .frame(width: max(6, (g.size.width - 3 * Double(counts.count - 1)) * Double(c.count) / Double(total)))
                    }
                }
            }
            .frame(height: 14)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .accessibilityHidden(true)
            ForEach(counts, id: \.status) { c in
                HStack {
                    StatusDot(status: c.status)
                    Text(c.status.plainName)
                    Spacer()
                    Text("\(c.count)").monospacedDigit().fontWeight(.semibold)
                }
                .font(.callout)
                .accessibilityElement(children: .combine)
            }
            Text(areDrawn ? "Tap a bay on the map for its own rules." : "Zoom in and tap a bay for its own rules.").font(.footnote).foregroundStyle(.secondary)
        }
    }
}

struct StatusDot: View {
    let status: ParkingStatus
    @ScaledMetric(relativeTo: .callout) private var size = 11.0
    var body: some View { RoundedRectangle(cornerRadius: 3).fill(Color(status.uiColor)).frame(width: size, height: size) }
}

extension ParkingStatus {
    var plainName: String {
        switch self {
        case .ctrl: return "Pay to park"
        case .free: return "Free"
        case .permit: return "Permit holders only"
        case .unknown: return "Check the sign"
        case .tfl: return "No parking"
        case .reserved: return "Special bays"
        }
    }
    /// So the answer never rests on colour alone.
    var symbolName: String {
        switch self {
        case .ctrl: return "sterlingsign.circle.fill"
        case .free: return "checkmark.circle.fill"
        case .permit: return "person.text.rectangle.fill"
        case .unknown: return "questionmark.circle.fill"
        case .tfl: return "nosign"
        case .reserved: return "exclamationmark.circle.fill"
        }
    }
}

enum ClockText {
    static func short(_ minutes: Int) -> String {
        let h = minutes / 60 % 24, m = minutes % 60
        if h == 0, m == 0 { return "midnight" }
        return "\(h % 12 == 0 ? 12 : h % 12)" + (m == 0 ? "" : String(format: ":%02d", m)) + (h < 12 ? "am" : "pm")
    }
    static func moment(_ m: ParkingMoment) -> String {
        ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"][m.day] + " " + short(m.minutes)
    }
}

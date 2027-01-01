import SwiftUI

/// Parking around here in two lines and a bar of the next 24 hours. A tap opens the bar: drag along it, or pick a day, and
/// the words and the map's colours follow.
struct ParkingTile: View {
    let today: TodayModel
    let model: AppModel
    /// Nobody whose car is settled at home came for a space.
    var isQuiet = false
    let parkTitle: String
    let park: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .caption) private var textScale = 1.0

    var body: some View {
        VStack(alignment: .leading, spacing: Space.item) {
            Button { withAnimation(.snappy) { today.isOpen.toggle() } } label: {
                VStack(alignment: .leading, spacing: Space.item) {
                    answer
                    if !today.isOpen, let day { DayBar(strip: DayStrip(day, from: today.start), showsNames: false).frame(height: 10) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).allowsHitTesting(opens)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Parking \(today.place.map { "in " + $0 } ?? "around here"): \(words.title)\(words.detail.isEmpty ? "" : ", " + words.detail.lowercasedFirst)")
            .accessibilityHint(!opens ? "" : today.isOpen ? "Hides the day" : "Shows the day, and parking near here")
            .accessibilityAddTraits(opens ? .isButton : [])
            if today.isOpen, opens { opened }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: Space.radius, style: .continuous).fill(Color(.quaternarySystemFill)))
    }

    private var day: AreaDay? { if case let .day(day) = today.area, !day.isAllSigns { day } else { nil } }

    /// There's a day to show, or somewhere to look for a space.
    private var opens: Bool { today.area != .tooWide && today.area != .noStreets(isLondon: false) }

    private var words: AreaWords {
        switch today.area {
        case let .day(day): day.words(at: today.pick.all)
        case .looking: AreaWords(answer: .signs, title: "Looking…", detail: "")
        case .noStreets(true): AreaWords(answer: .signs, title: "No street parking here", detail: "")
        case .noStreets(false): AreaWords(answer: .signs, title: "Outside London", detail: "No parking info here yet")
        case .failed: AreaWords(answer: .signs, title: "Couldn’t load the parking", detail: "Check your connection")
        case .tooWide: AreaWords(answer: .signs, title: "Zoom in", detail: "To see what parking is like")
        }
    }

    private var answer: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.item)) : AnyLayout(HStackLayout(spacing: Space.item))
        return layout {
            AreaSign(answer: words.answer, isNone: today.area == .noStreets(isLondon: true))
            VStack(alignment: .leading, spacing: 1) {
                Text(words.title).font(.title3.bold())
                if !words.detail.isEmpty { Text(words.detail).font(.subheadline).foregroundStyle(.secondary) }
            }
            .multilineTextAlignment(.leading)
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            if opens { Image(systemName: "chevron.down").font(.footnote.bold()).foregroundStyle(.secondary).rotationEffect(.degrees(today.isOpen ? 180 : 0)) }
        }
    }

    @ViewBuilder private var opened: some View {
        if let day {
            DayChips(today: today)
            DaySlider(today: today, strip: DayStrip(day, from: today.start, textScale: textScale),
                      value: "\(ClockText.moment(model.moment)), \(words.title), \(words.detail.lowercasedFirst)")
            if day.hasEventDays {
                Toggle(isOn: Binding(get: { today.isEventDay }, set: { today.setEventDay($0) })) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Match or event day").font(.subheadline.weight(.semibold))
                        Text("Hours differ. Check the sign.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .tint(Color(UIColor.signBlue))
            }
        }
        switch today.area {
        case .failed: Button("Try again") { Task { await today.retry() } }.buttonStyle(.main)
        default: Button(action: park) { Label(parkTitle, systemImage: "parkingsign") }.buttonStyle(ActionStyle(role: isQuiet ? .quiet : .main))
        }
    }
}

private extension String {
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}

extension AreaAnswer {
    /// The map's own colour for it. Some streets free is striped with pay's.
    var status: ParkingStatus {
        switch self {
        case .free, .some: .free
        case .pay: .ctrl
        case .permit: .permit
        case .signs: .unknown
        }
    }
    /// On the bar, where there's room for it.
    var short: String {
        switch self {
        case .free: "Free"
        case .some: "Some free"
        case .pay: "Pay"
        case .permit: "Permit"
        case .signs: "Signs"
        }
    }
}

/// Colour for an answer, or stripes of two: some streets are free and some aren't.
private struct AnswerFill: View {
    let answer: AreaAnswer
    var body: some View {
        if answer == .some {
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(ParkingStatus.ctrl.uiColor)))
                var stripes = Path()
                for x in stride(from: -size.height, to: size.width + size.height, by: 16) {
                    stripes.move(to: CGPoint(x: x, y: size.height)); stripes.addLine(to: CGPoint(x: x + size.height, y: 0))
                }
                context.stroke(stripes, with: .color(Color(ParkingStatus.free.uiColor)), lineWidth: 6)
            }
        } else { Color(answer.status.uiColor) }
    }
}

/// The answer as a round sign, so it never rests on colour alone.
private struct AreaSign: View {
    let answer: AreaAnswer
    /// There's nothing to check the signs for.
    var isNone = false
    @ScaledMetric(relativeTo: .title3) private var size = 44.0

    var body: some View {
        AnswerFill(answer: answer).clipShape(Circle()).frame(width: min(size, 64), height: min(size, 64))
            .overlay {
                Group {
                    switch answer {
                    case .free, .some: Text("£0")
                    case .pay: Text("£")
                    case .permit: Image(systemName: "minus")
                    case .signs: if isNone { Image(systemName: "minus") } else { Text("?") }
                    }
                }
                .font(.headline.weight(.heavy)).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(Color(UIColor.onStatus))
                .padding(.horizontal, answer == .some ? 4 : 0)
                .background(answer == .some ? Color(ParkingStatus.free.uiColor) : .clear, in: RoundedRectangle(cornerRadius: 4))
            }
            .accessibilityHidden(true)
    }
}

/// The day in its colours.
private struct DayBar: View {
    let strip: DayStrip
    let showsNames: Bool

    var body: some View {
        GeometryReader { space in
            let quarter = space.size.width / Double(AreaDay.quarters)
            ZStack(alignment: .leading) {
                ForEach(strip.blocks, id: \.from) { block in
                    AnswerFill(answer: block.answer)
                        .overlay { if showsNames { name(block, in: Double(block.length) * quarter) } }
                        .frame(width: Double(block.length) * quarter)
                        .offset(x: Double(block.from) * quarter)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: showsNames ? 10 : 5, style: .continuous))
        .accessibilityHidden(true)
    }

    /// Whole, or not at all: a cut-off word is worse than a colour.
    private func name(_ block: DayStrip.Block, in width: Double) -> some View {
        ViewThatFits(in: .horizontal) {
            Text(block.answer.short).font(.subheadline.weight(.semibold)).fixedSize().padding(.horizontal, 6)
                .background(block.answer == .some ? Color(ParkingStatus.free.uiColor) : .clear, in: Capsule())
            Color.clear
        }
        .foregroundStyle(Color(UIColor.onStatus)).frame(width: width)
    }
}

/// The bar with a handle to drag, and the times that matter under it.
private struct DaySlider: View {
    let today: TodayModel
    let strip: DayStrip
    let value: String
    @State private var width = 1.0
    @State private var drags = 0

    private static let height = 44.0

    var body: some View {
        VStack(spacing: 4) {
            DayBar(strip: strip, showsNames: true).frame(height: Self.height)
                .onGeometryChange(for: Double.self) { $0.size.width } action: { width = max(1, $0) }
                .overlay(alignment: .leading) { handle }
                .contentShape(Rectangle().inset(by: -6))
                .gesture(DragGesture(minimumDistance: 0).onChanged { move(to: $0.location.x) })
            ticks
        }
        .sensoryFeedback(.selection, trigger: drags)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Time")
        .accessibilityValue(value)
        .accessibilityAdjustableAction { direction in
            switch direction {     // half an hour at a time
            case .increment: today.slide(to: today.position + 2)
            case .decrement: today.slide(to: today.position - 2)
            @unknown default: break
            }
        }
    }

    private func move(to x: Double) {
        let to = min(AreaDay.quarters - 1, max(0, Int(x / width * Double(AreaDay.quarters))))
        guard to != today.position else { return }
        today.slide(to: to)
        drags += 1
    }

    /// White with a dark edge, so it shows on every colour in light and dark.
    private var handle: some View {
        Capsule().fill(.white).stroke(.black.opacity(0.75), lineWidth: 1.5)
            .frame(width: 9, height: Self.height + 10)
            .offset(x: min(width - 9, max(0, (Double(today.position) + 0.5) / Double(AreaDay.quarters) * width - 4.5)))
            .allowsHitTesting(false)
    }

    private var ticks: some View {
        // One line's height, with each time under its own place but never past the ends.
        Text(" ").font(.caption.weight(.medium)).frame(maxWidth: .infinity)
            .overlay {
                TicksLayout(at: strip.ticks.map { Double($0.at) / Double(AreaDay.quarters) }) {
                    ForEach(strip.ticks, id: \.at) { Text($0.text).font(.caption.weight(.medium)).monospacedDigit().fixedSize() }
                }
            }
            .foregroundStyle(.secondary)
    }
}

private struct TicksLayout: Layout {
    let at: [Double]
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, at) in zip(subviews, at) {
            let half = view.sizeThatFits(.unspecified).width / 2
            let x = min(bounds.maxX - half, max(bounds.minX + half, bounds.minX + at * bounds.width))
            view.place(at: CGPoint(x: x, y: bounds.midY), anchor: .center, proposal: .unspecified)
        }
    }
}

/// The week from today.
private struct DayChips: View {
    let today: TodayModel
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize > .xLarge {
            ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 4) { chips } }
        } else {
            HStack(spacing: 2) { chips }
        }
    }

    private var chips: some View {
        ForEach(Array(today.days.enumerated()), id: \.offset) { i, name in
            let isOn = today.day == i
            Button { today.choose(day: i) } label: {
                Text(name).font(.subheadline.weight(.semibold)).lineLimit(1).fixedSize()
                    .foregroundStyle(Color(isOn ? .systemBackground : .label))
                    .padding(.horizontal, typeSize > .xLarge ? 12 : 6).frame(maxWidth: .infinity, minHeight: 32)
                    .background(isOn ? Color(.label) : .clear, in: Capsule())
                    .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isOn ? .isSelected : [])
        }
    }
}

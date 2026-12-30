import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

private let yellow = Color(red: 1, green: 0.82, blue: 0)

// MARK: - Home and Lock Screen widgets

struct ParkedEntry: TimelineEntry { let date: Date; let car: ParkedCar? }

struct ParkedProvider: TimelineProvider {
    static let example = ParkedCar(latitude: 51.55, longitude: -0.17, place: "Rosslyn Hill", area: "Zone CA-H", parkedAt: Date(), start: .free,
                                   rules: [ParkedStep(date: Date().addingTimeInterval(5400), kind: .permit)])
    func placeholder(in context: Context) -> ParkedEntry { ParkedEntry(date: Date(), car: Self.example) }
    func getSnapshot(in context: Context, completion: @escaping (ParkedEntry) -> Void) {
        completion(ParkedEntry(date: Date(), car: context.isPreview ? Self.example : ParkedCarStore().load()))
    }
    /// The words change at each step, at midnight ("tomorrow"), and an hour before a step, when a countdown takes over.
    func getTimeline(in context: Context, completion: @escaping (Timeline<ParkedEntry>) -> Void) {
        let now = Date(), car = ParkedCarStore().load()
        var times: Set<Date> = [now]
        if let car {
            for step in car.steps { times.formUnion([step.date, step.date.addingTimeInterval(-3600)]) }
            let today = ParkedText.london.startOfDay(for: now)
            for day in 1...7 { if let d = ParkedText.london.date(byAdding: .day, value: day, to: today) { times.insert(d) } }
        }
        completion(Timeline(entries: times.filter { $0 >= now }.sorted().map { ParkedEntry(date: $0, car: car) }, policy: .atEnd))
    }
}

struct ParkedWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "parked", provider: ParkedProvider()) { ParkedWidgetView(entry: $0) }
            .configurationDisplayName("My parked car")
            .description("Where your car is and the parking hours there. Tap it when you park.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline, .accessoryCircular])
    }
}

struct ParkedWidgetView: View {
    let entry: ParkedEntry
    @Environment(\.widgetFamily) private var realFamily
    /// Set only to draw one outside a widget, in the tests.
    var drawnAs: WidgetFamily?
    private var family: WidgetFamily { drawnAs ?? realFamily }

    var body: some View {
        Group {
            switch family {
            case .accessoryInline: Label(entry.car?.headline(at: entry.date) ?? "Tap when you park", systemImage: symbol)
            case .accessoryCircular: circle
            case .accessoryRectangular: rectangle
            default: home
            }
        }
        .widgetURL(entry.car == nil ? ParkedLink.park : ParkedLink.car)
        .containerBackground(for: .widget) { yellow }
    }

    private var deadline: ParkedStep? { entry.car?.deadline(after: entry.date) }
    private var symbol: String { entry.car == nil ? "parkingsign.circle.fill" : "car.fill" }
    /// Within the hour, the minutes matter more than the clock time.
    private var countdown: ParkedStep? { deadline.flatMap { $0.date.timeIntervalSince(entry.date) <= 3600 ? $0 : nil } }

    private var circle: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Image(systemName: symbol).font(.headline)
                if let deadline { Text(ParkedText.clock(deadline.date)).font(.caption2.weight(.semibold)).minimumScaleFactor(0.6).lineLimit(1) }
            }
            .padding(4)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(entry.car?.headline(at: entry.date) ?? "Tap when you park")
    }

    private var rectangle: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let car = entry.car {
                Text(car.headline(at: entry.date)).font(.headline).minimumScaleFactor(0.8).lineLimit(countdown == nil ? 2 : 1)     // no icon: "tomorrow" needs the room
                if let countdown { Text(timerInterval: entry.date...countdown.date, countsDown: true).monospacedDigit() }
                Text(car.place).lineLimit(1).privacySensitive()
            } else {
                Label("I parked here", systemImage: "parkingsign.circle.fill").font(.headline)
                Text("Tap when you park")
            }
        }
        .font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
    }

    private var home: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: symbol).font(.title2)
            Spacer(minLength: 0)
            if let car = entry.car {
                Text(car.headline(at: entry.date)).font(.headline).minimumScaleFactor(0.7).lineLimit(2)
                if let countdown { Text(timerInterval: entry.date...countdown.date, countsDown: true).font(.title2.bold()).monospacedDigit() }
                else if let detail = car.detail(at: entry.date) { Text(detail).font(.caption).minimumScaleFactor(0.8).lineLimit(2) }
                Text(car.place).font(.subheadline).lineLimit(1).minimumScaleFactor(0.75).privacySensitive()
            } else {
                Text("I parked here").font(.headline)
                Text("Tap to save your spot").font(.subheadline)
            }
        }
        .foregroundStyle(.black).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

/// One tap from the Home or Lock Screen to the list of places to park now.
struct FindParkingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "findParking", provider: ParkedProvider()) { _ in FindParkingWidgetView() }
            .configurationDisplayName("Find parking near me")
            .description("The closest streets you can park on right now.")
            .supportedFamilies([.systemSmall, .accessoryCircular])
    }
}

struct FindParkingWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var body: some View {
        Group {
            if family == .accessoryCircular {
                ZStack { AccessoryWidgetBackground(); Image(systemName: "parkingsign").font(.title.bold()) }
            } else {
                VStack(alignment: .leading) {
                    Image(systemName: "parkingsign").font(.largeTitle.bold())
                    Spacer(minLength: 0)
                    Text("Find parking near me").font(.headline)
                }
                .foregroundStyle(.black).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Find parking near me")
        .widgetURL(ParkedLink.find)
        .containerBackground(for: .widget) { yellow }
    }
}

// MARK: - Lock Screen and Dynamic Island countdown

struct ParkedCountdown: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ParkedActivityAttributes.self) { context in
            CountdownView(car: context.state.car, isStale: context.isStale)
                .activityBackgroundTint(.black).activitySystemActionForegroundColor(yellow).widgetURL(ParkedLink.car)
        } dynamicIsland: { context in
            let car = context.state.car, at = Moment(car, isStale: context.isStale)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Image(systemName: "car.fill").font(.title2).foregroundStyle(yellow) }
                DynamicIslandExpandedRegion(.trailing) { at.timer.font(.title2.bold()).foregroundStyle(yellow).frame(maxWidth: 90, alignment: .trailing) }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading) {
                        Text(car.headline(at: at.date)).font(.headline)
                        Text(car.place).font(.subheadline).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: { Image(systemName: "car.fill").foregroundStyle(yellow) }
            compactTrailing: { at.timer.foregroundStyle(yellow).frame(maxWidth: 58) }
            minimal: { Image(systemName: at.mustMove ? "exclamationmark.triangle.fill" : "car.fill").foregroundStyle(yellow) }
            .widgetURL(ParkedLink.car)
        }
    }
}

/// iOS redraws a countdown once when it goes stale, which is set to the deadline's time.
private struct Moment {
    let date: Date
    let deadline: ParkedStep?
    let mustMove: Bool
    init(_ car: ParkedCar, isStale: Bool) {
        date = Date()
        deadline = car.deadline(after: date)
        mustMove = car.mustMove(at: date)
    }
    /// A countdown while there's one to show; otherwise a warning once it's overdue, or just the car
    /// while paying or free with nothing to act on yet.
    @ViewBuilder var timer: some View {
        if let deadline { Text(timerInterval: date...deadline.date, countsDown: true).monospacedDigit().multilineTextAlignment(.trailing) }
        else if mustMove { Image(systemName: "exclamationmark.triangle.fill") }
        else { Image(systemName: "car.fill") }
    }
}

struct CountdownView: View {
    let car: ParkedCar
    let isStale: Bool

    var body: some View {
        let at = Moment(car, isStale: isStale)
        HStack(spacing: 14) {
            Image(systemName: "car.fill").font(.title2).foregroundStyle(yellow).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(car.headline(at: at.date)).font(.headline)
                if at.deadline == nil, let detail = car.detail(at: at.date) {
                    Text(detail).font(.footnote).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                }
                Text(car.place).font(.subheadline).foregroundStyle(.white.opacity(0.75)).lineLimit(1).privacySensitive()
            }
            Spacer(minLength: 8)
            at.timer.font(.title2.bold()).foregroundStyle(yellow).frame(maxWidth: 88, alignment: .trailing)
        }
        .foregroundStyle(.white).padding(16)
    }
}

// MARK: - Control Center, the Lock Screen's corners and the Action button

@available(iOS 18, *) struct ParkHereControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "parkHere") {
            ControlWidgetButton(action: ParkHereIntent()) { Label("I’ve Parked", systemImage: "parkingsign.circle.fill") }
        }
        .displayName("I’ve Parked")
        .description("Saves where your car is.")
    }
}

@available(iOS 18, *) struct FindParkingControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "findParking") {
            ControlWidgetButton(action: FindParkingIntent()) { Label("Find Parking", systemImage: "parkingsign") }
        }
        .displayName("Find Parking")
        .description("The closest streets you can park on right now.")
    }
}

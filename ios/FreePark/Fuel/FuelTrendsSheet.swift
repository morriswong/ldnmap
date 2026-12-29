import SwiftUI

/// How pump prices have moved: the UK's weekly government figures (petrol and diesel, since
/// 2018), with London's own price for the chosen fuel shown alongside as a separate, clearly
/// labelled line — never merged into the government series.
struct FuelTrendsSheet: View {
    let fuel: FuelModel
    @State private var range = FuelRange.oneYear
    @State private var selection: Date?
    @State private var detent = Self.firstDetent
    private static let tall = PresentationDetent.fraction(0.82)
    private static var firstDetent: PresentationDetent {
        #if DEBUG
        if ProcessInfo.processInfo.environment["UI_PREVIEW_TALL"] != nil { return .large }
        #endif
        return tall
    }

    private var family: FuelFamily { FuelFamily(fuel.kind) }
    private var sliced: [FuelWeek] { FuelTrendMath.slice(fuel.weeks, range: range, now: .now) }
    private var calloutWeek: FuelWeek? {
        if let selection, let w = FuelTrendMath.nearest(sliced, to: selection) { return w }
        return sliced.last
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                if fuel.isLoadingWeeks && fuel.weeks.isEmpty {
                    ProgressView("Loading price history…").frame(maxWidth: .infinity).padding(.vertical, 40)
                } else if fuel.weeks.isEmpty {
                    errorView
                } else {
                    trends
                }
            }
            .padding(.horizontal, 20).padding(.top, 24).padding(.bottom, 20)
        }
        .presentationDetents([Self.tall, .large], selection: $detent)
        .presentationDragIndicator(.visible)
        .presentationBackground(Color(.systemBackground))
        .task { await fuel.loadWeeks() }
        #if DEBUG
        // QA-only: UI_PREVIEW_RANGE picks a starting range (FuelRange's raw value), UI_PREVIEW_SELECT_WEEKS_AGO
        // drops a chart selection in place so a screenshot can show it without a touch.
        .onAppear {
            let env = ProcessInfo.processInfo.environment
            if env["UI_PREVIEW_TALL"] != nil { detent = .large }
            if let r = env["UI_PREVIEW_RANGE"].flatMap(FuelRange.init(rawValue:)) { range = r }
            if let n = env["UI_PREVIEW_SELECT_WEEKS_AGO"].flatMap(Int.init) {
                selection = Calendar.gmtWeeks.date(byAdding: .weekOfYear, value: -n, to: .now)
            }
        }
        #endif
    }

    private var header: some View {
        HStack(alignment: .top) {
            Text("Fuel price trends").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Spacer()
            Button { fuel.showsTrends = false } label: {
                Image(systemName: "xmark").font(.footnote.bold()).foregroundStyle(.secondary)
                    .frame(width: 30, height: 30).background(Circle().fill(Color(.secondarySystemBackground)))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, -6).padding(.trailing, -8)
            .accessibilityLabel("Close")
        }
    }

    private var errorView: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(fuel.weeksError ?? "No price history yet.")
            Button("Retry") { Task { await fuel.loadWeeks() } }.modifier(MainButton())
        }
    }

    private var trends: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let note = FuelTrendMath.familyNote(for: fuel.kind) {
                Text(note).font(.footnote).foregroundStyle(.secondary)
            }
            if let headline = FuelTrendMath.headline(fuel.weeks, family: family) {
                Text(FuelTrendMath.headlineSentence(headline, family: family))
                    .font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if FuelTrendMath.isStale(fuel.weeks, now: .now) { staleBanner }
            rangePicker
            FuelTrendChart(weeks: sliced, range: range, driver: family, selection: $selection)
                .onChange(of: range) { selection = nil }
            callout
            if let lh = FuelTrendMath.lowHigh(sliced, family: family) {
                Text(lowHighSentence(lh)).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            todayInLondon
            sourceLine
        }
    }

    private var rangePicker: some View {
        Picker("Range", selection: $range) {
            ForEach(FuelRange.allCases) { r in Text(r.label).tag(r) }
        }
        .pickerStyle(.segmented)
        .accessibilityLabel("Date range")
    }

    // Fixed layout whether or not something's selected, so touching the chart doesn't shift it:
    // with nothing selected this shows the latest week, the same point the line ends on.
    private var callout: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let w = calloutWeek {
                Text(selection == nil ? "Latest, \(weekText(w.date))" : weekText(w.date))
                    .font(.footnote).foregroundStyle(.secondary)
                HStack(spacing: 18) {
                    fuelValue(.petrol, w.petrol)
                    fuelValue(.diesel, w.diesel)
                }
            } else {
                Text("No figures in this range.").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func fuelValue(_ f: FuelFamily, _ pence: Double) -> some View {
        HStack(spacing: 6) {
            Circle().fill(f.color).frame(width: 8, height: 8).accessibilityHidden(true)
            Text("\(f.name) \(FuelText.pence(pence))").font(.subheadline.weight(f == family ? .semibold : .regular))
        }
    }

    private var staleBanner: some View {
        Label {
            Text("These figures run to the week of \(weekText(fuel.weeks.last!.date)).")
        } icon: {
            Image(systemName: "clock.badge.exclamationmark")
        }
        .font(.footnote).foregroundStyle(.orange)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var todayInLondon: some View {
        if let typical = fuel.prices?.typical {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "mappin.circle.fill").foregroundStyle(.secondary).imageScale(.small)
                Text("London today, \(fuel.kind.name.lowercased()): \(FuelText.pence(typical)), the median of listed stations — a different figure from the UK average line above.")
            }
            .font(.footnote).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
        }
    }

    private var sourceLine: some View {
        Text("Week of \(weekText(fuel.weeks.last?.date ?? .now)). Source: Department for Energy Security and Net Zero, UK average, updated weekly.")
            .font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func weekText(_ date: Date) -> String { date.formatted(.dateTime.day().month(.abbreviated).year()) }

    private func lowHighSentence(_ lh: (low: FuelTrendMath.Extreme, high: FuelTrendMath.Extreme)) -> String {
        "In this range, \(family.name.lowercased()) was lowest at \(FuelText.pence(lh.low.pence)) on \(weekText(lh.low.date)), and highest at \(FuelText.pence(lh.high.pence)) on \(weekText(lh.high.date))."
    }
}

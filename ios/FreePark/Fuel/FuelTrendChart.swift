import Charts
import SwiftUI

/// The line chart itself: both fuels always drawn, the driver's own emphasised. The figures
/// under it are the key. A touch reads a week's figures without moving anything else on screen.
struct FuelTrendChart: View {
    let weeks: [FuelWeek]          // already sliced to the chosen range, oldest first
    let range: FuelRange
    let driver: FuelFamily
    @Binding var selection: Date?
    @Environment(\.legibilityWeight) private var legibilityWeight
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Chart {
            line(.petrol)
            line(.diesel)
            if let date = selectedDate {
                RuleMark(x: .value("Week", date))
                    .foregroundStyle(.secondary.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .accessibilityHidden(true)
            }
        }
        .chartYScale(domain: yDomain)
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: tickCount)) { _ in
            AxisGridLine(); AxisTick(); AxisValueLabel(format: axisFormat)
        } }
        .chartYAxis { AxisMarks { value in
            AxisGridLine(); AxisTick()
            AxisValueLabel { if let p = value.as(Double.self) { Text("\(Int(p.rounded()))p") } }
        } }
        .chartXSelection(value: $selection)
        .accessibilityChartDescriptor(FuelChartAccessibility(weeks: weeks, driver: driver))
        .frame(height: 220)
        // Axis tick labels would overlap and clip at the largest accessibility sizes; the
        // headline, callout and low/high text around the chart still scale fully.
        .dynamicTypeSize(...DynamicTypeSize.large)
    }

    private var selectedDate: Date? {
        guard let selection, let w = FuelTrendMath.nearest(weeks, to: selection) else { return nil }
        return w.date
    }

    @ChartContentBuilder
    private func line(_ family: FuelFamily) -> some ChartContent {
        ForEach(weeks, id: \.date) { w in
            // Without an explicit series, Charts has no way to tell this line apart from the other
            // one built by this same helper and strings every point from both into a single path.
            LineMark(x: .value("Week", w.date), y: .value(family.name, FuelTrendMath.pence(w, family)),
                     series: .value("Fuel", family.name))
                .foregroundStyle(family.lineColor(for: colorScheme))
                .lineStyle(StrokeStyle(lineWidth: family == driver ? (legibilityWeight == .bold ? 3.5 : 2.5) : 1.5))
                .opacity(family == driver ? 1 : 0.7)
        }
    }

    private var tickCount: Int {
        switch range { case .threeMonths: return 3; case .oneYear: return 6; case .fiveYears, .all: return 6 }
    }

    private var axisFormat: Date.FormatStyle {
        switch range {
        case .threeMonths: return .dateTime.day().month(.abbreviated)
        case .oneYear: return .dateTime.month(.abbreviated).year(.twoDigits)
        case .fiveYears, .all: return .dateTime.year()
        }
    }

    /// Honest but not forced to zero: pence, with a little headroom so lines don't hug the edges.
    private var yDomain: ClosedRange<Double> {
        let values = weeks.flatMap { [$0.petrol, $0.diesel] }
        guard let lo = values.min(), let hi = values.max() else { return 0...1 }
        guard hi > lo else { return (lo - 5)...(hi + 5) }
        let pad = (hi - lo) * 0.1
        return (lo - pad)...(hi + pad)
    }
}

/// A VoiceOver audio-graph description: index on the x axis (read as a date), pence on the y.
struct FuelChartAccessibility: AXChartDescriptorRepresentable {
    let weeks: [FuelWeek]
    let driver: FuelFamily

    func makeChartDescriptor() -> AXChartDescriptor {
        let count = weeks.count
        let dateAt: (Int) -> String = { i in
            guard weeks.indices.contains(i) else { return "" }
            return weeks[i].date.formatted(.dateTime.day().month(.abbreviated).year())
        }
        let xAxis = AXNumericDataAxisDescriptor(
            title: "Week", range: 0...Double(max(count - 1, 0)), gridlinePositions: [],
            valueDescriptionProvider: { dateAt(Int($0.rounded())) })
        let values = weeks.flatMap { [$0.petrol, $0.diesel] }
        let yAxis = AXNumericDataAxisDescriptor(
            title: "Pence a litre", range: (values.min() ?? 0)...(values.max() ?? 1), gridlinePositions: [],
            valueDescriptionProvider: { FuelText.pence($0) })

        func series(_ family: FuelFamily) -> AXDataSeriesDescriptor {
            AXDataSeriesDescriptor(
                name: family.name + (family == driver ? ", your fuel" : ""),
                isContinuous: true,
                dataPoints: weeks.enumerated().map { i, w in
                    AXDataPoint(x: Double(i), y: FuelTrendMath.pence(w, family))
                })
        }

        return AXChartDescriptor(
            title: "Weekly UK average pump prices",
            summary: nil, xAxis: xAxis, yAxis: yAxis, additionalAxes: [],
            series: [series(.petrol), series(.diesel)])
    }
}

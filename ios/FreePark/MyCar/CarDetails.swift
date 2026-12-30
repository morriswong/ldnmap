import SwiftUI

/// A safety recall DVSA says is still to be fixed. It goes first on the page: it's the one thing here about safety, not money.
struct RecallNotice: View {
    let record: PlateRecord?
    /// GOV.UK's page, which leads to the official check by number plate.
    static let checker = URL(string: "https://www.gov.uk/check-vehicle-recall")!

    var body: some View {
        if record?.recall == true {
            RowGroup {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Safety recall: needs fixing", systemImage: "exclamationmark.triangle.fill")
                        .font(.headline).foregroundStyle(Color(ParkingStatus.tfl.uiColor))
                    Text("DVSA lists a safety recall on this car that hasn’t been checked or fixed. Contact the manufacturer or one of its dealers. You won’t usually have to pay.")
                        .font(.subheadline)
                    Link("Check the recall on GOV.UK", destination: Self.checker).buttonStyle(.quiet)
                }
            }
        }
    }
}

/// What the records say about the car: its last MOT, and whether the ULEZ charge probably applies. Shows only what came back.
struct CarDetails: View {
    let record: PlateRecord?
    let now: Date
    private static let history = URL(string: "https://www.gov.uk/check-mot-history")!

    var body: some View {
        if let record {
            if let test = record.lastTest, let day = test.day { lastTest(test, on: day) }
            if record.recall == false { Text("DVSA lists no outstanding safety recall on this car.").font(.footnote).foregroundStyle(.secondary) }
            if let ulez = ULEZ(record.facts, now: now) { estimate(ulez) }
        }
    }

    private func lastTest(_ test: MOTTest, on day: String) -> some View {
        RowGroup(title: "Last MOT") {
            row(test.passed ? "Passed on \(day)" : "Failed on \(day)", nil)
            if !test.passed { Link("See why on GOV.UK", destination: Self.history).font(.subheadline.weight(.semibold)).frame(minHeight: 44) }
            if let advisories = test.advisories {
                if advisories.isEmpty {
                    row("No advisories", nil)
                } else if advisories.count <= 3 {
                    VStack(alignment: .leading, spacing: 6) { Text(advisoryTitle(advisories)).font(.headline); list(advisories) }
                } else {
                    DisclosureGroup { list(advisories).padding(.top, 6) } label: { Text(advisoryTitle(advisories)).font(.headline).foregroundStyle(Color.primary) }
                }
            }
            if let mileage = test.mileageText { row(mileage, "Mileage at that test, \(day)") }
        }
    }

    private func advisoryTitle(_ advisories: [String]) -> String { advisories.count == 1 ? "1 advisory" : "\(advisories.count) advisories" }

    /// In DVSA's own words.
    private func list(_ advisories: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(advisories.enumerated()), id: \.offset) { _, text in
                Text(text).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func estimate(_ ulez: ULEZ) -> some View {
        RowGroup(title: "Driving in the ULEZ") {
            row(ulez.headline, ulez.why)
            VStack(alignment: .leading, spacing: 8) {
                Text(ulez.answer == .check ? "The zone covers nearly all of Greater London. TfL’s checker knows for certain. A car left parked all day isn’t charged."
                     : "Our estimate from your car’s records. The zone covers nearly all of Greater London. Check with TfL to be certain. A car left parked all day isn’t charged.")
                    .font(.footnote).foregroundStyle(.secondary)
                Link("Open TfL’s vehicle checker", destination: ULEZ.checker).buttonStyle(.quiet)
            }
        }
    }

    private func row(_ title: String, _ detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.headline)
            if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .combine)
    }
}

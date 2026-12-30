import SwiftUI

/// Where the map's data comes from, reachable from the Layers sheet.
struct SourcesPage: View {
    let pages: SheetPages

    var body: some View {
        SheetPage(title: "Data sources", close: pages.close) {
            RowGroup(title: "Parking") {
                Text("Parking data: London borough councils; streets © OpenStreetMap contributors")
            }
            let sources = (BayStore.index?.sources ?? [:]).sorted { $0.key < $1.key }
            if !sources.isEmpty {
                RowGroup(title: "Single bays and yellow lines") {
                    ForEach(sources, id: \.key) { _, s in
                        VStack(alignment: .leading, spacing: 2) {
                            Text([s.publisher, s.name].compactMap { $0 }.joined(separator: ": "))
                            let detail = [s.licence, s.asOf.map { "data from \($0)" }].compactMap { $0 }
                            ForEach(detail, id: \.self) { Text($0) }.font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            RowGroup(title: "Congestion Charge") {
                Text("Powered by TfL Open Data")
                Text("Contains Ordnance Survey data © Crown copyright and database rights. Open Government Licence v2.0.")
            }
            RowGroup(title: "Your car") {
                Text("MOT: DVSA. Tax: DVLA. Contains public sector information licensed under the Open Government Licence v3.0.")
                Text("Payment deadlines and penalties: TfL, GOV.UK, London Tribunals and Heathrow, checked on 29 December 2026.")
            }
            RowGroup(title: "Car photos") {
                Text("Wikimedia Commons, credited under each photo.")
            }
            RowGroup(title: "Bank holidays") {
                Text("GOV.UK bank holidays, Open Government Licence.")
            }
            RowGroup(title: "Fuel prices") {
                Text("GOV.UK Fuel Finder station prices, Open Government Licence v3.0.")
                Text("Department for Energy Security and Net Zero weekly road fuel prices, Open Government Licence v3.0.")
            }
        }
    }
}

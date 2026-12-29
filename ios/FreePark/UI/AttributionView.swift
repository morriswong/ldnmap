import SwiftUI

/// Where the map's data comes from, reachable from the Layers sheet.
struct AttributionView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Parking") {
                    Text("Parking data: London borough councils; streets © OpenStreetMap contributors")
                }
                let sources = (BayStore.index?.sources ?? [:]).sorted { $0.key < $1.key }
                if !sources.isEmpty {
                    Section("Single bays and yellow lines") {
                        ForEach(sources, id: \.key) { _, s in
                            VStack(alignment: .leading, spacing: 2) {
                                Text([s.publisher, s.name].compactMap { $0 }.joined(separator: ": "))
                                Text([s.licence, s.asOf.map { "data from \($0)" }].compactMap { $0 }.joined(separator: " · "))
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section("Congestion Charge") {
                    Text("Powered by TfL Open Data")
                    Text("Contains Ordnance Survey data © Crown copyright and database rights. Open Government Licence v2.0.")
                }
                Section("Bank holidays") {
                    Text("GOV.UK bank holidays, Open Government Licence.")
                }
                Section("Fuel prices") {
                    Text("GOV.UK Fuel Finder station prices, Open Government Licence v3.0.")
                    Text("Department for Energy Security and Net Zero weekly road fuel prices, Open Government Licence v3.0.")
                }
            }
            .navigationTitle("Data sources")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

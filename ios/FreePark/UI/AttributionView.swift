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
                Section("Congestion Charge") {
                    Text("Powered by TfL Open Data")
                    Text("Contains Ordnance Survey data © Crown copyright and database rights. Open Government Licence v2.0.")
                }
                Section("Bank holidays") {
                    Text("GOV.UK bank holidays, Open Government Licence.")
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

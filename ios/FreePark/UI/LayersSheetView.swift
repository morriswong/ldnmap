import SwiftUI

/// Parking and Congestion Charge switches, the colour key, and the day/time picker. The two
/// switches are remembered between launches (LayerPreferences); the picker's day/time apply
/// straight to the model, matching the website's immediate "Now" vs a chosen time.
struct LayersSheetView: View {
    let model: AppModel
    @State private var prefs = LayerPreferences()
    @State private var pick: DayTimePick
    @State private var showsAttribution = false
    @Environment(\.dismiss) private var dismiss

    init(model: AppModel) {
        self.model = model
        _pick = State(initialValue: DayTimePick(moment: model.moment))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section { dayTimeControls } header: { Text("Show parking for") } footer: {
                    Text("Event days are match and concert days near some stadiums, which have their own hours.")
                }
                Section("What the colours mean") { legend }
                Section("On the map") {
                    Toggle(isOn: parkingBinding) { Label("Parking", systemImage: "parkingsign") }
                    Toggle(isOn: congestionBinding) { Label("Congestion Charge zone", systemImage: "c.circle") }
                }
                .tint(Color(UIColor.signBlue))
                Section {
                    Button("Where the data comes from") { showsAttribution = true }
                }
            }
            .navigationTitle("Map options")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Color(.systemGroupedBackground))   // the map's labels would show through glass
        .sheet(isPresented: $showsAttribution) { AttributionView() }
    }

    private var parkingBinding: Binding<Bool> {
        Binding(
            get: { model.showsParking },
            set: { newValue in
                model.showsParking = newValue
                prefs.showsParking = newValue
                if newValue { Task { await model.reloadStreets() } }
            })
    }

    private var congestionBinding: Binding<Bool> {
        Binding(
            get: { model.showsCongestion },
            set: { newValue in
                model.showsCongestion = newValue
                prefs.showsCongestion = newValue
            })
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 8) {
            legendRow(.ctrl, "Pay to park")
            legendRow(.free, "Free")
            legendRow(.permit, "Permit holders only")
            legendRow(.unknown, "Hours unknown: check the sign")
            legendRow(.tfl, "No parking: red route or yellow line")
            legendRow(.reserved, "Special bays: Blue Badge, loading, car club")
        }
    }

    private func legendRow(_ status: ParkingStatus, _ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: status.symbolName).foregroundStyle(Color(status.uiColor)).frame(width: 26)
            Text(text)
        }
        .accessibilityElement(children: .combine)
    }

    private var dayTimeControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(model.isNow ? "Now" : ClockText.moment(model.moment)).font(.headline)
                Spacer()
                if !model.isNow {
                    Button("Back to now") {
                        model.useNow()
                        pick = DayTimePick(moment: model.moment)
                    }
                    .buttonStyle(.borderless)
                }
            }
            Picker("Day", selection: Binding(get: { pick.day }, set: { pick.day = $0; apply() })) {
                ForEach(DayTimePick.weekdays, id: \.day) { d in Text(d.label).tag(d.day) }
            }
            .pickerStyle(.segmented)
            DatePicker("Time", selection: Binding(get: { pick.time }, set: { pick.setTime($0); apply() }),
                       displayedComponents: .hourAndMinute)
            Toggle("Event day", isOn: Binding(get: { pick.isEventDay }, set: { pick.isEventDay = $0; apply() }))
            Toggle("Bank holiday", isOn: Binding(get: { pick.isBankHoliday }, set: { pick.isBankHoliday = $0; apply() }))
        }
    }

    private func apply() { model.pick(pick.moment) }
}

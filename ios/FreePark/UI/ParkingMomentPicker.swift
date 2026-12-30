import Foundation
import SwiftUI

/// The home page's day/time picker state, kept separate from ParkingMoment so the UI can hold
/// a half-picked value (e.g. a day with no time yet) without it being a bank holiday's "" meaning
/// anything odd. Converts both ways with ParkingMoment.
struct DayTimePick: Equatable {
    var day: Int             // 0 Sunday … 6 Saturday, matching ParkingMoment.day
    var minutes: Int
    var isEventDay: Bool
    var isBankHoliday: Bool  // ticked by hand

    /// Monday-first, matching the website's day <select>.
    static let weekdays: [(day: Int, label: String)] = [
        (1, "Mon"), (2, "Tue"), (3, "Wed"), (4, "Thu"), (5, "Fri"), (6, "Sat"), (0, "Sun"),
    ]
}

extension DayTimePick {
    init(moment: ParkingMoment) {
        day = moment.day
        minutes = moment.minutes
        isEventDay = moment.isEventDay
        isBankHoliday = moment.bankHoliday != nil
    }

    /// ParkingMoment.bankHoliday is "" when ticked by hand, never a date the calendar found.
    var moment: ParkingMoment {
        ParkingMoment(day: day, minutes: minutes, isEventDay: isEventDay,
                      bankHoliday: isBankHoliday ? "" : nil)
    }

    /// Whether it's a bank holiday goes with the day: a tick left from another one would show an ordinary Saturday as free.
    /// It's about the next such day, today included.
    @MainActor mutating func setDay(_ day: Int, rules: RulesProviding, now: Date = .now) {
        self.day = day
        let week = (0..<7).compactMap { ParkedText.london.date(byAdding: .day, value: $0, to: now) }.map { rules.moment(for: $0) }
        isBankHoliday = week.first { $0.day == day }?.bankHoliday != nil
    }

    /// A DatePicker needs a Date; only its hour and minute are read back.
    var time: Date {
        Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now)
            ?? .now
    }

    mutating func setTime(_ date: Date) {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        minutes = (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }
}

/// The day, time, event day and bank holiday controls, inline on the home page so changing the
/// moment the map shows never needs a sheet of its own.
struct ParkingMomentControls: View {
    let model: AppModel
    @State private var pick: DayTimePick

    init(model: AppModel) {
        self.model = model
        _pick = State(initialValue: DayTimePick(moment: model.moment))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Day", selection: Binding(get: { pick.day }, set: { pick.setDay($0, rules: model.rules); apply() })) {
                ForEach(DayTimePick.weekdays, id: \.day) { d in Text(d.label).tag(d.day) }
            }
            .pickerStyle(.segmented)
            DatePicker("Time", selection: Binding(get: { pick.time }, set: { pick.setTime($0); apply() }),
                       displayedComponents: .hourAndMinute)
            Toggle("Event day", isOn: Binding(get: { pick.isEventDay }, set: { pick.isEventDay = $0; apply() }))
            Toggle("Bank holiday", isOn: Binding(get: { pick.isBankHoliday }, set: { pick.isBankHoliday = $0; apply() }))
            Text("Event days are match and concert days near some stadiums, which have their own hours.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        // Until something's picked it follows the clock, or a tick would bring back the time it was opened at.
        .onChange(of: model.isNow ? model.moment : nil) { _, now in if let now { pick = DayTimePick(moment: now) } }
    }

    private func apply() { model.pick(pick.moment) }
}

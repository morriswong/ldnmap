import Foundation

/// The Layers sheet's day/time picker state, kept separate from ParkingMoment so the UI can hold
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

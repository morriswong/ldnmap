import CoreLocation
import Foundation
import Observation

/// The home page's general information: what parking is like around the middle of the map, now or at a time picked on its
/// day bar. Picking a time sets it for the map too.
@MainActor @Observable final class TodayModel {
    enum Area: Equatable {
        case looking, day(AreaDay), noStreets(isLondon: Bool), failed
        /// So much of London is on the map that no one answer fits it.
        case tooWide
    }
    private(set) var area = Area.looking
    private(set) var place: String?
    /// What `area` is about.
    private(set) var centre: CLLocationCoordinate2D?
    private(set) var isInCharge = false
    /// The day bar is showing, under the answer.
    var isOpen = false

    /// A day counted from today, and a quarter of an hour in it.
    struct Pick: Equatable { var day: Int; var quarter: Int; var all: Int { day * AreaDay.quarters + quarter } }
    /// The bar's day. Today's runs from now to the same time tomorrow, and any other from midnight to midnight.
    private var bar = 0
    private var picked: (pick: Pick, moment: ParkingMoment)?
    private(set) var now: Date

    /// Wider than this, in degrees, a third of inner London is in view.
    static let widest = 0.15
    private static let closeBy = 150.0

    private let app: AppModel
    private let name: (CLLocationCoordinate2D) -> String?
    private let clock: () -> Date
    private let isLondon: @MainActor (CLLocationCoordinate2D) -> Bool
    private var streets: AreaStreets?
    private var seq = 0      // the newest request wins

    init(app: AppModel, name: @escaping (CLLocationCoordinate2D) -> String? = PlaceNames.near, clock: @escaping () -> Date = Date.init,
         isLondon: @escaping @MainActor (CLLocationCoordinate2D) -> Bool = { ULEZZone.shared.polygons.isEmpty || ULEZZone.shared.contains($0) }) {
        self.app = app; self.name = name; self.clock = clock; self.isLondon = isLondon
        now = clock()
    }

    // MARK: Where

    /// The map has stopped here. A nudge changes nothing.
    func look(at c: CLLocationCoordinate2D, width: Double) async {
        guard width < Self.widest else {
            seq += 1
            area = .tooWide; place = nil; centre = nil; streets = nil; isInCharge = false
            return
        }
        if let centre, area != .failed, Self.metres(centre, c) < Self.closeBy { return }
        seq += 1
        let mine = seq
        // From a slow network, say so, rather than leave the last place's answer up.
        let notice = Task {
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled, mine == seq { area = .looking; place = name(c) }
        }
        defer { notice.cancel() }
        let found = await load(c)
        guard mine == seq else { return }
        centre = c; streets = found; place = name(c)
        isInCharge = app.rules.isInCongestionZone(c)
        rebuild()
    }

    func retry() async { if let centre { await look(at: centre, width: 0) } }

    private func load(_ c: CLLocationCoordinate2D) async -> AreaStreets? {
        async let bays = app.data.bays(in: AreaStreets.box(around: c, metres: AreaStreets.bayReach))
        // Some streets missing would make a wrong answer look like a right one.
        guard let found = try? await app.data.streets(in: AreaStreets.box(around: c, metres: AreaStreets.reach)) else { return nil }
        let permit = app.permit
        let around = await bays.map { $0.covered(by: permit) }
        return await Task.detached(priority: .userInitiated) {
            AreaStreets(found, ownRules: BaysByStreet.match(BaysByStreet.rules(around), to: found), around: c)
        }.value
    }

    private func rebuild() {
        guard let centre else { return }
        guard let streets else { area = .failed; return }
        guard streets.metres > 0 else { area = .noStreets(isLondon: isLondon(centre)); return }
        area = .day(AreaDay(streets, rules: app.rules, now: now, eventDay: isEventDay ? pick.day : nil, permit: app.permit, permitDays: permitDays))
    }

    /// How many more days the driver's permit is good for; nil when they haven't said.
    var permitDays: Int? { didSet { if permitDays != oldValue { rebuild() } } }
    /// The permit is a new one, or gone: which bays it covers has to be worked out again.
    func permitChanged() async {
        guard let here = centre else { return }
        centre = nil     // or it would be too near to look again
        await look(at: here, width: 0)
    }

    // MARK: When

    private var nowQuarter: Int {
        let c = ParkedText.london.dateComponents([.hour, .minute], from: now)
        return ((c.hour ?? 0) * 60 + (c.minute ?? 0)) / 15
    }
    /// The day picked above the bar, counted from today.
    var day: Int { app.isNow ? 0 : isMine ? bar : pick.day }
    /// The time on the map was picked here.
    private var isMine: Bool { picked?.moment == app.moment }
    /// Where the bar starts, in quarters of an hour since the start of today.
    var start: Int { day == 0 ? nowQuarter : day * AreaDay.quarters }
    /// What the words and the map are about.
    var pick: Pick {
        guard !app.isNow else { return Pick(day: 0, quarter: nowQuarter) }
        if isMine, let picked { return picked.pick }
        // Set from elsewhere: the next time it's that.
        let quarter = app.moment.minutes / 15, weekday = app.rules.moment(for: now).day
        let ahead = (app.moment.day - weekday + 7) % 7
        return Pick(day: ahead, quarter: ahead == 0 ? max(quarter, nowQuarter) : quarter)
    }
    /// Along the bar, from 0 to 95.
    var position: Int { min(AreaDay.quarters - 1, max(0, pick.all - start)) }
    var isEventDay: Bool { !app.isNow && app.moment.isEventDay }
    var isBankHoliday: Bool { app.moment.bankHoliday != nil }

    /// The week from today, as "Today", "Sat", "Sun"…
    var days: [String] {
        let weekday = app.rules.moment(for: now).day
        return (0..<7).map { $0 == 0 ? "Today" : ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"][(weekday + $0) % 7] }
    }

    /// Another day, at the same time. Today is now.
    func choose(day: Int) {
        guard day != 0 else { backToNow(); return }
        let quarter = pick.quarter
        bar = day
        set(Pick(day: day, quarter: quarter), isEventDay: false)
    }

    /// `position`: along the bar, from 0 to 95. The start of today's is now.
    func slide(to position: Int) {
        let at = start + min(AreaDay.quarters - 1, max(0, position))
        if day == 0, at == start, !isEventDay { backToNow(); return }
        if app.isNow { bar = 0 }
        let new = Pick(day: at / AreaDay.quarters, quarter: at % AreaDay.quarters)
        guard app.isNow || new != pick else { return }
        set(new, isEventDay: isEventDay && new.day == pick.day)
    }

    func setEventDay(_ isOn: Bool) {
        if app.isNow { bar = 0 }
        set(pick, isEventDay: isOn)
    }

    func backToNow() {
        let hadEvent = isEventDay
        bar = 0; picked = nil
        app.useNow()
        if hadEvent { rebuild() }
    }

    private func set(_ pick: Pick, isEventDay: Bool) {
        let london = ParkedText.london, noon = london.date(bySettingHour: 12, minute: 0, second: 0, of: now) ?? now
        // From the date, so a bank holiday is known to be one.
        var moment = app.rules.moment(for: london.date(byAdding: .day, value: pick.day, to: noon) ?? noon)
        moment.minutes = pick.quarter * 15
        moment.isEventDay = isEventDay
        let changes = isEventDay != self.isEventDay
        picked = (pick, moment)
        app.pick(moment)
        if changes { rebuild() }
    }

    /// Call every minute, and when the app comes back.
    func tick() {
        let before = now
        now = clock()
        let london = ParkedText.london, isNewDay = !london.isDate(before, inSameDayAs: now)
        // The days are counted from today, so a pick made yesterday is a day nearer, or gone.
        if isNewDay { backToNow(); rebuild() }
        else if !app.isNow, let picked, picked.pick.all < nowQuarter { backToNow() }
    }

    /// Home afresh.
    func close() { isOpen = false; if !app.isNow { backToNow() } }

    private static func metres(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        CLLocation(latitude: a.latitude, longitude: a.longitude).distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }
}

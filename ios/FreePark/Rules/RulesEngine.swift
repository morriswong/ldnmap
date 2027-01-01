import CoreLocation
import Foundation
import JavaScriptCore

/// Runs the website's own parking-rules.js and congestion.js in one JSContext, so the app and the
/// site share the one rule logic (periods, event days, bank holidays, the Congestion Charge).
/// Card wording (headline, rows) is built here in Swift from the same rules.json data the JS reads,
/// but every day/time decision (isControlled, nextChange, bankHolidayPolicy, the CCZ functions)
/// goes through JavaScriptCore so the two never drift apart.
@MainActor final class RulesEngine: RulesProviding {
    private let ctx: JSContext
    private let rulesFile: RulesFile
    /// Rules whose hours differ on match or event days, whether or not the data says how.
    private let eventKeys: Set<String>
    /// Prices already worked out for the car last asked about: a search asks for the same few hundreds of times.
    private var tariffs: (car: CarFacts?, found: [String: Tariff?]) = (nil, [:])
    /// Set by the exception handler; cleared (and asserted on in debug) the next time it's read.
    private var jsErrorFlag = false

    init() {
        guard let context = JSContext() else { fatalError("JavaScriptCore unavailable") }
        // A temporary handler for the setup calls below, before `self` exists to capture.
        context.exceptionHandler = { ctx, exception in
            ctx?.exception = nil   // don't let a leftover exception fail the next unrelated call
            #if DEBUG
            assertionFailure("JS exception while loading rules: \(exception?.toString() ?? "unknown")")
            #endif
        }
        self.ctx = context

        func scriptURL(_ name: String, _ ext: String) -> URL {
            guard let url = Bundle.freePark.url(forResource: name, withExtension: ext) else {
                fatalError("Missing bundled resource \(name).\(ext)")
            }
            return url
        }
        func scriptText(_ name: String, _ ext: String) -> String {
            guard let text = try? String(contentsOf: scriptURL(name, ext), encoding: .utf8) else {
                fatalError("Couldn't read \(name).\(ext)")
            }
            return text
        }
        func jsonObject(_ name: String, _ ext: String) -> Any {
            let data = (try? Data(contentsOf: scriptURL(name, ext))) ?? Data()
            guard let obj = try? JSONSerialization.jsonObject(with: data) else {
                fatalError("Couldn't parse \(name).\(ext)")
            }
            return obj
        }

        context.evaluateScript(scriptText("parking-rules", "js"))
        context.evaluateScript(scriptText("congestion", "js"))
        // Glue, not rule logic: lets statuses(at:) make one JS call instead of one per rule. It only
        // calls the website's own isControlled(), never reimplements it.
        context.evaluateScript("""
        function __allStatuses(day, minutes, isEventDay, bankHoliday) {
          var out = {};
          if (!parkingRules) return out;
          Object.keys(parkingRules.rules).forEach(function(k) {
            out[k] = isControlled(k, day, minutes, isEventDay, bankHoliday);
          });
          return out;
        }
        """)

        // Read once, for both the wording here and the JS: this runs before the app can show anything.
        var rulesJSON = jsonObject("rules", "json")
        let decoded = RulesFile(rulesJSON)
        // Many councils only say in words that match or event days are different.
        var withEvents: Set<String> = [], inWordsOnly: Set<String> = []
        for (key, rule) in decoded.rules {
            if rule.event != nil { withEvents.insert(key) }
            else if BayText.mentionsEventDays(rule.hours) || BayText.mentionsEventDays(rule.note) { inWordsOnly.insert(key) }
        }
        if var all = rulesJSON as? [String: Any], var rules = all["rules"] as? [String: Any] {
            // Each bay's hours are a rule too, so its status comes from the same JS as the zones'.
            if let url = BayStore.folder?.appendingPathComponent("index.json"), let data = try? Data(contentsOf: url),
               let bayRules = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["rules"] as? [String: Any] {
                rules.merge(bayRules) { zone, _ in zone }
                for (key, value) in bayRules {
                    guard let rule = value as? [String: Any], rule["event"] is [String: Any] else { continue }
                    withEvents.insert(key)
                    // "Zone N Mon-Fri 7.30am-6.30pm and QEOP Stadium events": true of the zone, whose own entry can leave it out.
                    let words = (rule["hours"] as? String ?? "").split(separator: " ")
                    if words.count > 1, words[0] == "Zone", let borough = rule["borough"] as? String {
                        let zone = "\(borough):\(words[1])"
                        if let known = decoded.rules[zone], known.event == nil { inWordsOnly.insert(zone) }
                    }
                }
            }
            // The JS then answers "unknown" for an event day it has no hours for, as it does for such bays,
            // instead of an ordinary day's "free".
            for key in inWordsOnly {
                guard var rule = rules[key] as? [String: Any] else { continue }
                rule["event"] = ["hours": "Different on event days: check the sign", "periods": NSNull()] as [String: Any]
                rules[key] = rule
            }
            all["rules"] = rules
            rulesJSON = all
        }
        if let setParkingRules = context.objectForKeyedSubscript("setParkingRules"),
           let rulesValue = JSValue(object: rulesJSON, in: context) {
            setParkingRules.call(withArguments: [rulesValue])
        }

        let cczJSON = jsonObject("ccz", "geojson")
        if let ccSetZone = context.objectForKeyedSubscript("ccSetZone"),
           let cczValue = JSValue(object: cczJSON, in: context) {
            ccSetZone.call(withArguments: [cczValue])
        }

        let bankHolidaysObj = jsonObject("bank-holidays", "json")
        let bankHolidayDates = (bankHolidaysObj as? [String: Any])?["dates"] ?? []
        if let ccSetBankHolidays = context.objectForKeyedSubscript("ccSetBankHolidays"),
           let bhValue = JSValue(object: bankHolidayDates, in: context) {
            ccSetBankHolidays.call(withArguments: [bhValue])
        }

        self.rulesFile = decoded
        self.eventKeys = withEvents.union(inWordsOnly)

        // Now self exists: every later call sets jsErrorFlag instead of silently losing the exception.
        context.exceptionHandler = { [weak self] ctx, exception in
            ctx?.exception = nil
            self?.jsErrorFlag = true
            let message = exception?.toString() ?? "unknown JS exception"
            #if DEBUG
            assertionFailure("JS exception: \(message)")
            #else
            _ = message
            #endif
        }
    }

    // MARK: - RulesProviding

    func moment(for date: Date) -> ParkingMoment {
        guard let dayTime = callJS("londonDayTime", [date as NSDate])?.toDictionary(),
              let day = (dayTime["day"] as? NSNumber)?.intValue,
              let minutes = (dayTime["minutes"] as? NSNumber)?.intValue
        else { return ParkingMoment(day: 0, minutes: 0) }
        var bankHoliday: String?
        if let bh = callJS("bankHolidayOn", [date as NSDate]), bh.isString { bankHoliday = bh.toString() }
        return ParkingMoment(day: day, minutes: minutes, isEventDay: false, bankHoliday: bankHoliday)
    }

    func statuses(at moment: ParkingMoment) -> [String: ParkingStatus] {
        guard let result = callJS("__allStatuses", [moment.day, moment.minutes, moment.isEventDay, bankHolidayArg(moment.bankHoliday)]),
              let dict = result.toDictionary()
        else { return [:] }
        var out: [String: ParkingStatus] = [:]
        out.reserveCapacity(dict.count)
        for (key, value) in dict {
            guard let k = key as? String, let v = value as? String else { continue }
            out[k] = ParkingStatus(rawValue: v) ?? .unknown
        }
        return out
    }

    func hasEventDays(ruleKey: String) -> Bool { eventKeys.contains(ruleKey) }

    func rate(ruleKey: String) -> HourlyRate? { tariff(ruleKey: ruleKey, car: nil)?.rate }

    func tariff(ruleKey: String, car: CarFacts?) -> Tariff? {
        if tariffs.car != car { tariffs = (car, [:]) }
        if let known = tariffs.found[ruleKey] { return known }
        let found = findTariff(ruleKey: ruleKey, car: car)
        tariffs.found[ruleKey] = .some(found)
        return found
    }

    private func findTariff(ruleKey: String, car: CarFacts?) -> Tariff? {
        guard let rule = rulesFile.rules[ruleKey] else {
            // A zone the council splits by hours ("E (1)", "E (2)") has a price of its own only when its parts agree.
            let parts = (1...9).map { "\(ruleKey) (\($0))" }.filter { rulesFile.rules[$0] != nil }.map { findTariff(ruleKey: $0, car: car) }
            guard let first = parts.first, parts.allSatisfy({ $0 == first }) else { return nil }
            return first
        }
        guard let t = tariffFacts(ruleKey: ruleKey, car: car), let min = (t["min"] as? NSNumber)?.doubleValue else { return nil }
        let charges = rulesFile.boroughs[rule.borough]?.charges
        let isForCar = (t["forCar"] as? NSNumber)?.boolValue ?? false
        return Tariff(min: min, max: (t["max"] as? NSNumber)?.doubleValue, exact: (t["exact"] as? NSNumber)?.boolValue ?? false,
                      by: t["by"] as? String, forCar: isForCar, dieselsPayMore: !isForCar && Self.dieselsPayMore(charges) && !coversDiesels(ruleKey, upTo: (t["max"] as? NSNumber)?.doubleValue))
    }

    /// tariffForCar() when there's a car to ask about and the bundled script has it, else ruleTariff().
    private func tariffFacts(ruleKey: String, car: CarFacts?) -> [AnyHashable: Any]? {
        if let car, let fn = ctx.objectForKeyedSubscript("tariffForCar"), !fn.isUndefined {
            var facts: [String: Any] = [:]
            if let v = car.fuel { facts["fuel"] = v }
            if let v = car.engineSize { facts["engineSize"] = v }
            if let v = car.firstUsed { facts["firstUsed"] = v }
            if let v = car.co2 { facts["co2"] = v }
            if let v = car.euro { facts["euro"] = v }
            if let found = callJS("tariffForCar", [ruleKey, facts])?.toDictionary() { return found }
        }
        return callJS("ruleTariff", [ruleKey])?.toDictionary()
    }

    /// Some councils' ranges already go up to what a diesel pays, so there's no more to warn of.
    private func coversDiesels(_ ruleKey: String, upTo max: Double?) -> Bool {
        // No "forCar" is ruleTariff() answering, which leaves diesel surcharges out.
        guard let max, let diesel = tariffFacts(ruleKey: ruleKey, car: CarFacts(fuel: "DIESEL")), diesel["forCar"] != nil,
              let most = (diesel["max"] as? NSNumber)?.doubleValue else { return false }
        return most <= max
    }

    /// Some councils give the diesel surcharge as a number, others only in their note. "No diesel surcharge" isn't one.
    private static func dieselsPayMore(_ charges: ChargesData?) -> Bool {
        if charges?.dieselPerHour != nil { return true }
        return (charges?.note ?? "").replacingOccurrences(of: #"\bno\b[^.]*"#, with: "", options: [.regularExpression, .caseInsensitive])
            .range(of: "diesel", options: .caseInsensitive) != nil
    }

    func congestion(at date: Date) -> CongestionStatus {
        guard let result = callJS("ccStatusAt", [date as NSDate]), let dict = result.toDictionary() else {
            return CongestionStatus(isCharging: false, text: "")
        }
        let charging = (dict["charging"] as? NSNumber)?.boolValue ?? false
        if charging, let until = dict["until"] as? Date {
            return CongestionStatus(isCharging: true, text: "Congestion Charge applies until " + ccClockText(until))
        }
        if let next = dict["next"] as? Date {
            let word = ccDayWordText(next, from: date)
            let text = "No Congestion Charge until " + ccClockText(next) + (word.isEmpty ? "" : " " + word)
            return CongestionStatus(isCharging: false, text: text)
        }
        return CongestionStatus(isCharging: false, text: "No Congestion Charge now")
    }

    func congestionLine(for moment: ParkingMoment) -> String? { congestionStatus(for: moment)?.text }
    func congestionStatus(for moment: ParkingMoment) -> CongestionStatus? { congestionStatus(for: moment, now: Date()) }

    /// A picked time is a day of the week with no date, but the charge depends on the date: there's none from Christmas to
    /// New Year, and bank holidays start later. So this is about the next such day (today's own time included), and passes
    /// over a bank holiday the moment isn't on.
    func congestionStatus(for moment: ParkingMoment, now: Date) -> CongestionStatus? {
        let london = ParkedText.london, today = london.startOfDay(for: now)
        var next: Date?
        for offset in 0...21 {
            // The app's "now" can be a little behind the clock.
            guard let day = london.date(byAdding: .day, value: offset, to: today),
                  let date = london.date(bySettingHour: moment.minutes / 60, minute: moment.minutes % 60, second: 0, of: day),
                  date > now.addingTimeInterval(-1800) else { continue }
            let there = self.moment(for: date)
            guard there.day == moment.day else { continue }
            if next == nil { next = date }
            guard let holiday = moment.bankHoliday else {
                if there.bankHoliday == nil { return chargeStatus(at: date) }
                continue
            }
            if offset <= 7, let found = there.bankHoliday, holiday.isEmpty || holiday == found { return chargeStatus(at: date) }
        }
        // A bank holiday ticked by hand on a day that isn't one: the charge keeps its bank holiday hours.
        guard moment.bankHoliday != nil, let next, let iso = callJS("londonDate", [next as NSDate])?.toString() else { return nil }
        guard callJS("ccChargingHours", [iso]) != nil,
              let start = scriptNumber("CCZ_HOURS", "weekend", "start"), let end = scriptNumber("CCZ_HOURS", "weekend", "end")
        else { return chargeStatus(at: next) }
        let minutes = Double(moment.minutes)
        if minutes >= start, minutes < end { return charged }
        return minutes < start ? CongestionStatus(isCharging: false, text: "No Congestion Charge until " + clockText(Int(start)), freeUntil: clockText(Int(start))) : chargeStatus(at: next)
    }

    /// Only ever "until": coming in free and leaving in charging hours still costs the day's charge.
    private func chargeStatus(at date: Date) -> CongestionStatus? {
        guard let dict = callJS("ccStatusAt", [date as NSDate])?.toDictionary(), let charging = (dict["charging"] as? NSNumber)?.boolValue else { return nil }
        if charging { return charged }
        guard let next = dict["next"] as? Date else { return nil }
        // "Tomorrow" would be read from today, not from the time picked.
        var word = ccDayWordText(next, from: date)
        if word == "tomorrow" { word = Self.days[moment(for: next).day] }
        let until = ccClockText(next) + (word.isEmpty ? "" : " " + word)
        return CongestionStatus(isCharging: false, text: "No Congestion Charge until " + until, freeUntil: until)
    }

    private var charged: CongestionStatus {
        let price = scriptNumber("CCZ_PRICES", "standard", "daily").map(moneyText)
        return CongestionStatus(isCharging: true, text: "+ \(price.map { $0 + " " } ?? "")Congestion Charge", price: price)
    }

    func isInCongestionZone(_ c: CLLocationCoordinate2D) -> Bool {
        callJS("ccInZone", [c.longitude, c.latitude])?.toBool() ?? false
    }

    func councilName(_ borough: String) -> String? { rulesFile.boroughs[borough]?.name }

    func card(for selection: MapSelection, at moment: ParkingMoment) -> ParkingCard { card(for: selection, at: moment, car: nil) }

    func card(for selection: MapSelection, at moment: ParkingMoment, car: CarFacts?) -> ParkingCard {
        switch selection {
        case .bay(let bay): return bayCard(bay, moment: moment, car: car)
        case .zone(let zone):
            if zone.isOutline { return boroughCard(for: zone, at: moment) }
            let boroughName = rulesFile.boroughs[zone.borough]?.name
            let subtitle = "Controlled parking zone" + (boroughName.map { " · " + $0 } ?? "")
            guard let ruleKey = zone.ruleKey else {
                return ParkingCard(title: "Zone \(zone.zone)", subtitle: subtitle, status: .unknown,
                    statusText: Self.pills[.unknown]!, headline: nil, rows: [], sourceURL: nil,
                    checked: rulesFile.boroughs[zone.borough]?.checked)
            }
            return ruleCard(title: "Zone \(zone.zone)", subtitle: subtitle, ruleKey: ruleKey, zoneCode: zone.zone,
                isRedRoute: false, isZoneCard: true, moment: moment, car: car)
        case .street(let street, _):
            let boroughName = rulesFile.boroughs[street.borough]?.name
            if let noZone = street.noZone { return noZoneCard(street, noZone, council: boroughName) }
            let rule = rulesFile.rules[street.ruleKey]
            let special = (rule?.streets?.isEmpty == false) ? rule : nil
            var subtitle = "Zone \(street.zone)"
            if let name = special?.name { subtitle += " · \(name)" }
            if let bn = boroughName { subtitle += " · \(bn)" }
            let title = street.name ?? "Unnamed street"
            return ruleCard(title: title, subtitle: subtitle, ruleKey: street.ruleKey, zoneCode: street.zone,
                isRedRoute: street.isRedRoute, isZoneCard: false, moment: moment, car: car)
        }
    }

    /// A street outside every zone on the map. There's nothing to say it's free, so it never does.
    private func noZoneCard(_ street: StreetFeature, _ noZone: StreetFeature.NoZone, council: String?) -> ParkingCard {
        let title = street.name ?? "Unnamed street"
        if street.isRedRoute {
            return ruleCard(title: title, subtitle: council ?? "", ruleKey: "", zoneCode: "", isRedRoute: true, isZoneCard: false,
                            moment: ParkingMoment(day: 0, minutes: 0), car: nil)
        }
        let headline: String, note: String
        switch noZone {
        case .noneKnown:
            headline = "No parking zone here that we know of"
            note = "Go by what’s on the street: yellow lines, signs and marked bays. In London, don’t park on the pavement unless a sign says you can."
        case .noParking:
            return ParkingCard(title: title, subtitle: council, status: .tfl, statusText: "No parking", headline: "At any time, on either side",
                               rows: [.init(label: "Note", value: "From OpenStreetMap, not the council, so check for double yellow lines.")],
                               sourceURL: nil, checked: nil)
        case .notAllMapped:
            headline = "Some of \(council.map { $0 + "’s" } ?? "the council’s") parking zones aren’t on this map"
            note = "This street could be in one. Look for a zone sign where you turn in, then go by yellow lines, signs and marked bays."
        }
        return ParkingCard(title: title, subtitle: council, status: .unknown, statusText: "Check the signs", headline: headline,
                           rows: [.init(label: "Note", value: note)], sourceURL: nil, checked: nil)
    }

    // MARK: - A parked car

    /// Each day is asked about on its own date, so a bank holiday later in the stay counts (the JS's own
    /// stayFromNow() treats every day after the first as an ordinary one).
    func stay(ruleKey: String?, isLine: Bool, maxStayMin: Int?, usesRuleMaxStay: Bool, from start: Date) -> (start: ParkedKind, steps: [ParkedStep]) {
        guard let ruleKey else { return (.noParking, []) }
        let london = ParkedText.london
        var runs: [ParkedPlan.Run] = []
        let today = london.startOfDay(for: start)
        for offset in 0..<ParkedPlan.days {
            guard let day = london.date(byAdding: .day, value: offset, to: today), let noon = london.date(byAdding: .hour, value: 12, to: day) else { break }
            let m = moment(for: noon)
            let from = offset == 0 ? moment(for: start).minutes : 0
            let found = callJS("staySegments", [ruleKey, m.day, from, 1440 - from, false, bankHolidayArg(m.bankHoliday)])?.toArray() ?? []
            guard !found.isEmpty else { runs.append(.init(start: offset == 0 ? start : day, kind: .check)); break }
            for (i, any) in found.enumerated() {
                let d = any as? [String: Any]
                let minute = from + ((d?["start"] as? NSNumber)?.intValue ?? 0)
                let status = (d?["status"] as? String).flatMap(ParkingStatus.init(rawValue:)) ?? .unknown
                let kind = ParkedPlan.kind(status, isLine: isLine)
                guard kind != runs.last?.kind else { continue }
                let at = offset == 0 && i == 0 ? start : london.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day) ?? day
                runs.append(.init(start: at, kind: kind))
            }
        }
        let end = london.date(byAdding: .day, value: ParkedPlan.days, to: today) ?? start
        let max = maxStayMin ?? (usesRuleMaxStay ? maxStay(ruleKey: ruleKey) : nil)
        return (runs.first?.kind ?? .check, ParkedPlan.steps(runs, end: end, maxStayMin: max))
    }

    /// nil only when the council gives no longest stay: words the JS can't read as one length are still a limit.
    private func maxStay(ruleKey: String) -> Int? {
        if let minutes = callJS("ruleMaxStayMin", [ruleKey])?.toNumber()?.intValue { return minutes }
        guard let rule = rulesFile.rules[ruleKey] else { return nil }
        return (rule.maxStay ?? rulesFile.boroughs[rule.borough]?.maxStayDefault).flatMap(ParkedPlan.shortestStay)
    }

    // MARK: - JS calls

    /// Calls a global JS function by name, with values bridged directly (no string-built scripts).
    /// Returns nil, clearing the error flag, on a missing function or a JS exception: callers must
    /// treat nil as "unknown", never as a free/clear answer.
    private func callJS(_ name: String, _ args: [Any]) -> JSValue? {
        guard let fn = ctx.objectForKeyedSubscript(name), !fn.isUndefined else {
            #if DEBUG
            assertionFailure("Missing JS function \(name)")
            #endif
            return nil
        }
        let result = fn.call(withArguments: args)
        if jsErrorFlag { jsErrorFlag = false; return nil }
        guard let result, !result.isUndefined, !result.isNull else { return nil }
        return result
    }

    /// A number from the scripts' own tables; nil when it isn't there.
    private func scriptNumber(_ path: String...) -> Double? {
        var value: JSValue? = ctx.globalObject
        for name in path {
            guard let table = value, !table.isUndefined, !table.isNull else { return nil }
            value = table.objectForKeyedSubscript(name)
        }
        guard let value, value.isNumber else { return nil }
        return value.toDouble()
    }

    private func bankHolidayArg(_ bh: String?) -> Any {
        guard let bh else { return false }
        return bh.isEmpty ? true : bh
    }

    private func ccClockText(_ date: Date) -> String {
        callJS("ccClock", [date as NSDate])?.toString() ?? ""
    }
    private func ccDayWordText(_ date: Date, from: Date) -> String {
        callJS("ccDayWord", [date as NSDate, from as NSDate])?.toString() ?? ""
    }

    private struct NextChange { let day: Int; let minutes: Int; let status: String; let inDays: Int }
    private func nextChangeFor(ruleKey: String, moment: ParkingMoment) -> NextChange? {
        guard let dict = callJS("nextChange", [ruleKey, moment.day, moment.minutes, moment.isEventDay, bankHolidayArg(moment.bankHoliday),
                                               laterHolidays(after: moment)])?.toDictionary(),
              let day = (dict["day"] as? NSNumber)?.intValue,
              let minutes = (dict["minutes"] as? NSNumber)?.intValue,
              let status = dict["status"] as? String,
              let inDays = (dict["inDays"] as? NSNumber)?.intValue
        else { return nil }
        return NextChange(day: day, minutes: minutes, status: status, inDays: inDays)
    }

    /// Which date a moment stands for depends on today's. Tests set their own.
    var clock: () -> Date = { Date() }
    private var later: (moment: ParkingMoment, minute: Int, holidays: [Any])?

    /// Which of the seven days after `moment` are bank holidays, as nextChange() takes them: on New Year's Eve, "Pay to park
    /// from Fri" is wrong. A moment has no date, so it's the next such day, passing over a bank holiday the moment isn't on.
    private func laterHolidays(after moment: ParkingMoment) -> [Any] {
        let now = clock(), minute = Int(now.timeIntervalSince1970 / 60)
        if let later, later.moment == moment, later.minute == minute { return later.holidays }
        let london = ParkedText.london, today = london.startOfDay(for: now), minutes = self.moment(for: now).minutes
        func noon(_ days: Int) -> ParkingMoment? {
            london.date(byAdding: .day, value: days, to: today).flatMap { london.date(byAdding: .hour, value: 12, to: $0) }.map { self.moment(for: $0) }
        }
        let start = (0...21).first { days in
            // The app's "now" can be a little behind the clock.
            guard let there = noon(days), there.day == moment.day, days > 0 || moment.minutes > minutes - 30 else { return false }
            guard let holiday = moment.bankHoliday else { return there.bankHoliday == nil }
            return holiday.isEmpty || holiday == there.bankHoliday
        }
        let holidays: [Any] = start.map { start in (1...7).map { bankHolidayArg(noon(start + $0)?.bankHoliday) } } ?? []
        later = (moment, minute, holidays)
        return holidays
    }

    private func statusFor(ruleKey: String, moment: ParkingMoment) -> ParkingStatus {
        guard let s = callJS("isControlled", [ruleKey, moment.day, moment.minutes, moment.isEventDay, bankHolidayArg(moment.bankHoliday)])?.toString()
        else { return .unknown }
        return ParkingStatus(rawValue: s) ?? .unknown
    }

    /// nil when the rule, and its borough, have no bank holiday policy recorded: never guessed.
    private func bankHolidayPolicyFor(ruleKey: String) -> String? {
        guard let ruleObj = callJS("parkingRule", [ruleKey]) else { return nil }
        return callJS("bankHolidayPolicy", [ruleObj])?.toString()
    }

    // MARK: - Card wording (ported from app.js's parkingClock/Money/HolidayExcept/MaxStay/Headline,
    // which aren't part of the shared parking-rules.js; the day/time facts they're built from still
    // come from the JS calls above.)

    private static let days = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    private static let pills: [ParkingStatus: String] = [
        .ctrl: "Pay to park", .free: "Free", .permit: "Permit holders only",
        .unknown: "Hours unknown", .tfl: "Red route", .reserved: "Not for general parking"
    ]
    private static let nextWord: [String: String] = ["ctrl": "pay to park", "free": "free", "permit": "permit holders only",
                                                    "unknown": "check the sign"]
    private static let holidayNames: [String: String] = ["12-25": "Christmas Day", "12-26": "Boxing Day", "01-01": "New Year’s Day"]

    private func clockText(_ minutes: Int) -> String {
        if minutes == 0 { return "midnight" }
        var h = minutes / 60
        let m = minutes % 60
        let ap = h < 12 ? "am" : "pm"
        h = h % 12 == 0 ? 12 : h % 12
        return "\(h)" + (m != 0 ? ":" + String(format: "%02d", m) : "") + ap
    }

    private func moneyText(_ x: Double) -> String {
        let cents = Int((x * 100).rounded())
        if cents % 100 == 0 { return "£\(cents / 100)" }
        return "£" + String(format: "%.2f", x)
    }

    private func holidayExceptText(_ list: [String]?) -> String {
        let names = (list ?? []).map { Self.holidayNames[$0] ?? $0 }
        guard !names.isEmpty else { return "" }
        if names.count > 1 { return ", except " + names.dropLast().joined(separator: ", ") + " and " + names.last! }
        return ", except " + names[0]
    }

    private func maxStayText(rule: RuleData, borough: BoroughData?, usingEvent: Bool) -> String {
        let own = usingEvent ? rule.event?.maxStay : rule.maxStay
        if let own, !own.isEmpty { return own }
        if let def = borough?.maxStayDefault, !def.isEmpty { return def + " (council default)" }
        return ""
    }

    /// The price for a headline, nil when the data has none. A single price is what the council gives for the zone or the
    /// whole borough, and streets inside it can differ, so it's "about", or "from" where diesels pay more.
    private func priceText(_ t: Tariff?, isBay: Bool) -> String? {
        guard let t else { return nil }
        let text = BayText.hourly(t.rate), car = t.forCar ? " for your car" : ""
        if t.max != t.min || (t.forCar && t.exact && !isBay) { return text + car }
        return (t.dieselsPayMore ? "from " : "about ") + text + car
    }

    /// The same for a row of its own, with what it depends on.
    private func priceRow(_ t: Tariff, isBay: Bool) -> ParkingCard.Row? {
        guard var text = priceText(t, isBay: isBay) else { return nil }
        if t.max != t.min, let by = t.by { text += ", by \(by)" }
        if t.dieselsPayMore, t.by != "fuel" { text += "\nDiesel cars can pay more" }
        text += isBay ? "\nThis is the zone’s rate. The sign has this bay’s own." : "\nStreets can differ, so check the sign"
        return .init(label: "Price", value: Self.sentence(text))
    }

    private static func sentence(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    /// Said beside the answer itself: on a match or event day the answer can be wrong.
    private func eventLine(hasEventDays: Bool, knowsEventHours: Bool, moment: ParkingMoment) -> String? {
        guard hasEventDays else { return nil }
        guard moment.isEventDay else { return BayText.eventHoursDiffer }
        return knowsEventHours ? nil : "The event-day hours aren’t in the data: check the sign"
    }

    private func headline(_ bits: [String], eventLine: String?) -> String? {
        let lines = [Self.sentence(bits.joined(separator: " · ")), eventLine ?? ""].filter { !$0.isEmpty }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    private func headlineBits(ruleKey: String, rule: RuleData, borough: BoroughData?, status: ParkingStatus,
                              usingEvent: Bool, tariff: Tariff?, moment: ParkingMoment) -> [String] {
        var bits: [String] = []
        if status == .ctrl {
            var max = maxStayText(rule: rule, borough: borough, usingEvent: usingEvent)
            let suffix = " (council default)"
            if max.hasSuffix(suffix) { max = String(max.dropLast(suffix.count)) }
            if !max.isEmpty, max.count <= 16 { bits.append("up to " + max) }
            bits.append(priceText(tariff, isBay: false) ?? BayText.seePrice)
        }
        if status != .unknown, let nx = nextChangeFor(ruleKey: ruleKey, moment: moment), let word = Self.nextWord[nx.status] {
            let dayPrefix = nx.inDays != 0 ? Self.days[nx.day] + " " : ""
            bits.append(word + " from " + dayPrefix + clockText(nx.minutes))
        }
        return bits
    }

    // MARK: - Card building

    /// What the bay's own sign should say. Anything the council's data leaves out is said to be missing.
    private func bayCard(_ bay: BayFeature, moment: ParkingMoment, car: CarFacts?) -> ParkingCard {
        let status = bay.status(bay.ruleKey.map { [$0: statusFor(ruleKey: $0, moment: moment)] } ?? [:])
        let borough = rulesFile.boroughs[bay.borough]
        var pill = Self.pills[status]!
        if status == .tfl { pill = "No parking" }
        if status == .unknown { pill = "Check the sign" }
        if status == .reserved { pill = "\(bay.name) only" }

        let isPaid = ["paid", "shared"].contains(bay.kind)
        let zoneTariff = isPaid && bay.price == nil ? bay.zone.flatMap { tariff(ruleKey: "\(bay.borough):\($0)", car: car) } : nil
        var bits: [String] = []
        if let max = bay.maxStayMin, status == .ctrl || bay.kind == "limited" { bits.append("up to " + BayText.duration(max)) }
        if isPaid, status == .ctrl {
            let own = bay.price.flatMap(BayText.hourlyRate).map(BayText.hourly)
            bits.append(own ?? priceText(zoneTariff, isBay: true) ?? BayText.seePrice)
        }
        if let key = bay.ruleKey, status != .unknown, let next = nextChangeFor(ruleKey: key, moment: moment),
           let word = bay.isLine && next.status == "ctrl" ? "no parking" : Self.nextWord[next.status] {
            bits.append(word + " from " + (next.inDays != 0 ? Self.days[next.day] + " " : "") + clockText(next.minutes))
        }
        // The bay's own wording often leaves out what its zone's says.
        let hasEventDays = bay.ruleKey != nil && (BayText.mentionsEventDays(bay.hours) || BayText.mentionsEventDays(bay.text)
            || bay.zone.map { self.hasEventDays(ruleKey: "\(bay.borough):\($0)") } ?? false)

        var rows = [ParkingCard.Row(label: bay.isLine ? "Line" : "Bay", value: bay.name)]
        if let hours = bay.hours { rows.append(.init(label: "Hours", value: BayText.hours(hours))) }
        let takesCars = ["paid", "shared", "limited"].contains(bay.kind)
        if hasEventDays {
            rows.append(.init(label: "Event days", value: "Hours differ: check the sign"))
        }
        if let max = bay.maxStayMin { rows.append(.init(label: "Max stay", value: BayText.duration(max))) }
        else if takesCars { rows.append(.init(label: "Max stay", value: "Not in the data")) }
        if let n = bay.noReturnMin { rows.append(.init(label: "No return within", value: BayText.duration(n))) }
        if let price = bay.price { rows.append(.init(label: "Price", value: BayText.prices(price))) }
        else if let t = zoneTariff, let row = priceRow(t, isBay: true) { rows.append(row) }
        else if isPaid { rows.append(.init(label: "Price", value: "Not in the data")) }
        if let code = bay.payCode { rows.append(.init(label: "Pay by phone", value: "Location \(code)")) }
        if let text = bay.text, text.caseInsensitiveCompare(bay.name) != .orderedSame {
            rows.append(.init(label: "Full wording", value: text))
        }
        if status == .unknown {
            rows.append(.init(label: "Note", value: "The data doesn’t settle this time, so go by the sign."))
        }
        if bay.kind == "single_yellow" || status == .free {
            rows.append(.init(label: "Note", value: "Look for loading or other signs on the same stretch."))
        }
        let place = [bay.zone.map { "Zone \($0)" }, borough?.name].compactMap { $0 }.joined(separator: " · ")
        return ParkingCard(title: bay.street ?? bay.name, subtitle: place, status: status, statusText: pill,
                           headline: headline(bits, eventLine: eventLine(hasEventDays: hasEventDays, knowsEventHours: false, moment: moment)), rows: rows,
                           sourceURL: BayStore.index?.sources[bay.source]?.url.flatMap(URL.init(string:)), checked: bay.asOf,
                           sign: sign(for: bay), day: bay.ruleKey.map { daySpans($0, moment: moment, noParking: bay.isLine) } ?? [])
    }

    private func sign(for bay: BayFeature) -> ParkingSign? {
        guard let hours = bay.hours, bay.kind != "other" else { return nil }
        let symbols = ["disabled": "figure.roll", "loading": "shippingbox.fill", "motorcycle": "motorcycle.fill",
                       "ev": "ev.charger.fill", "carclub": "car.2.fill", "taxi": "car.fill", "bus": "bus.fill"]
        let who = ["paid": "Pay here", "shared": "Permit holders or pay here", "permit": "Permit holders only",
                   "free": "Free parking", "limited": "Free, time limited", "single_yellow": "No parking"]
        return ParkingSign(symbol: bay.isLine ? .noWaiting : symbols[bay.kind].map { .named($0) } ?? .parking,
                           who: who[bay.kind] ?? (bay.isLine ? "No parking" : bay.name + " only"),
                           hours: BayText.signHours(hours), maxStay: bay.maxStayMin.map(BayText.duration),
                           noReturn: bay.noReturnMin.map(BayText.duration), payCode: bay.payCode)
    }

    /// Asked for two weeks at a time, for every rule around a place, and there are only so many kinds of day.
    private struct DayKey: Hashable { let rule: String; let day: ParkingMoment }
    private var daysAsked: [DayKey: [DaySpan]] = [:]

    func day(ruleKey: String, on moment: ParkingMoment) -> [DaySpan] {
        var day = moment
        day.minutes = 0
        let key = DayKey(rule: ruleKey, day: day)
        if let known = daysAsked[key] { return known }
        let found = daySpans(ruleKey, moment: day)
        daysAsked[key] = found
        return found
    }

    private func daySpans(_ key: String, moment: ParkingMoment, noParking: Bool = false) -> [DaySpan] {
        let spans = callJS("staySegments", [key, moment.day, 0, 1440, moment.isEventDay, bankHolidayArg(moment.bankHoliday)])?.toArray() ?? []
        return spans.compactMap { any in
            guard let d = any as? [String: Any], let from = (d["start"] as? NSNumber)?.intValue, let to = (d["end"] as? NSNumber)?.intValue,
                  let status = (d["status"] as? String).flatMap(ParkingStatus.init(rawValue:)) else { return nil }
            return DaySpan(from: from, to: to, status: noParking && status == .ctrl ? .tfl : status)
        }
    }

    private func ruleCard(title: String, subtitle: String, ruleKey: String, zoneCode: String,
                           isRedRoute: Bool, isZoneCard: Bool, moment: ParkingMoment, car: CarFacts?) -> ParkingCard {
        if isRedRoute {
            return ParkingCard(title: title, subtitle: subtitle, status: .tfl, statusText: Self.pills[.tfl]!,
                headline: nil, rows: [.init(label: "Note", value: "TfL red route: red route signs apply, not zone times.")],
                sourceURL: nil, checked: nil)
        }
        guard let rule = rulesFile.rules[ruleKey] else {
            return ParkingCard(title: title, subtitle: subtitle, status: .unknown, statusText: Self.pills[.unknown]!,
                headline: nil, rows: [], sourceURL: nil, checked: nil)
        }
        let borough = rulesFile.boroughs[rule.borough]
        let zoneRuleKey = "\(rule.borough):\(rule.zone)"
        let zoneRule = rulesFile.rules[zoneRuleKey]
        let status = statusFor(ruleKey: ruleKey, moment: moment)
        let usingEvent = moment.isEventDay && rule.event != nil
        let tariff = status == .ctrl ? self.tariff(ruleKey: ruleKey, car: car) : nil
        let knowsEventHours = rule.event?.periods != nil
        let bits = headlineBits(ruleKey: ruleKey, rule: rule, borough: borough, status: status, usingEvent: usingEvent, tariff: tariff, moment: moment)

        var rows: [ParkingCard.Row] = []
        if usingEvent, let eh = rule.event?.hours {
            rows.append(.init(label: "Event-day hours", value: eh))
        } else if let h = rule.hours {
            rows.append(.init(label: "Hours", value: h))
        }
        if let event = rule.event {
            if !usingEvent {
                let prefix = "Event days: "
                let evHours = event.hours.hasPrefix(prefix) ? String(event.hours.dropFirst(prefix.count)) : event.hours
                rows.append(.init(label: "Event days", value: evHours))
            } else if let h = rule.hours {
                rows.append(.init(label: "Other days", value: h))
            }
        } else if !hasEventDays(ruleKey: ruleKey), let note = Self.eventNote(borough) {
            rows.append(.init(label: "Event days", value: note))     // the borough has them, but not which zones
        }
        if status == .unknown, !moment.isEventDay || knowsEventHours || !hasEventDays(ruleKey: ruleKey) {
            rows.append(.init(label: "Note", value: BayText.noColour))
        }
        if let tariff, let row = priceRow(tariff, isBay: false) { rows.append(row) }
        let max = maxStayText(rule: rule, borough: borough, usingEvent: usingEvent)
        let maxDisplay = !max.isEmpty ? max : (rule.periods != nil ? "No limit listed" : "")
        if !maxDisplay.isEmpty {
            rows.append(.init(label: "Max stay", value: maxDisplay))
        }
        if let policy = bankHolidayPolicyFor(ruleKey: ruleKey) {
            let value: String
            switch policy {
            case "free": value = "Free"
            case "charged": value = "Normal hours" + holidayExceptText(rule.bankHolidayExcept)
            default: value = "Varies: check the signs"
            }
            rows.append(.init(label: "Bank holidays", value: value))
        }
        let pay = rule.payCode ?? zoneRule?.payCode
        if let pay, !pay.code.isEmpty {
            rows.append(.init(label: "Pay by \(pay.provider)", value: "Location \(pay.code)"))
        }
        if let special = rule.streets, !special.isEmpty, let zr = zoneRule {
            rows.append(.init(label: "Rest of zone \(zoneCode)", value: zr.hours ?? ""))
        }
        if let note = rule.note, !note.isEmpty {
            rows.append(.init(label: "Note", value: note))
        }
        if isZoneCard {
            let subKeys = rulesFile.rules.keys.filter { k in
                guard let r = rulesFile.rules[k] else { return false }
                return r.borough == rule.borough && r.zone == rule.zone && (r.streets?.isEmpty == false)
            }.sorted()
            for k in subKeys {
                guard let r = rulesFile.rules[k] else { continue }
                rows.append(.init(label: r.name ?? k, value: r.hours ?? ""))
            }
        }

        var sourceURL: URL?
        if let pdf = zoneRule?.pdf ?? rule.pdf { sourceURL = URL(string: pdf) }
        else if let url = zoneRule?.url ?? rule.url { sourceURL = URL(string: url) }
        else if let hoursUrl = borough?.hoursUrl { sourceURL = URL(string: hoursUrl) }

        return ParkingCard(title: title, subtitle: subtitle, status: status, statusText: Self.pills[status] ?? Self.pills[.unknown]!,
            headline: headline(bits, eventLine: eventLine(hasEventDays: hasEventDays(ruleKey: ruleKey), knowsEventHours: knowsEventHours, moment: moment)),
            rows: rows, sourceURL: sourceURL, checked: borough?.checked,
            day: daySpans(ruleKey, moment: moment))
    }

    /// What a borough says about match and event days without naming the zones: "Zones near Wembley Stadium have extra…".
    private static func eventNote(_ borough: BoroughData?) -> String? {
        let said = (borough?.notes ?? "").components(separatedBy: ". ").filter { BayText.mentionsEventDays($0) }
        guard !said.isEmpty else { return nil }
        let text = said.joined(separator: ". ")
        return text.hasSuffix(".") ? text : text + "."
    }

    /// A borough with no (or only partial) zone boundaries: its council's zone list, as the site's
    /// renderBoroughCard shows it, each with its own status pill.
    private func boroughCard(for zone: ZoneFeature, at moment: ParkingMoment) -> ParkingCard {
        let boroughId = zone.borough
        let borough = rulesFile.boroughs[boroughId]
        let title = borough?.name ?? boroughId
        let subtitle = (borough?.listOnly == true) ? "No zone boundaries published" : "Not every zone is drawn"
        var rows: [ParkingCard.Row] = []
        if let notes = borough?.notes { rows.append(.init(label: "Note", value: notes)) }
        let keys = rulesFile.rules.keys
            .filter { rulesFile.rules[$0]?.borough == boroughId }
            .sorted { (rulesFile.rules[$0]?.zone ?? "", $0) < (rulesFile.rules[$1]?.zone ?? "", $1) }     // the key too, or two rows for one zone swap about
        for k in keys {
            guard let r = rulesFile.rules[k] else { continue }
            let status = statusFor(ruleKey: k, moment: moment)
            let pill = Self.pills[status] ?? Self.pills[.unknown]!
            let label = (r.name != nil && r.name != r.zone) ? "\(r.zone) · \(r.name!)" : r.zone
            let event = eventLine(hasEventDays: hasEventDays(ruleKey: k), knowsEventHours: r.event?.periods != nil, moment: moment)
            rows.append(.init(label: label, value: pill + " · " + (r.hours ?? "") + (event.map { "\n" + $0 } ?? "")))
        }
        let sourceURL = borough?.hoursUrl.flatMap(URL.init(string:))
        return ParkingCard(title: title, subtitle: subtitle, status: .unknown, statusText: Self.pills[.unknown]!,
            headline: nil, rows: rows, sourceURL: sourceURL, checked: borough?.checked)
    }
}

// MARK: - rules.json, decoded for wording only (every day/time decision stays in the JS above)

/// Read by hand from what JSONSerialization made: JSONDecoder takes several times as long, while the app is opening.
private struct RulesFile {
    let boroughs: [String: BoroughData]
    let rules: [String: RuleData]

    init(_ json: Any) {
        let all = json as? [String: Any]
        boroughs = (all?["boroughs"] as? [String: [String: Any]] ?? [:]).compactMapValues(BoroughData.init)
        rules = (all?["rules"] as? [String: [String: Any]] ?? [:]).compactMapValues(RuleData.init)
    }
}

private struct BoroughData {
    let name: String
    let hoursUrl, checked, maxStayDefault, bankHolidays, notes: String?
    let listOnly: Bool?
    let charges: ChargesData?

    init?(_ d: [String: Any]) {
        guard let name = d["name"] as? String else { return nil }
        self.name = name
        hoursUrl = d["hoursUrl"] as? String
        checked = d["checked"] as? String
        maxStayDefault = d["maxStayDefault"] as? String
        bankHolidays = d["bankHolidays"] as? String
        notes = d["notes"] as? String
        listOnly = d["listOnly"] as? Bool
        charges = (d["charges"] as? [String: Any]).map { ChargesData(dieselPerHour: $0["dieselPerHour"] as? Double, note: $0["note"] as? String) }
    }
}

private struct ChargesData {
    let dieselPerHour: Double?
    let note: String?
}

private struct RuleData {
    let borough, zone: String
    let name, hours, maxStay, pdf, url, note, bankHolidays: String?
    let periods: [PeriodData]?
    let bankHolidayExcept, streets: [String]?
    let payCode: PayCodeData?
    let event: EventData?

    init?(_ d: [String: Any]) {
        guard let borough = d["borough"] as? String, let zone = d["zone"] as? String else { return nil }
        self.borough = borough; self.zone = zone
        name = d["name"] as? String
        hours = d["hours"] as? String
        maxStay = d["maxStay"] as? String
        pdf = d["pdf"] as? String
        url = d["url"] as? String
        note = d["note"] as? String
        bankHolidays = d["bankHolidays"] as? String
        periods = PeriodData.list(d["periods"])
        bankHolidayExcept = d["bankHolidayExcept"] as? [String]
        streets = d["streets"] as? [String]
        payCode = (d["payCode"] as? [String: Any]).flatMap(PayCodeData.init)
        event = (d["event"] as? [String: Any]).flatMap(EventData.init)
    }
}

private struct PeriodData {
    let days: [Int]
    let from, to: String

    /// nil when the council's hours aren't known, or any part of them can't be read.
    static func list(_ json: Any?) -> [PeriodData]? {
        guard let all = json as? [[String: Any]] else { return nil }
        let read = all.compactMap { d -> PeriodData? in
            guard let days = d["days"] as? [Int], let from = d["from"] as? String, let to = d["to"] as? String else { return nil }
            return PeriodData(days: days, from: from, to: to)
        }
        return read.count == all.count ? read : nil
    }
}

private struct PayCodeData {
    let provider, code: String
    init?(_ d: [String: Any]) {
        guard let provider = d["provider"] as? String, let code = d["code"] as? String else { return nil }
        self.provider = provider; self.code = code
    }
}

private struct EventData {
    let hours: String
    let maxStay: String?
    let periods: [PeriodData]?
    init?(_ d: [String: Any]) {
        guard let hours = d["hours"] as? String else { return nil }
        self.hours = hours
        maxStay = d["maxStay"] as? String
        periods = PeriodData.list(d["periods"])
    }
}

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

        let rulesData = (try? Data(contentsOf: scriptURL("rules", "json"))) ?? Data()
        var rulesJSON = jsonObject("rules", "json")
        // Each bay's hours are a rule too, so its status comes from the same JS as the zones'.
        if let url = BayStore.folder?.appendingPathComponent("index.json"), let data = try? Data(contentsOf: url),
           let bayRules = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["rules"] as? [String: Any],
           var all = rulesJSON as? [String: Any], let zoneRules = all["rules"] as? [String: Any] {
            all["rules"] = zoneRules.merging(bayRules) { zone, _ in zone }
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

        self.rulesFile = (try? JSONDecoder().decode(RulesFile.self, from: rulesData)) ?? RulesFile(bankHolidays: [], boroughs: [:], rules: [:])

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

    func hasEventDays(ruleKey: String) -> Bool {
        rulesFile.rules[ruleKey]?.event != nil
    }

    func rate(ruleKey: String) -> HourlyRate? {
        guard let t = callJS("ruleTariff", [ruleKey])?.toDictionary(), let min = t["min"] as? Double else { return nil }
        return HourlyRate(min: min, max: t["max"] as? Double)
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

    func isInCongestionZone(_ c: CLLocationCoordinate2D) -> Bool {
        callJS("ccInZone", [c.longitude, c.latitude])?.toBool() ?? false
    }

    func card(for selection: MapSelection, at moment: ParkingMoment) -> ParkingCard {
        switch selection {
        case .bay(let bay): return bayCard(bay, moment: moment)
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
                isRedRoute: false, isZoneCard: true, moment: moment)
        case .street(let street, _):
            let boroughName = rulesFile.boroughs[street.borough]?.name
            let rule = rulesFile.rules[street.ruleKey]
            let special = (rule?.streets?.isEmpty == false) ? rule : nil
            var subtitle = "Zone \(street.zone)"
            if let name = special?.name { subtitle += " · \(name)" }
            if let bn = boroughName { subtitle += " · \(bn)" }
            let title = street.name ?? "Unnamed street"
            return ruleCard(title: title, subtitle: subtitle, ruleKey: street.ruleKey, zoneCode: street.zone,
                isRedRoute: street.isRedRoute, isZoneCard: false, moment: moment)
        }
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
        let max = maxStayMin ?? (usesRuleMaxStay ? (callJS("ruleMaxStayMin", [ruleKey])?.toNumber()?.intValue) : nil)
        return (runs.first?.kind ?? .check, ParkedPlan.steps(runs, end: end, maxStayMin: max))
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
        guard let dict = callJS("nextChange", [ruleKey, moment.day, moment.minutes, moment.isEventDay, bankHolidayArg(moment.bankHoliday)])?.toDictionary(),
              let day = (dict["day"] as? NSNumber)?.intValue,
              let minutes = (dict["minutes"] as? NSNumber)?.intValue,
              let status = dict["status"] as? String,
              let inDays = (dict["inDays"] as? NSNumber)?.intValue
        else { return nil }
        return NextChange(day: day, minutes: minutes, status: status, inDays: inDays)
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

    // MARK: - Card wording (ported from app.js's parkingClock/Money/PriceLabel/HolidayExcept/MaxStay/Headline,
    // which aren't part of the shared parking-rules.js; the day/time facts they're built from still
    // come from the JS calls above.)

    private static let days = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    private static let pills: [ParkingStatus: String] = [
        .ctrl: "Pay to park", .free: "Free", .permit: "Permit holders only",
        .unknown: "Hours unknown", .tfl: "Red route", .reserved: "Not for general parking"
    ]
    private static let nextWord: [String: String] = ["ctrl": "pay to park", "free": "free", "permit": "permit holders only"]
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

    private func priceLabelText(rule: RuleData, borough: BoroughData?) -> String {
        if let p = rule.price?.perHour { return moneyText(p) + "/hour" }
        guard let c = borough?.charges else { return "" }
        if c.model == "flat", let p = c.perHour { return moneyText(p) + "/hour" }
        var rates: [Double] = []
        if let bands = c.bands { rates = bands.compactMap(\.perHour) }
        else if c.model == "fuel", let byFuel = c.byFuel { rates = Array(byFuel.values) }
        guard let lo = rates.min(), let hi = rates.max() else { return "" }
        return (lo == hi ? "" : "from ") + moneyText(lo) + "/hour"
    }

    private func headlineText(ruleKey: String, rule: RuleData, borough: BoroughData?, status: ParkingStatus,
                               usingEvent: Bool, moment: ParkingMoment) -> String {
        var bits: [String] = []
        if status == .ctrl {
            var max = maxStayText(rule: rule, borough: borough, usingEvent: usingEvent)
            let suffix = " (council default)"
            if max.hasSuffix(suffix) { max = String(max.dropLast(suffix.count)) }
            if !max.isEmpty, max.count <= 16 { bits.append("up to " + max) }
            let price = priceLabelText(rule: rule, borough: borough)
            if !price.isEmpty { bits.append(price) }
        }
        if status != .unknown, let nx = nextChangeFor(ruleKey: ruleKey, moment: moment), let word = Self.nextWord[nx.status] {
            let dayPrefix = nx.inDays != 0 ? Self.days[nx.day] + " " : ""
            bits.append(word + " from " + dayPrefix + clockText(nx.minutes))
        }
        let s = bits.joined(separator: " · ")
        guard !s.isEmpty else { return "" }
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    // MARK: - Card building

    /// What the bay's own sign should say. Anything the council's data leaves out is said to be missing.
    private func bayCard(_ bay: BayFeature, moment: ParkingMoment) -> ParkingCard {
        let status = bay.status(bay.ruleKey.map { [$0: statusFor(ruleKey: $0, moment: moment)] } ?? [:])
        let borough = rulesFile.boroughs[bay.borough]
        var pill = Self.pills[status]!
        if status == .tfl { pill = "No parking" }
        if status == .unknown { pill = "Check the sign" }
        if status == .reserved { pill = "\(bay.name) only" }

        var bits: [String] = []
        if let max = bay.maxStayMin, status == .ctrl || bay.kind == "limited" { bits.append("Up to " + BayText.duration(max)) }
        if let key = bay.ruleKey, status != .unknown, let next = nextChangeFor(ruleKey: key, moment: moment),
           let word = bay.isLine && next.status == "ctrl" ? "no parking" : Self.nextWord[next.status] {
            bits.append(word + " from " + (next.inDays != 0 ? Self.days[next.day] + " " : "") + clockText(next.minutes))
        }
        let headline = bits.joined(separator: " · ")

        var rows = [ParkingCard.Row(label: bay.isLine ? "Line" : "Bay", value: bay.name)]
        if let hours = bay.hours { rows.append(.init(label: "Hours", value: BayText.hours(hours))) }
        let takesCars = ["paid", "shared", "limited"].contains(bay.kind)
        if bay.ruleKey != nil, let hours = bay.hours?.lowercased(), hours.contains("event") || hours.contains("match") {
            rows.append(.init(label: "Event days", value: "Hours differ: check the sign"))
        }
        if let max = bay.maxStayMin { rows.append(.init(label: "Max stay", value: BayText.duration(max))) }
        else if takesCars { rows.append(.init(label: "Max stay", value: "Not in the data")) }
        if let n = bay.noReturnMin { rows.append(.init(label: "No return within", value: BayText.duration(n))) }
        if let price = bay.price { rows.append(.init(label: "Price", value: BayText.prices(price))) }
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
                           headline: headline.isEmpty ? nil : headline.prefix(1).uppercased() + headline.dropFirst(), rows: rows,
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

    private func daySpans(_ key: String, moment: ParkingMoment, noParking: Bool = false) -> [DaySpan] {
        let spans = callJS("staySegments", [key, moment.day, 0, 1440, moment.isEventDay, bankHolidayArg(moment.bankHoliday)])?.toArray() ?? []
        return spans.compactMap { any in
            guard let d = any as? [String: Any], let from = (d["start"] as? NSNumber)?.intValue, let to = (d["end"] as? NSNumber)?.intValue,
                  let status = (d["status"] as? String).flatMap(ParkingStatus.init(rawValue:)) else { return nil }
            return DaySpan(from: from, to: to, status: noParking && status == .ctrl ? .tfl : status)
        }
    }

    private func ruleCard(title: String, subtitle: String, ruleKey: String, zoneCode: String,
                           isRedRoute: Bool, isZoneCard: Bool, moment: ParkingMoment) -> ParkingCard {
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
        let headline = headlineText(ruleKey: ruleKey, rule: rule, borough: borough, status: status, usingEvent: usingEvent, moment: moment)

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
        }
        if status == .unknown {
            rows.append(.init(label: "Note", value: "This map couldn’t turn the council’s hours into a colour, so check the signs."))
        }
        let price = priceLabelText(rule: rule, borough: borough)
        if status == .ctrl, !price.isEmpty {
            rows.append(.init(label: "Price", value: price))
        }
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
            headline: headline.isEmpty ? nil : headline, rows: rows, sourceURL: sourceURL, checked: borough?.checked,
            day: daySpans(ruleKey, moment: moment))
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
            .sorted { (rulesFile.rules[$0]?.zone ?? "") < (rulesFile.rules[$1]?.zone ?? "") }
        for k in keys {
            guard let r = rulesFile.rules[k] else { continue }
            let status = statusFor(ruleKey: k, moment: moment)
            let pill = Self.pills[status] ?? Self.pills[.unknown]!
            let label = (r.name != nil && r.name != r.zone) ? "\(r.zone) · \(r.name!)" : r.zone
            rows.append(.init(label: label, value: pill + " · " + (r.hours ?? "")))
        }
        let sourceURL = borough?.hoursUrl.flatMap(URL.init(string:))
        return ParkingCard(title: title, subtitle: subtitle, status: .unknown, statusText: Self.pills[.unknown]!,
            headline: nil, rows: rows, sourceURL: sourceURL, checked: borough?.checked)
    }
}

// MARK: - rules.json, decoded for wording only (every day/time decision stays in the JS above)

private struct RulesFile: Decodable {
    let bankHolidays: [String]
    let boroughs: [String: BoroughData]
    let rules: [String: RuleData]
}

private struct BoroughData: Decodable {
    let name: String
    let hoursUrl: String?
    let checked: String?
    let maxStayDefault: String?
    let bankHolidays: String?
    let listOnly: Bool?
    let notes: String?
    let charges: ChargesData?
}

private struct ChargesData: Decodable {
    let model: String?
    let perHour: Double?
    let bands: [BandData]?
    let byFuel: [String: Double]?
}

private struct BandData: Decodable { let perHour: Double? }

private struct RuleData: Decodable {
    let borough: String
    let zone: String
    let name: String?
    let hours: String?
    let periods: [PeriodData]?
    let maxStay: String?
    let pdf: String?
    let url: String?
    let note: String?
    let bankHolidays: String?
    let bankHolidayExcept: [String]?
    let payCode: PayCodeData?
    let price: PriceData?
    let event: EventData?
    let streets: [String]?
}

private struct PeriodData: Decodable { let days: [Int]; let from: String; let to: String }
private struct PayCodeData: Decodable { let provider: String; let code: String }
private struct PriceData: Decodable { let perHour: Double? }
private struct EventData: Decodable { let hours: String; let maxStay: String? }

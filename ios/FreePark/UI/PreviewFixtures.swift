#if DEBUG
import CoreLocation
import SwiftUI

/// QA only: opens the app in a state that otherwise takes touches to reach, for simulator pictures. Pass these to a
/// launch as SIMCTL_CHILD_<name>: UI_PREVIEW (home, today: its day bar open, search, bay, look: street view, place, routes, drive, nearby, mycar, addcar, car, timer, overdue, athome, unpark, fuel, station, trends,
/// welcome, about, sources, map, permit), UI_PREVIEW_HOME ("lat,lng"), UI_PREVIEW_PERMIT ("hf:B": the permit's zone, and _DAYS has its end), UI_PREVIEW_AT ("lat,lng"), UI_PREVIEW_TEXT (typed into search), UI_PREVIEW_TIME ("day,minutes", 0 for Sunday: the time set for the map), UI_PREVIEW_HEIGHT (peek, half, large), UI_PREVIEW_LOOK (light, dark), UI_PREVIEW_MAKE, _MODEL, _COLOUR, _YEAR and _SHAPE (My car), _STEP (addcar), _DAYS ("mot:74,permit:161": days left. Only these dates, nothing to pay and no recall) and _RENEW (presses "I’ve renewed it").
enum PreviewFixtures {
    static let env = ProcessInfo.processInfo.environment
    static var isOn: Bool { env["UI_PREVIEW"] != nil }
    static var height: PresentationDetent? {
        switch env["UI_PREVIEW_HEIGHT"] { case "peek": SheetHeight.peek; case "half": SheetHeight.half; case "large": .large; default: nil }
    }
    static var hasPlace: Bool { env["UI_PREVIEW_AT"] != nil }
    static var searchText: String? { env["UI_PREVIEW"] == "search" ? env["UI_PREVIEW_TEXT"] ?? "" : nil }
    static var look: Appearance? { env["UI_PREVIEW_LOOK"].flatMap(Appearance.init(rawValue:)) }

    static let days: [String: Double] = (env["UI_PREVIEW_DAYS"] ?? "").split(separator: ",").map { $0.split(separator: ":") }.reduce(into: [:]) { all, pair in
        if pair.count == 2, let left = Double(pair[1]) { all[String(pair[0])] = left }
    }

    /// A made-up car, looked up nowhere and saved nowhere.
    @MainActor static func myCar() -> MyCarModel {
        struct Sample: PlateLooking {
            func find(_ plate: String) async throws -> PlateRecord {
                PlateRecord(registration: plate, make: PreviewFixtures.env["UI_PREVIEW_MAKE"] ?? "FORD", model: PreviewFixtures.env["UI_PREVIEW_MODEL"] ?? "FIESTA", colour: PreviewFixtures.env["UI_PREVIEW_COLOUR"] ?? "BLUE", year: PreviewFixtures.env["UI_PREVIEW_YEAR"].flatMap(Int.init) ?? 2015, taxStatus: nil, taxDue: nil, motStatus: "Valid", motExpiry: PreviewFixtures.days["mot"].map { CarText.dvsa(.now.addingTimeInterval($0 * 86400)) } ?? "2027-01-14",
                            fuel: "Petrol", engineSize: 1242, firstUsed: "2015-03-14", co2: 120, euro: "EURO 6 AD", recall: PreviewFixtures.days.isEmpty,
                            lastTest: MOTTest(date: "2026-01-14", passed: true, mileage: 48211, mileageUnit: "mi", advisories: [
                                "Nearside Front Tyre worn close to legal limit/worn on edge (5.2.3 (e))", "Offside Rear Brake pipe corroded, covered in grease or other material (1.1.11 (c))",
                                "Front Brake disc worn, pitted or scored, but not seriously weakened both (1.1.14 (a) (ii))", "Oil leak, but not excessive (8.4.1 (a) (i))"]))
            }
        }
        return MyCarModel(saved: nil, store: { _ in true }, lookup: Sample(), alerts: ParkedNotifications(prefix: "preview"))
    }

    @MainActor static func apply(pages: SheetPages, model: AppModel, navigator: Navigator, fuel: FuelModel, parked: ParkedModel, mine: MyCarModel, today: TodayModel, look: StreetLook) async {
        guard let state = env["UI_PREVIEW"] else { return }
        let at = (env["UI_PREVIEW_AT"] ?? "51.5556,-0.1746").split(separator: ",").compactMap { Double($0) }
        let c = CLLocationCoordinate2D(latitude: at[0], longitude: at[1])
        if let t = env["UI_PREVIEW_TIME"]?.split(separator: ",").compactMap({ Int($0) }), t.count == 2 { model.pick(ParkingMoment(day: t[0], minutes: t[1])) }
        try? await Task.sleep(for: .seconds(1))
        if hasPlace { model.cameraTarget = c }
        if let home = env["UI_PREVIEW_HOME"]?.split(separator: ",").compactMap({ Double($0) }), home.count == 2 { _ = await parked.setHome(at: .init(latitude: home[0], longitude: home[1])) }
        if let rule = env["UI_PREVIEW_PERMIT"] {
            for _ in 0..<20 where model.zones.isEmpty { try? await Task.sleep(for: .milliseconds(250)) }
            await mine.set(permit: PermitZone(model.zones.first { $0.ruleKey == rule }))
            if state != "mycar", let left = days["permit"] { await mine.set(.permit, to: .now.addingTimeInterval(left * 86400)) }
        }
        switch state {
        case "today": today.isOpen = true
        case "bay":
            model.cameraTarget = c
            try? await Task.sleep(for: .seconds(4))
            if let bay = MapGeometry.nearestBay(in: model.bays, near: c, toleranceMapPoints: 2000) { model.selection = .bay(bay) }
            else if let (s, p) = MapGeometry.nearestStreet(in: model.streets, near: c, toleranceMapPoints: 2000) { model.selection = .street(s, at: p) }
        case "look": look.open(at: c)
        case "place", "routes", "drive":
            model.cameraTarget = c
            try? await Task.sleep(for: .seconds(3))
            await navigator.pick(c)
            guard state != "place" else { return }
            await navigator.findRoutes()
            if state == "drive" { navigator.start() }
        case "addcar":
            let step = env["UI_PREVIEW_STEP"].flatMap(Int.init) ?? 1      // 0: My car before there's one
            pages.open(.mycar)
            if step > 0 { pages.open(.addcar) }
            guard step > 1 else { return }
            await mine.find("AB12 CDE")
            mine.editDraft { $0.shape = env["UI_PREVIEW_SHAPE"] }
            if step > 2 { mine.confirm() }
        case "mycar":
            if env["UI_PREVIEW_AT"] == nil { pages.open(.mycar) }
            await mine.find("AB12 CDE"); mine.editDraft { $0.shape = env["UI_PREVIEW_SHAPE"] }; _ = await mine.saveDraft()
            guard !days.isEmpty else { await mine.set(.permit, to: .now.addingTimeInterval(120 * 86400)); await mine.add(.congestion); return }
            for (name, left) in days { if let which = CarDate(rawValue: name), mine.car.isEditable(which) { await mine.set(which, to: .now.addingTimeInterval(left * 86400)) } }
            if env["UI_PREVIEW_RENEW"] != nil, let next = mine.car.next(now: .now) { await mine.renew(next) }
        case "nearby": pages.open(.nearby)
        case "car": pages.open(.car); await parked.parkHere(); model.cameraTarget = parked.coordinate
        case "timer": pages.open(.car); await parked.parkHere(); await parked.setReminder(.own(.now.addingTimeInterval(42 * 60)))
        case "overdue": await parked.parkHere(); await parked.setReminder(.own(.now.addingTimeInterval(-60)))
        case "athome": await parked.parkHere(); await parked.setHome()
        case "unpark": await parked.moved(); await parked.forgetHome()
        case "fuel", "station", "trends":
            model.cameraTarget = c
            await fuel.show(.fuel)
            try? await Task.sleep(for: .seconds(2))
            if state == "station" { fuel.selectedID = fuel.inView.first?.id }
            if state == "trends" { pages.open(.trends) }
        case "welcome": pages.open(.welcome)
        case "map": pages.open(.map)
        case "permit": pages.open(.permit)
        case "about": pages.open(.about)
        case "sources": pages.open(.sources)
        default: break
        }
    }
}
#endif

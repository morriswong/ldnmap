import CoreLocation
import Foundation
import MapKit
import Observation

/// The app's state. Views read it; only its methods change what's loaded.
@MainActor @Observable final class AppModel {
    /// Streets show when the visible map is narrower than this (about the website's zoom 14.5).
    static let streetSpan = 0.03
    /// Single bays show closer in, when the map is narrower than this (nearly half a kilometre). Any further out and most
    /// bays in Camden and Hackney would be drawn shorter than they are wide, a thousand or more to a screen.
    static let baySpan = 0.007

    let rules: RulesProviding
    let data: ParkingDataProviding

    private(set) var zones: [ZoneFeature] = []
    private(set) var congestionZone: [[[CLLocationCoordinate2D]]] = []
    private(set) var streets: [StreetFeature] = []
    /// The bays on the map: none until it's close in, then those in view and a little way round it.
    private(set) var bays: [BayFeature] = []
    /// Every bay around here at street level, drawn or not, so a street's card can say what its bays are before they show.
    private(set) var nearbyBays: [BayFeature] = []
    private var baysVersion = 0     // goes up with every change to nearbyBays
    private(set) var statuses: [String: ParkingStatus] = [:]
    private(set) var moment: ParkingMoment
    private(set) var isNow = true
    private(set) var loadError: String?
    /// Only once it has taken a moment: most streets are already on the phone, and a note that flashes is in the way.
    private(set) var isLoadingStreets = false
    /// Too far out for streets and bays to show.
    private(set) var isZoomedOut = true

    var selection: MapSelection?
    var showsParking = true
    var showsCongestion = true
    var showsULEZ = true
    /// Set to move the map; the map clears it once it has moved.
    var cameraTarget: CLLocationCoordinate2D?
    /// With `cameraTarget`: how wide the map should be there, in degrees. nil for street level.
    var cameraWidth: Double?
    /// Where the map last stopped: the spot a picked place is put at, clear of the sheet, and how wide the map is.
    struct Focus: Equatable {
        let latitude, longitude, width: Double
        var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
    }
    var focus: Focus?
    /// When a finger last moved or tapped the map, so nothing worked out before then moves it again.
    var mapTouchedAt: Date?
    /// What's known about the driver's car, so prices can be worked out for it. nil: no car added.
    var car: CarFacts?

    /// The driver's own permit, while it's good: its zone's permit places are fine for them, on the map and in every answer.
    var permit: PermitZone? {
        didSet {
            guard permit != oldValue else { return }
            statuses = PermitCover.apply(permit, to: rules.statuses(at: moment))
            // Which bays it covers is worked out as they load.
            rulesByName = [:]; tiles = nil
            Task { await reloadStreets() }
        }
    }

    private static let streetsFailed = "Couldn't load street details. Check your connection."
    private var loading: Task<Void, Never>?      // the newest one wins
    /// The tiles loaded, or on their way. Until the map needs others, moving it changes nothing.
    private var tiles: GeoBox?
    /// Some of those tiles couldn't be loaded, so they're asked for again when the map next stops.
    private var isIncomplete = false
    /// Where `bays` covers. nil: too far out for them.
    private var bayArea: GeoBox?
    private var lastBox: GeoBox?
    private var lastWidth: Double?
    /// The rules of each street's own bays, by the street's id: every street whose bays are known, even if it has none.
    private var ownRules: [String: Set<String>] = [:]
    /// Goes up with every change to `streets` and what's known of their bays, so the map can tell that neither has changed.
    private(set) var streetsVersion = 0
    private var rulesByName: [String: Set<String>] = [:]     // see BaysByStreet

    init(rules: RulesProviding, data: ParkingDataProviding) {
        self.rules = rules
        self.data = data
        moment = rules.moment(for: Date())
        statuses = rules.statuses(at: moment)
    }

    var card: ParkingCard? { selection.map(card(for:)) }

    private func card(for selection: MapSelection) -> ParkingCard {
        guard case let .street(street, _) = selection else { return withPermit(rules.card(for: selection, at: moment, car: car), isCovered(selection)) }
        let isOpen = selection == self.selection
        let own = isOpen ? openStreet(street) : nil, known = own?.rules ?? ownRules[street.id] ?? []
        let key = StreetCardKey(selection: selection, moment: moment, car: car, permit: permit, bays: baysVersion, knownRules: known)
        if let last = lastStreetCard, last.key == key { return last.card }
        let bays = own.flatMap { $0.bays.isEmpty ? nil : $0.bays } ?? nearbyBays
        var card = StreetBays.add(bays, on: street, statuses: statuses, to: withPermit(rules.card(for: selection, at: moment, car: car), isCovered(selection)),
                                  knownRules: known, bayCard: { self.withPermit(self.rules.card(for: .bay($0), at: self.moment, car: self.car), $0.isCovered) })
        // Free because of the permit, and not for everyone: some of its bays wouldn't be without it.
        if card.status != .tfl, card.permitZone == nil, let permit, known.contains(where: { PermitCover.isMarked($0) && statuses[PermitCover.plain($0)] != .free }) {
            card.status = .permit
            card = PermitCover.apply(permit, to: card)
        }
        lastStreetCard = (key, card)
        return card
    }

    /// Everything a street's card is made from, but for the statuses, which follow from the moment. Views read the card
    /// many times over, and working one out from dozens of bays takes a few milliseconds.
    private struct StreetCardKey: Equatable {
        let selection: MapSelection, moment: ParkingMoment, car: CarFacts?, permit: PermitZone?, bays: Int, knownRules: Set<String>
    }
    @ObservationIgnored private var lastStreetCard: (key: StreetCardKey, card: ParkingCard)?

    /// What's known of the open street's own bays. The map drops them once it has moved on, and its card would then give the
    /// zone's answer instead: "Pay to park" on a street of permit bays. Only ever one street's.
    private struct OpenStreet {
        let id: String
        var bays: [BayFeature] = [], rules: Set<String> = []
        var baysVersion = -1, streetsVersion = -1
    }
    @ObservationIgnored private var lastOpenStreet: OpenStreet?

    private func openStreet(_ street: StreetFeature) -> OpenStreet {
        var open = lastOpenStreet.flatMap { $0.id == street.id ? $0 : nil } ?? OpenStreet(id: street.id)
        guard open.baysVersion != baysVersion || open.streetsVersion != streetsVersion else { return open }
        let known = Set(open.bays.map(\.id))
        if let name = street.name { open.bays += StreetBays.on(street, name, nearbyBays).filter { !known.contains($0.id) } }
        open.rules.formUnion(ownRules[street.id] ?? [])
        open.baysVersion = baysVersion; open.streetsVersion = streetsVersion
        lastOpenStreet = open
        return open
    }

    /// The card for a place rather than a tap: the street within 30 m, if streets are loaded, or its zone.
    func card(near c: CLLocationCoordinate2D) -> ParkingCard? {
        let reach = 30 * MKMapPointsPerMeterAtLatitude(c.latitude)
        if let (street, at) = MapGeometry.nearestStreet(in: streets, near: c, toleranceMapPoints: reach) {
            return card(for: .street(street, at: at))
        }
        return MapGeometry.zone(containing: c, in: zones).map { card(for: .zone($0)) }
    }

    /// Streets go by their zone here; one with bays of its own goes by those.
    private func isCovered(_ selection: MapSelection) -> Bool {
        switch selection {
        case let .zone(zone): zone.ruleKey.map { permit?.covers(rule: $0) == true } ?? false
        case let .street(street, _): !street.isRedRoute && street.noZone == nil && permit?.covers(rule: street.ruleKey) == true && !BayStore.hidesZoneColour(street)
        case let .bay(bay): bay.isCovered
        }
    }
    private func withPermit(_ card: ParkingCard, _ isCovered: Bool) -> ParkingCard {
        guard isCovered, let permit else { return card }
        return PermitCover.apply(permit, to: card)
    }

    /// What a street's own bays for ordinary cars are, all of them. Empty: none are known, so there's nothing to promise.
    /// nil: its council's bays aren't in the app, so its zone's rule is all there is to go on.
    func bayStatuses(on street: StreetFeature) -> Set<ParkingStatus>? {
        ownRules[street.id].map { Set($0.map { statuses[$0] ?? .unknown }) }
    }

    /// The streets in zones and what they're drawn as, for a small picture of the map.
    func colouredStreets(in box: GeoBox) -> [(StreetFeature, ParkingStatus)] {
        streets.filter { $0.box.intersects(box) && $0.noZone == nil && !$0.isRedRoute }
            .compactMap { street in ParkingOverlayGrouping.status(of: street, statuses: statuses, own: bayStatuses(on: street)).map { (street, $0) } }
            .sorted { !$0.1.canPark && $1.1.canPark }
    }

    /// A line about the Congestion Charge at the time the map shows. nil outside the zone.
    func congestionNote(at c: CLLocationCoordinate2D) -> String? {
        rules.isInCongestionZone(c) ? rules.congestionLine(for: moment) : nil
    }

    func start() async {
        do {
            async let z = data.loadZones()
            async let c = data.loadCongestionZone()
            (zones, congestionZone) = try await (z, c)
            loadError = nil
        } catch { loadError = "Couldn't load the parking zones." }
    }

    /// Call every minute: "now" follows the clock.
    func tick(_ date: Date = Date()) {
        guard isNow else { return }
        set(rules.moment(for: date))
    }
    func useNow() { isNow = true; tick() }
    func pick(_ m: ParkingMoment) { isNow = false; set(m) }

    private func set(_ m: ParkingMoment) {
        guard m != moment else { return }
        moment = m
        // Most minutes change no status, and setting them anyway would redraw the map.
        let now = PermitCover.apply(permit, to: rules.statuses(at: m))
        if now != statuses { statuses = now }
    }

    /// `width`: how wide the map really is, when `box` is bigger because the map is turned or tilted.
    /// `isMoving`: only loads what's about to come into view. Anything else waits until the map is still.
    func mapMoved(to box: GeoBox, width: Double? = nil, isMoving: Bool = false) async {
        let isFar = box.east - box.west >= Self.streetSpan
        let area = BaysByStreet.around(box), wanted = BaysByStreet.wholeTiles(area)
        if isMoving {
            guard showsParking, !isFar else { return }
            guard tiles?.contains(wanted) != true || bayArea?.contains(area) == false else { return }
        }
        lastBox = box; lastWidth = width
        // Here and below: setting a property redraws whatever reads it, even to the value it had.
        if isZoomedOut != isFar { isZoomedOut = isFar }
        guard showsParking, !isFar else {
            loading?.cancel()
            loading = nil; tiles = nil; bayArea = nil
            if !nearbyBays.isEmpty { nearbyBays = []; baysVersion += 1 }
            if !streets.isEmpty { streets = []; streetsVersion += 1 }
            if !bays.isEmpty { bays = [] }
            if isLoadingStreets { isLoadingStreets = false }
            if !zones.isEmpty, loadError != nil { loadError = nil }   // no streets are wanted here, so none are missing
            return
        }
        let shown = (width ?? box.east - box.west) < Self.baySpan ? area : nil
        // Bays come and go only once the map is still, or a pinch would flash them.
        if shown != bayArea, !isMoving || (shown != nil && bayArea != nil) { showBays(in: shown) }
        guard isMoving ? tiles?.contains(wanted) != true : (wanted != tiles || isIncomplete) else {
            await loading?.value
            return
        }
        loading?.cancel()
        tiles = wanted; isIncomplete = false
        let work = Task { await load(wanted) }
        loading = work
        await work.value
    }
    func reloadStreets() async { if let b = lastBox { await mapMoved(to: b, width: lastWidth) } }

    /// Whole tiles, bays first, so no street is drawn before its bays are known. The newest call cancels the one before.
    private func load(_ wanted: GeoBox) async {
        let notice = Task {
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { isLoadingStreets = true }
        }
        defer { notice.cancel() }
        // Bays are in the app, so they don't wait for the street lines, which come over the network.
        let updates = data.streetUpdates(in: wanted)
        let permit = permit
        let around = await data.bays(in: wanted).map { $0.covered(by: permit) }
        let found = await Task.detached(priority: .userInitiated) { BaysByStreet.rules(around) }.value
        guard !Task.isCancelled else { return }
        nearbyBays = around; baysVersion += 1
        if let bayArea { showBays(in: bayArea) }
        rulesByName.merge(found) { $0.union($1) }
        let rules = rulesByName
        do {
            for try await update in updates {
                let own = await Task.detached(priority: .userInitiated) { BaysByStreet.match(rules, to: update.streets) }.value
                guard !Task.isCancelled else { return }
                ownRules = own; streets = update.streets; streetsVersion += 1
                guard update.isComplete else { continue }
                // Newer copies of old tiles may still follow, but there's nothing left to wait for.
                notice.cancel()
                if isLoadingStreets { isLoadingStreets = false }
                isIncomplete = update.missing > 0
                let failure = isIncomplete ? Self.streetsFailed : nil
                if loadError != failure { loadError = failure }
            }
        } catch {
            guard !Task.isCancelled else { return }
            isIncomplete = true
            loadError = Self.streetsFailed
        }
        if !Task.isCancelled, isLoadingStreets { isLoadingStreets = false }
    }

    private func showBays(in area: GeoBox?) {
        bayArea = area
        let shown = area.map { area in nearbyBays.filter { $0.box.intersects(area) } } ?? []
        if !shown.isEmpty || !bays.isEmpty { bays = shown }
    }
}

/// Which bays are on which street, by borough and name as StreetBays does it: the councils' bays don't say which piece of
/// a street they're along.
enum BaysByStreet {
    private static func key(_ borough: String, _ name: String) -> String { borough + "|" + name.lowercased() }

    /// The rules of the bays ordinary cars can use, by street.
    static func rules(_ bays: [BayFeature]) -> [String: Set<String>] {
        var out: [String: Set<String>] = [:]
        for bay in bays where bay.takesCars {
            guard let street = bay.street, let rule = bay.colourRule else { continue }
            out[key(bay.borough, street), default: []].insert(rule)
        }
        return out
    }

    /// The same, by the id of each street whose council's bays are in the app: an empty set if it has none.
    static func match(_ rules: [String: Set<String>], to streets: [StreetFeature]) -> [String: Set<String>] {
        var out: [String: Set<String>] = [:]
        for street in streets where BayStore.hidesZoneColour(street) { out[street.id] = street.name.flatMap { rules[key(street.borough, $0)] } ?? [] }
        return out
    }

    /// `box` and a bit more, so a move finds its edges ready: half a screen each way, but never more than a quarter of a
    /// tile (about 260 m). Out to the lines of a grid that size, so a small move needs nothing new.
    static func around(_ box: GeoBox) -> GeoBox {
        guard let grid = BayStore.index else { return box }
        let x = min((box.east - box.west) / 2, grid.lng / 4), y = min((box.north - box.south) / 2, grid.lat / 4)
        return whole(GeoBox(west: box.west - x, south: box.south - y, east: box.east + x, north: box.north + y), lng: grid.lng / 4, lat: grid.lat / 4)
    }

    /// `box` out to the edges of the tiles it touches. Street tiles are on the same grid.
    static func wholeTiles(_ box: GeoBox) -> GeoBox {
        guard let grid = BayStore.index else { return box }
        return whole(box, lng: grid.lng, lat: grid.lat)
    }

    private static func whole(_ box: GeoBox, lng: Double, lat: Double) -> GeoBox {
        func low(_ v: Double, _ step: Double) -> Double { (v / step).rounded(.down) * step }
        // A hair inside the far edges, or the next tiles along would count as touched.
        return GeoBox(west: low(box.west, lng) + 1e-7, south: low(box.south, lat) + 1e-7,
                      east: low(box.east, lng) + lng - 1e-7, north: low(box.north, lat) + lat - 1e-7)
    }
}

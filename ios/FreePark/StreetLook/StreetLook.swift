import CoreLocation
import MapKit
import Observation

/// Street view with the map under it, as in Apple Maps. The spot on the map decides everything: the photo is always the
/// one from there, and the answer is always that kerb's. So the photo is only ever moved by moving the map.
@MainActor @Observable final class StreetLook {
    enum Photo: Equatable { case loading, shown, missing, failed }
    typealias Fetch = @MainActor (CLLocationCoordinate2D) async throws -> MKLookAroundScene?

    /// The photo's part of the screen, and how far down it the spot is: the middle of the map that's left.
    static let photoShare = 0.5, spotHeight = 0.77
    /// In degrees, about 140 m: close enough to see the bay the spot is on round its marker.
    static let width = 0.002
    /// Zoomed out further than this, a move comes back in: single bays aren't drawn, and a step can't be seen.
    private static let widest = 0.006
    /// How far off a bay can be and still be what's meant. Less than across the road, and less than a step.
    private static let bayReach = 6.0, streetReach = 30.0, snapReach = 150.0
    private static let patience = Duration.seconds(10)

    private(set) var isOpen = false
    /// What the photo and the answer are for. nil while the map moves.
    private(set) var spot: CLLocationCoordinate2D?
    private(set) var photo = Photo.loading
    private(set) var scene: MKLookAroundScene?
    private(set) var steps: [StreetStep] = []
    /// Which way up the map is, in degrees.
    private(set) var heading = 0.0
    /// Goes up with every move, so an answer for somewhere the map has left is dropped.
    private(set) var turn = 0

    private let model: AppModel, navigator: Navigator, fuel: FuelModel
    private let fetch: Fetch
    private var request: Task<Void, Never>?
    private var sceneTurn = -1
    private var snaps = 0
    /// The street an arrow is going along, so that it isn't lost to a side road on the way.
    private var along: String?
    private var keepsStreet = false

    init(model: AppModel, navigator: Navigator, fuel: FuelModel, fetch: @escaping Fetch = { try await MKLookAroundSceneRequest(coordinate: $0).scene }) {
        self.model = model; self.navigator = navigator; self.fuel = fuel; self.fetch = fetch
    }

    /// `street`: for the spot itself. `zone`: only the hours round here, as this council's bays and lines aren't in the app.
    enum Answer { case street(ParkingCard), zone(ParkingCard), noBay, zoomIn, unknown, failed }

    /// Whether you can park at the spot itself. The map's own answer for the bay or street there, but where every bay on the
    /// street is known and none is here, that answer is for somewhere else along it: this may be a bus stop. nil while the map
    /// moves, and with fuel on it.
    var answer: Answer? {
        guard spot != nil, !fuel.isOn else { return nil }
        if model.isZoomedOut { return .zoomIn }
        if isBetweenBays { return .noBay }
        guard let card = model.card else { return model.loadError == nil ? .unknown : .failed }
        if case let .street(street, _)? = model.selection, !street.isRedRoute, street.noZone == nil { return .zone(card) }
        return .street(card)
    }
    var isBetweenBays: Bool {
        if isOpen, case let .street(street, _)? = model.selection { BayStore.hidesZoneColour(street) } else { false }
    }

    // MARK: Opening and closing

    /// From the map's button: whatever is picked, or the middle of the map.
    func open() {
        switch model.selection {
        case let .bay(bay): open(at: bay.centre)
        case let .street(_, at: c): open(at: c)
        default: if let c = navigator.place?.coordinate ?? fuel.selected?.coordinate ?? model.focus?.coordinate { open(at: c) }
        }
    }

    func open(at c: CLLocationCoordinate2D) {
        guard !isOpen, !navigator.isGuiding, !navigator.isDriving else { return }
        // From a street's page, closing goes back to the street being looked at. From anywhere else, to where it was.
        keepsStreet = model.selection != nil && navigator.place == nil
        isOpen = true; photo = .loading; scene = nil; steps = []
        move(to: c, width: Self.width)
    }

    /// `showingStreet`: on to the page of the street that's being looked at.
    func close(showingStreet: Bool = false) {
        guard isOpen else { return }
        let last = spot
        request?.cancel()
        turn += 1
        isOpen = false; spot = nil; scene = nil; steps = []
        if showingStreet { navigator.closePlace() } else if !keepsStreet { model.selection = nil }
        // Up from under the sheet, which is back.
        if let c = showingStreet || keepsStreet ? last : navigator.place?.coordinate ?? fuel.selected?.coordinate ?? last { model.cameraTarget = c }
    }

    // MARK: Moving

    func go(to c: CLLocationCoordinate2D) {
        // There already: the map wouldn't move, so nothing would ever say it had stopped.
        if let spot, MKMapPoint(spot).distance(to: MKMapPoint(snapped(c) ?? c)) < 1 {
            if photo == .failed { load(at: spot) }
            return
        }
        move(to: c, width: Self.widest)
    }

    func take(_ step: StreetStep) {
        go(to: step.to)
        along = step.street
    }

    private func move(to c: CLLocationCoordinate2D, width: Double) {
        mapMoves()
        snaps = 0; along = nil
        model.cameraWidth = min(width, model.focus?.width ?? width)
        model.cameraTarget = snapped(c) ?? c
    }

    /// The photo and the answer belong to where the map was.
    func mapMoves() {
        guard isOpen else { return }
        turn += 1
        request?.cancel()
        if spot != nil { spot = nil }
        if photo != .loading { photo = .loading }
    }

    /// The map has stopped and its streets are loaded. `turn`: the one it stopped in.
    func mapStopped(at c: CLLocationCoordinate2D, heading: Double, turn: Int) {
        guard isOpen, turn == self.turn else { return }
        // To the kerb, as that's where the signs are. Twice at most, so it can never chase its own tail: to the street,
        // and then to a bay on it.
        if snaps < 2, let kerb = snapped(c) {
            snaps += 1
            model.cameraWidth = model.focus?.width
            model.cameraTarget = kerb
            return
        }
        snaps = 0
        self.heading = heading
        spot = c
        let picked = pick(at: c)
        if !fuel.isOn { model.selection = picked }
        let street: String? = switch picked {
        case let .bay(bay)?: bay.street ?? along
        case let .street(street, _)?: street.name
        default: nil
        }
        steps = StreetSteps.from(c, along: street, in: model.streets)
        along = nil
        load(at: c)
    }

    /// The bay beside it, or the nearest street. nil when it's there already, or there's nothing to go to.
    private func snapped(_ c: CLLocationCoordinate2D) -> CLLocationCoordinate2D? {
        let perMetre = MKMapPointsPerMeterAtLatitude(c.latitude)
        func bay(near c: CLLocationCoordinate2D) -> MapGeometry.NearestOnLine? {
            MapGeometry.nearestBay(in: model.nearbyBays, near: c, toleranceMapPoints: Self.bayReach * perMetre).flatMap { MapGeometry.nearestPoint(on: $0.lines, to: c) }
        }
        // Zoomed out, a metre or two is too little for the map to move at all.
        let near = max(1.5, (model.focus?.width ?? 0) * 500)
        if let bay = bay(near: c) { return bay.distance > near * perMetre ? bay.coordinate : nil }
        guard let (_, at) = MapGeometry.nearestStreet(in: model.streets, near: c, toleranceMapPoints: Self.snapReach * perMetre),
              MapGeometry.planarDistance(MKMapPoint(at), MKMapPoint(c)) > max(12, near) * perMetre else { return nil }
        return bay(near: at)?.coordinate ?? at
    }

    /// The bay itself when it's known, as that's what the photo is of.
    private func pick(at c: CLLocationCoordinate2D) -> MapSelection? {
        let perMetre = MKMapPointsPerMeterAtLatitude(c.latitude)
        if let bay = MapGeometry.nearestBay(in: model.nearbyBays, near: c, toleranceMapPoints: Self.bayReach * perMetre) { return .bay(bay) }
        if let along, let (street, at) = MapGeometry.nearestStreet(in: model.streets.filter({ $0.name == along }), near: c, toleranceMapPoints: StreetSteps.ownReach * perMetre) {
            return .street(street, at: at)
        }
        return MapGeometry.nearestStreet(in: model.streets, near: c, toleranceMapPoints: Self.streetReach * perMetre).map { .street($0.0, at: $0.1) }
    }

    // MARK: The photo

    private func load(at c: CLLocationCoordinate2D) {
        request?.cancel()
        photo = .loading
        let turn = turn
        request = Task {
            do {
                let found = try await fetch(c)
                guard turn == self.turn, isOpen else { return }
                guard let found else { photo = .missing; return }
                sceneTurn = turn
                scene = found
                try await Task.sleep(for: Self.patience)
                if turn == self.turn, photo == .loading { photo = .failed }
            } catch {
                if turn == self.turn, isOpen, !(error is CancellationError) { photo = .failed }
            }
        }
    }

    /// Apple's view has drawn what it was given. One it was given before the map moved doesn't count.
    func photoArrived() {
        guard isOpen, sceneTurn == turn, photo == .loading else { return }
        photo = .shown
    }
}

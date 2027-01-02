import CoreLocation
import Observation
import SwiftUI

/// What the one pull-up sheet is showing. A bay, a place, a station and a drive come from what's picked on the
/// map, and fuel prices from what the map shows; the rest are opened from the sheet itself and wait underneath, so closing a bay goes back to them.
@MainActor @Observable final class SheetPages {
    enum Page: Hashable { case home, fuel, bay, place, station, drive, nearby, car, mycar, addcar, permit, map, trends, welcome, about, sources }

    private let model: AppModel
    private let navigator: Navigator
    private let fuel: FuelModel
    private var opened: [Page] = []

    init(model: AppModel, navigator: Navigator, fuel: FuelModel) {
        self.model = model; self.navigator = navigator; self.fuel = fuel
    }

    var page: Page {
        if navigator.isDriving { return .drive }
        if navigator.showsSheet { return .place }
        if model.selection != nil { return .bay }
        if fuel.selectedID != nil { return .station }
        return opened.last ?? (fuel.isOn ? .fuel : .home)
    }

    func open(_ page: Page) {
        clearMap()
        opened.removeAll { $0 == page }
        opened.append(page)
    }
    /// One step back: what was picked on the map first, then the page under it.
    func close() {
        if navigator.isGuiding {
            // The street is still picked under its directions. The map went off along the route, so it comes back too.
            let there = navigator.place?.coordinate
            navigator.stepBack()
            if [.bay, .place, .station].contains(page) { model.cameraTarget = there }
        } else if navigator.isDriving { navigator.end(); clearMap() }
        else if navigator.showsSheet || model.selection != nil || fuel.selectedID != nil { clearMap() }
        else if opened.popLast() == nil { fuel.mode = .parking }     // back from fuel prices
    }

    func goHome() { clearMap(); opened = []; fuel.mode = .parking }

    /// Places to park around somewhere. Opening the list lets go of what was picked, so what it needs is taken first.
    func openNearby(_ nearby: NearbyModel, around c: CLLocationCoordinate2D, title: String) {
        nearby.startAfresh(near: .init(coordinate: c, title: title))
        // Looking at another time on the map: the list starts at the next time it's that.
        if !model.isNow { nearby.arrive(at: ArrivalTime.next(model.moment, after: Date())) }
        open(.nearby)
        model.cameraTarget = c
    }

    private func clearMap() { model.selection = nil; fuel.selectedID = nil; navigator.closePlace() }
}

/// The heights the sheet rests at, as in Apple Maps: just the page's top row, half the screen, or all of it.
enum SheetHeight {
    static let peekPoints = min(150, UIFontMetrics.default.scaledValue(for: 82)), drivePoints = 108.0     // the map keeps its logo and legal link above these
    static let peek = PresentationDetent.height(peekPoints)
    static let halfFraction = halfFraction(of: UIScreen.main.bounds.size)
    static let half = PresentationDetent.fraction(halfFraction)
    /// Half the screen, or more on a short one: a street's photo, answer and button have to fit without scrolling. On a
    /// narrow one the answer takes another line.
    static func halfFraction(of screen: CGSize) -> Double { min(0.7, max(0.5, (screen.width < 390 ? 457 : 437) / screen.height)) }
    /// The home page's middle height: what it has to show, kept between a third and two thirds of the screen.
    static func homePoints(_ wanted: Double, screen: Double = UIScreen.main.bounds.height) -> Double {
        wanted > 0 ? min(0.66 * screen, max(0.33 * screen, wanted)).rounded() : halfFraction * screen
    }
    static let drive = PresentationDetent.height(drivePoints)
    static let all: Set<PresentationDetent> = [peek, half, .large]
    /// As tall as the routes and Start need, so the map has the rest. Bigger text needs more, up to where there'd be no map.
    static func routePoints(_ count: Int) -> Double { min(480, UIFontMetrics.default.scaledValue(for: 130 + Double(max(1, count)) * 62)) }

    /// The one height for finding, choosing or following a route; nil when the sheet is free to be any of `all`.
    @MainActor static func guiding(_ navigator: Navigator) -> PresentationDetent? {
        guard navigator.isGuiding else { return nil }
        return navigator.phase == .driving ? drive : .height(routePoints(navigator.routes.count))
    }
}

/// Which height the sheet takes as its page changes. A page opened over another remembers the height it covered, so
/// closing it puts the sheet back as it was. A drive starts afresh: it ends at half height, whatever was open before.
struct SheetHeights {
    private var covered: [(page: SheetPages.Page, height: PresentationDetent)] = []

    mutating func change(from old: SheetPages.Page, to new: SheetPages.Page, at height: PresentationDetent) -> PresentationDetent {
        if new == .drive { covered = []; return SheetHeight.drive }
        if old == .drive { covered = []; return SheetHeight.half }
        // Back to a page under this one, maybe past others in between.
        if let i = covered.firstIndex(where: { $0.page == new }) {
            let before = covered[i].height
            covered.removeSubrange(i...)
            return before
        }
        if new == .home { covered = []; return SheetHeight.half }
        defer { covered.append((page: old, height: SheetHeight.all.contains(height) ? height : SheetHeight.half)) }
        if new == .fuel { return SheetHeight.half }     // the prices are on the map, so there has to be some
        // Adding a car starts with typing, so it has the whole screen, keyboard and all. How the app works is read in one go.
        return height == .large || new == .addcar || new == .welcome || new == .permit ? .large : SheetHeight.half
    }

    /// Home afresh, not back to how it was.
    mutating func forget() { covered = [] }
}

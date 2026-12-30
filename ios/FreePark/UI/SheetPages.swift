import Observation
import SwiftUI

/// What the one pull-up sheet is showing. A bay, a place, a station and a drive come from what's picked on the
/// map; the rest are opened from the sheet itself and wait underneath, so closing a bay goes back to them.
@MainActor @Observable final class SheetPages {
    enum Page: Hashable { case home, bay, place, station, drive, nearby, car, mycar, addcar, trends, welcome, about, sources }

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
        return opened.last ?? .home
    }

    func open(_ page: Page) {
        clearMap()
        opened.removeAll { $0 == page }
        opened.append(page)
    }
    /// One step back: what was picked on the map first, then the page under it.
    func close() {
        if navigator.isDriving { navigator.end() }
        else if navigator.showsSheet || model.selection != nil || fuel.selectedID != nil { clearMap() }
        else { _ = opened.popLast() }
    }

    func goHome() { clearMap(); opened = [] }

    private func clearMap() { model.selection = nil; fuel.selectedID = nil; navigator.closePlace() }
}

/// The heights the sheet rests at, as in Apple Maps: just the page's top row, half the screen, or all of it.
enum SheetHeight {
    static let peekPoints = min(150, UIFontMetrics.default.scaledValue(for: 82)), drivePoints = 108.0     // the map keeps its logo and legal link above these
    static let peek = PresentationDetent.height(peekPoints)
    static let half = PresentationDetent.fraction(0.5)
    static let drive = PresentationDetent.height(drivePoints)
    static let all: Set<PresentationDetent> = [peek, half, .large]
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
        covered.append((page: old, height: SheetHeight.all.contains(height) ? height : SheetHeight.half))
        // Adding a car starts with typing, so it has the whole screen, keyboard and all. How the app works is read in one go.
        return height == .large || new == .addcar || new == .welcome ? .large : SheetHeight.half
    }

    /// Home afresh, not back to how it was.
    mutating func forget() { covered = [] }
}

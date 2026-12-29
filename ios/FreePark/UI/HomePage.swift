import SwiftUI

/// The sheet with nothing picked. Temporary: the old dock, until this page is written.
struct HomePage: View {
    let model: AppModel
    let navigator: Navigator
    let fuel: FuelModel
    let parked: ParkedModel
    let pages: SheetPages
    @Binding var height: PresentationDetent
    @State private var showsLayers = false
    var body: some View { ScrollView { CarRow(parked: parked, pages: pages); MapDock(model: model, fuel: fuel, pages: pages, showsLayers: $showsLayers).padding(.top, 20) } }
}

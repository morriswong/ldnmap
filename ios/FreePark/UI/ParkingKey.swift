import SwiftUI

/// What the map's parking colours mean. On the home page, and over the map from its Key button.
struct ParkingKey: View {
    let model: AppModel

    var body: some View {
        let statuses = shown
        // One row if there's room, then two columns; one column at the largest text sizes, where a name may wrap.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { ForEach(statuses, id: \.self) { item($0).fixedSize() } }
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                ForEach(Array(stride(from: 0, to: statuses.count, by: 2)), id: \.self) { i in
                    GridRow {
                        item(statuses[i]).fixedSize()
                        if i + 1 < statuses.count { item(statuses[i + 1]).fixedSize() }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) { ForEach(statuses, id: \.self) { item($0) } }
        }
        .font(.footnote.weight(.medium))
    }

    private func item(_ status: ParkingStatus) -> some View {
        HStack(spacing: 5) { StatusDot(status: status); Text(status.plainName) }
            .accessibilityElement(children: .combine)
    }

    /// Special bays only count once single bays are on the map.
    private var shown: [ParkingStatus] {
        [.ctrl, .free, .permit, .unknown, .tfl] + (model.bays.isEmpty ? [] : [.reserved])
    }
}

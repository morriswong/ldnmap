import CoreLocation
import SwiftUI

/// The small "C" sign on the map screen while the selected place sits inside the Congestion
/// Charge zone. Shown whenever that's true, whether or not the charge zone layer is switched on,
/// matching the website's ccz-chip.
struct CongestionSignView: View {
    let model: AppModel

    var body: some View {
        if let c = selectionPoint, model.rules.isInCongestionZone(c) {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                let status = model.rules.congestion(at: context.date)
                HStack(spacing: 8) {
                    Text("C")
                        // A fixed size, not a text style: like a map pin, this badge doesn't grow
                        // with Dynamic Type (the words next to it carry the information and do).
                        .font(.system(size: 13, weight: .bold))
                        .frame(width: 22, height: 22)
                        .background(
                            Circle().fill(status.isCharging ? Color(UIColor.congestion)
                                                              : Color(UIColor.congestion).opacity(0.18)))
                        .foregroundStyle(status.isCharging ? .white : Color(UIColor.congestion))
                    Text(status.text)
                        .font(.footnote.weight(.medium))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                // A fixed corner radius, not Capsule: at the largest Dynamic Type sizes the text
                // wraps to two lines and a capsule's corner (half the height) would clip the sign.
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Congestion Charge: \(status.text)")
            }
        }
    }

    private var selectionPoint: CLLocationCoordinate2D? {
        switch model.selection {
        case let .street(_, at: c): return c
        case let .bay(b): return b.centre
        case let .zone(z): return z.label ?? z.polygons.first?.first?.first
        case nil: return nil
        }
    }
}

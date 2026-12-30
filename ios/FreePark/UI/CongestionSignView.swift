import CoreLocation
import SwiftUI

/// The small "C" sign on the map screen while the selected place sits inside the Congestion
/// Charge zone. Shown whenever that's true, whether or not the charge zone layer is switched on,
/// matching the website's ccz-chip. It's about the time the map shows: now, or the one picked.
struct CongestionSignView: View {
    let model: AppModel

    var body: some View {
        if let c = selectionPoint, model.rules.isInCongestionZone(c) {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                if let status = chargeStatus(at: context.date) {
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
                    .mapChrome()
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Congestion Charge: \(status.text)")
                }
            }
        }
    }

    private func chargeStatus(at date: Date) -> CongestionStatus? {
        guard !model.isNow else { return model.rules.congestion(at: date) }
        guard var status = model.rules.congestionStatus(for: model.moment) else { return nil }
        status.text = ClockText.moment(model.moment) + ": " + status.text
        return status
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

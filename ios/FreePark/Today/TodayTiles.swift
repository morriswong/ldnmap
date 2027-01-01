import CoreLocation
import SwiftUI

/// Petrol, the driver's own car and the Congestion Charge: a fact each, and a tap for the rest.
struct TodayTiles: View {
    let today: TodayModel
    let model: AppModel
    let fuel: FuelModel
    let mine: MyCarModel
    let openCar: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize > .xxLarge ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            let petrol = TileWords.petrol(fuel.prices, kind: fuel.kind, near: today.centre)
            InfoTile(words: petrol, hint: "Shows fuel prices on the map") {
                Image(systemName: "fuelpump.fill").foregroundStyle(Color.action)
            } action: {
                model.selection = nil
                Task { await fuel.show(.fuel) }
            }
            InfoTile(words: .car(mine.car, now: mine.now), hint: "Opens My car") {
                if mine.car.record == nil { Image(systemName: "car.fill").foregroundStyle(Color.action) }
                else { CarPicture(record: mine.car.record, shape: mine.car.shape, keepsTurning: false).frame(width: 68, height: 36).offset(x: -8) }
            } action: { openCar() }
            InfoTile(words: .charge(model.rules.congestionStatus(for: model.moment), isHere: today.isInCharge), hint: "Shows the zone on the map") {
                Text("C").font(.footnote.bold()).dynamicTypeSize(...DynamicTypeSize.xxxLarge).foregroundStyle(Color(UIColor.onStatus))
                    .frame(width: 24, height: 24).background(Color(UIColor.congestion), in: Circle())
            } action: { showZone() }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func showZone() {
        let edge = model.congestionZone.flatMap { $0 }.flatMap { $0 }
        guard let west = edge.map(\.longitude).min(), let east = edge.map(\.longitude).max(),
              let south = edge.map(\.latitude).min(), let north = edge.map(\.latitude).max() else { return }
        model.showsCongestion = true
        model.cameraWidth = (east - west) * 1.25
        model.cameraTarget = CLLocationCoordinate2D(latitude: (south + north) / 2, longitude: (west + east) / 2)
    }
}

/// What a small tile says: a fact, and what it's about.
struct TileWords: Equatable {
    var title: String
    var detail: String
    var isUrgent = false
    /// For VoiceOver, where the picture doesn't say it.
    var spoken: String

    /// A short drive.
    private static let reach = 3200.0

    static func petrol(_ prices: FuelPrices?, kind: FuelKind, near c: CLLocationCoordinate2D?) -> TileWords {
        let name = kind.name.lowercased(), none = TileWords(title: kind.name, detail: "Prices nearby", spoken: "\(kind.name) prices nearby")
        // An old price isn't worth a drive. The list says how old its prices are.
        guard let prices, prices.kind == kind, !prices.isStale, let c else { return none }
        let here = CLLocation(latitude: c.latitude, longitude: c.longitude)
        let near = prices.stations.filter { here.distance(from: CLLocation(latitude: $0.latitude, longitude: $0.longitude)) <= reach }
        guard let best = near.map(\.pence).min() else { return none }
        return TileWords(title: FuelText.pence(best), detail: name + " nearby", spoken: "Cheapest \(name) nearby, \(FuelUIText.spokenPence(best))")
    }

    static func car(_ car: MyCar, now: Date) -> TileWords {
        func words(_ title: String, _ detail: String, _ isUrgent: Bool = true) -> TileWords {
            TileWords(title: title, detail: detail, isUrgent: isUrgent, spoken: "My car: \(title) \(detail)")
        }
        // Bills run out in days, and dates in weeks.
        if let bill = car.bills.min(by: { ($0.nextDay(now: now) ?? .distantPast) < ($1.nextDay(now: now) ?? .distantPast) }) {
            return words("To pay", bill.kind == .ticket ? "a ticket" : bill.kind.name)
        }
        guard car.record != nil else { return TileWords(title: "Add my car", detail: "MOT and tax", spoken: "Add my car, for MOT and tax reminders") }
        if car.record?.recall == true { return words("Recall", "check your car") }
        guard let next = car.next(now: now) else { return words("My car", car.record?.name ?? "", false) }
        let isUrgent = car.isUrgent(next, now: now)
        guard let left = car.daysLeft(next, now: now), let date = car.date(next) else { return words(next == .tax ? "Not taxed" : "No MOT", "check your car", isUrgent) }
        switch left {
        case ..<0: return words("Overdue", next.inWords, isUrgent)
        case 0: return words("Today", next.inWords + " ends", isUrgent)
        case 1: return words("1 day", "to your " + next.inWords, isUrgent)
        case 2...60: return words("\(left) days", "to your " + next.inWords, isUrgent)
        default: return words(CarText.short(date), next.inWords + " due", isUrgent)
        }
    }

    static func charge(_ status: CongestionStatus?, isHere: Bool) -> TileWords {
        guard let status else { return TileWords(title: "Charge", detail: "central London", spoken: "Congestion Charge in central London") }
        if status.isCharging { return TileWords(title: status.price ?? "Charge", detail: isHere ? "to drive here" : "central London", spoken: status.text + (isHere ? ", to drive here" : " in central London")) }
        return TileWords(title: "No charge", detail: status.freeUntil.map { "until " + $0 } ?? "central London", spoken: status.text)
    }
}

private struct InfoTile<Picture: View>: View {
    let words: TileWords
    let hint: String
    @ViewBuilder let picture: Picture
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                picture.font(.headline).frame(height: 26, alignment: .leading).padding(.bottom, 2)
                Text(words.title).font(.headline).monospacedDigit().foregroundStyle(words.isUrgent ? Color.urgent : .primary)
                    .lineLimit(1).minimumScaleFactor(0.75)
                Text(words.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: Space.radius, style: .continuous).fill(Color(.quaternarySystemFill)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(words.spoken).accessibilityHint(hint).accessibilityAddTraits(.isButton)
    }
}

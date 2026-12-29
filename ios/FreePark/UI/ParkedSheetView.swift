import MapKit
import SwiftUI

/// The parked car: what's next and when, which bay it's in, alerts, and the way back.
struct ParkedSheetView: View {
    let model: AppModel
    let parked: ParkedModel
    @State private var confirmsMoved = false
    @State private var showsFeatures = false
    @State private var detent = Self.first
    private static let half = PresentationDetent.fraction(0.5)
    private static var first: PresentationDetent {
        #if DEBUG
        if ProcessInfo.processInfo.environment["UI_PREVIEW_TALL"] != nil { return .large }
        #endif
        return half
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                if let error = parked.error { problem(error) }
                if parked.isSaving {
                    HStack(spacing: 12) { ProgressView(); Text("Finding your spot…") }.font(.headline)
                } else if let car = parked.car {
                    answer(car)
                    if parked.spots.count > 1 { spotPicker }
                    actions
                    times(car)
                    Button { showsFeatures = true } label: {
                        Label("Use Siri, widgets and the Lock Screen", systemImage: "iphone").font(.callout.weight(.medium)).frame(minHeight: 44)
                    }
                    Text("The sign on the street is what counts. This comes from council data and can’t know about suspended bays.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if parked.error != nil {
                    Button { Task { await parked.parkHere() } } label: { Text("Try again").modifier(MainButton()) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20).padding(.top, 24).padding(.bottom, 20)
        }
        .presentationDetents([Self.half, .large], selection: $detent)
        .presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(.enabled)
        .presentationBackground(Color(.systemBackground))
        .sheet(isPresented: $showsFeatures) { IPhoneFeaturesView() }
        .sensoryFeedback(.success, trigger: parked.car?.parkedAt) { _, new in new != nil }
        .confirmationDialog("Have you moved your car?", isPresented: $confirmsMoved, titleVisibility: .visible) {
            Button("I’ve moved it", role: .destructive) { Task { await parked.moved() } }
        } message: { Text("This clears the saved spot and its alerts.") }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(parked.car?.place ?? "I parked here").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                if let car = parked.car {
                    Text([car.area, "parked " + ParkedText.parked(car.parkedAt, now: parked.now)].compactMap { $0 }.joined(separator: ", "))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button { parked.closeSheet() } label: {
                Image(systemName: "xmark").font(.footnote.bold()).foregroundStyle(.secondary)
                    .frame(width: 30, height: 30).background(Circle().fill(Color(.secondarySystemBackground)))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).padding(.top, -6).padding(.trailing, -8).accessibilityLabel("Close")
        }
    }

    private func problem(_ error: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(error, systemImage: "exclamationmark.triangle.fill").font(.callout)
            if parked.needsSettings { settingsButton }
        }
    }
    private var settingsButton: some View {
        Button("Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
            .font(.callout.weight(.semibold)).frame(minHeight: 44)
    }

    private func answer(_ car: ParkedCar) -> some View {
        let next = car.next(after: parked.now)
        let kind = car.nowKind(at: parked.now)     // coloured for now, as the map is; the words say what's next
        return HStack(spacing: 14) {
            Image(systemName: kind.symbol).font(.title.weight(.semibold)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(car.headline(at: parked.now)).font(.title3.bold())
                if let next {
                    Text((next.kind == .free ? "" : car.nowText(at: parked.now) + ". ") + next.kind.reason).font(.subheadline.weight(.medium))
                } else if !car.mustMove(at: parked.now), car.start == .check, car.rules.isEmpty {
                    Text("There are no clear hours for this spot, so set your own time below.").font(.subheadline.weight(.medium))
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(Color(UIColor.onStatus))
        .padding(.horizontal, 16).padding(.vertical, 14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(kind.status.uiColor)))
        .accessibilityElement(children: .combine)
    }

    private var spotPicker: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Which one are you in?").font(.headline)
            Text("Your iPhone can be a few bays out. Match it to the sign.").font(.footnote).foregroundStyle(.secondary)
            ForEach(parked.spots) { spot in
                let isOn = spot.id == parked.spotID
                Button { Task { await parked.choose(spot) } } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(spot.name).font(.callout.weight(.semibold))
                            Text(spot.summary(now: parked.now)).font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: isOn ? "checkmark.circle.fill" : "circle").foregroundStyle(isOn ? Color.primary : Color.secondary)
                    }
                    .frame(minHeight: 48).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }

    private var actions: some View {
        VStack(spacing: 10) {
            Button {
                guard let c = parked.coordinate else { return }
                let item = MKMapItem(placemark: MKPlacemark(coordinate: c))
                item.name = "My car"
                item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking])
            } label: { Label("Walk to my car", systemImage: "figure.walk").modifier(MainButton()) }
            HStack(spacing: 10) {
                quiet("Show on map", "map") { model.cameraTarget = parked.coordinate; detent = Self.half }
                quiet("I’ve moved it", "car.side") { confirmsMoved = true }
            }
        }
    }
    private func quiet(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 48)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(.secondarySystemBackground)))
        }
        .buttonStyle(.plain)
    }

    private func times(_ car: ParkedCar) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: Binding(get: { car.alertsOn }, set: { on in Task { await parked.setAlerts(on) } })) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Move your car alerts").font(.callout.weight(.semibold))
                    Text("30 and 10 minutes before").font(.footnote).foregroundStyle(.secondary)
                }
            }
            if car.alertsOn, parked.alertsDenied {
                Label("Notifications are off for CanPark, so you won’t be alerted.", systemImage: "bell.slash.fill").font(.footnote)
                settingsButton
            }
            Divider()
            Toggle(isOn: Binding(get: { car.ticketEnds != nil }, set: { on in
                Task { await parked.setTicket(on ? parked.now.addingTimeInterval(3600) : nil) }
            })) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("My ticket ends").font(.callout.weight(.semibold))
                    Text("Or any time you want to be back by").font(.footnote).foregroundStyle(.secondary)
                }
            }
            if let ends = car.ticketEnds {
                DatePicker("Ends", selection: Binding(get: { ends }, set: { d in Task { await parked.setTicket(d) } }),
                           in: car.parkedAt...car.parkedAt.addingTimeInterval(7 * 86400))
                    .environment(\.timeZone, ParkedText.london.timeZone)
            }
            if car.hasEventDays {
                Label("Match and event days have other hours here. Check the sign for them.", systemImage: "sportscourt.fill").font(.footnote)
            }
        }
        .tint(Color(UIColor.signBlue))
    }
}

extension ParkedKind {
    var status: ParkingStatus {
        switch self {
        case .free: return .free
        case .pay, .ticket: return .ctrl
        case .permit: return .permit
        case .noParking, .maxStay: return .tfl
        case .check: return .unknown
        }
    }
}

extension ParkedSpot {
    func summary(now: Date) -> String {
        let car = ParkedCar(latitude: 0, longitude: 0, place: place, area: nil, parkedAt: now, start: start, rules: steps)
        let next = car.next(after: now)
        return [next?.kind == .free ? nil : car.nowText(at: now), next == nil ? nil : car.headline(at: now)].compactMap { $0 }.joined(separator: ". ")
    }
}

extension ParkedText {
    static func parked(_ date: Date, now: Date) -> String {
        london.isDate(date, inSameDayAs: now) ? clock(date) : clock(date) + " " + london.shortWeekdaySymbols[london.component(.weekday, from: date) - 1]
    }
}

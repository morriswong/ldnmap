import MapKit
import SwiftUI

/// The parked car: what's next and when, which bay it's in, and the reminder that tracks it.
struct CarPage: View {
    let model: AppModel
    let parked: ParkedModel
    let pages: SheetPages
    @State private var confirmsMoved = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        SheetPage(title: title, subtitle: subtitle, close: { parked.stopLooking(); pages.close() }) {
            if let error = parked.error { problem(error) }
            if parked.couldntFind, parked.car != nil { tryAgain.buttonStyle(.quiet) }     // the older spot is still saved, below
            if parked.isSaving {
                HStack(spacing: 12) { ProgressView(); Text("Finding your spot…") }.font(.headline)
            } else if let car = parked.car {
                if car.isSettledAtHome {
                    QuietCard(icon: "house.fill", title: car.headline(at: parked.now), detail: "No reminders while your car is here. " + (model.permit.map { "Look for zone \($0.onSigns) on the sign." } ?? "Check the sign takes your permit."))
                } else if car.reminder == .off, car.hasEnded(at: parked.now) {
                    QuietCard(icon: "clock.fill", title: car.headline(at: parked.now), detail: detail(car) ?? "Check the sign.")
                } else {
                    StatusCard(status: car.mustMove(at: parked.now) ? .tfl : car.nowKind(at: parked.now).status, title: car.headline(at: parked.now), detail: detail(car))
                }
                if car.hasEventDays, !car.isHome {     // beside the answer, as it can be wrong on those days
                    Label("Match and event days have other hours here, and CanPark doesn’t know when they are. Check the sign.", systemImage: "sportscourt.fill")
                        .font(.footnote.weight(.medium))
                }
                if car.needsRules, !parked.isLookingUp, !car.isHome {
                    Button("Look up the hours again") { Task { await parked.refresh() } }.buttonStyle(.quiet)
                }
                if parked.spots.count > 1, !car.isHome { spotPicker }     // just parked and unsure which bay: ahead of everything else
                actions(car)
                homeChoice(car)
                reminder(car)
                notes
            } else if parked.error != nil {
                tryAgain.buttonStyle(.main)
            }
        }
        .sensoryFeedback(.success, trigger: parked.car?.parkedAt) { _, new in new != nil }
        .asksIfMoved(isPresented: $confirmsMoved) { Task { await parked.moved(); if parked.car == nil { pages.close() } } }
    }

    /// While a new spot is being found, not the old one's.
    private var title: String { parked.isSaving ? "Your car" : parked.car?.place ?? "Your car" }
    private var subtitle: String? {
        guard let car = parked.car, !parked.isSaving else { return nil }
        return [car.area, "parked at " + ParkedText.past(car.parkedAt, now: parked.now)].compactMap { $0 }.joined(separator: ", ")
    }

    private var tryAgain: some View { Button("Try again") { Task { await parked.parkHere() } } }
    private func problem(_ error: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(error, systemImage: "exclamationmark.triangle.fill").font(.callout)
            if parked.needsSettings { SettingsButton() }
        }
    }

    /// The headline's own reason, or — paying, with nothing to act on yet — the plain fact of what changes.
    private func detail(_ car: ParkedCar) -> String? {
        if car.needsRules {
            return parked.isLookingUp ? "Your spot is saved. Looking up the hours here…" : "Your spot is saved, but the hours here couldn’t load. Check your connection."
        }
        return car.overdue(at: parked.now) ?? car.detail(at: parked.now) ?? (car.mustMove(at: parked.now) || car.start != .check || !car.rules.isEmpty ? nil
            : "There are no clear hours for this spot, so set your own time below.")
    }

    private var spotPicker: some View {
        RowGroup(title: "Which one are you in?") {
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
                    .fillsRow()
                }
                .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }

    private func actions(_ car: ParkedCar) -> some View {
        VStack(spacing: 10) {
            Button {
                guard let c = parked.coordinate else { return }
                let item = MKMapItem(placemark: MKPlacemark(coordinate: c))
                item.name = "My car"
                item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking])
            } label: { Label("Walk to my car", systemImage: "figure.walk") }
            .buttonStyle(ActionStyle(role: car.isSettledAtHome ? .quiet : .main))     // at home they know the way
            let showOnMap = Button { model.cameraTarget = parked.coordinate } label: { Label("Show on map", systemImage: "map") }
                .buttonStyle(.quiet)
            let moved = Button { confirmsMoved = true } label: { Label("I’ve moved it", systemImage: "car.side") }
                .buttonStyle(.quiet)
            // Side by side normally; stacked once the largest accessibility text sizes would squeeze them.
            if typeSize.isAccessibilitySize {
                VStack(spacing: 10) { showOnMap; moved }
            } else {
                HStack(spacing: 10) { showOnMap; moved }
            }
        }
    }

    @ViewBuilder private func homeChoice(_ car: ParkedCar) -> some View {
        if car.isHome {
            Button { Task { await parked.forgetHome() } } label: { Label("This isn’t home", systemImage: "house") }.buttonStyle(.quiet)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                ThisIsHomeButton(parked: parked).buttonStyle(.quiet)
                Text("Got a permit or your own space here? CanPark won’t ask you to move.").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func reminder(_ car: ParkedCar) -> some View {
        RowGroup(title: "Remind me to move") {
            VStack(alignment: .leading, spacing: 10) {
                Picker("Remind me to move", selection: reminderChoice(car)) {
                    Text("Off").tag(ReminderChoice.off)
                    Text("Automatic").tag(ReminderChoice.automatic)
                    Text("My own time").tag(ReminderChoice.own)
                }
                .pickerStyle(.segmented).labelsHidden()
                Text(reminderSubtitle(car)).font(.footnote).foregroundStyle(.secondary)
            }
            if let deadline = car.deadline(after: parked.now), deadline.date.timeIntervalSince(parked.now) < 86400 {
                HStack {
                    Text("Time left")
                    Spacer()
                    Text(timerInterval: parked.now...deadline.date, countsDown: true).font(.headline).monospacedDigit().multilineTextAlignment(.trailing)
                }
                .accessibilityElement(children: .combine)
            }
            if case let .own(at) = car.reminder {
                DatePicker("Move by", selection: ownTimeBinding(at), in: car.ownTimes(at: parked.now))
                    .environment(\.timeZone, ParkedText.london.timeZone)
            }
            if car.reminder != .off, parked.alertsDenied {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Notifications are off for CanPark, so you won’t be alerted.", systemImage: "bell.slash.fill").font(.footnote)
                    SettingsButton()
                }
            }
        }
        .tint(Color(UIColor.signBlue))
    }

    private enum ReminderChoice: Hashable { case automatic, own, off }
    private func reminderChoice(_ car: ParkedCar) -> Binding<ReminderChoice> {
        Binding(get: {
            switch car.reminder { case .automatic: .automatic; case .own: .own; case .off: .off }
        }, set: { choice in
            Task {
                switch choice {
                case .automatic: await parked.setReminder(.automatic)
                case .own: await parked.setReminder(.own(parked.now.addingTimeInterval(3600)))
                case .off: await parked.setReminder(.off)
                }
            }
        })
    }
    private func ownTimeBinding(_ at: Date) -> Binding<Date> {
        Binding(get: { at }, set: { d in Task { await parked.setReminder(.own(d)) } })
    }
    private func reminderSubtitle(_ car: ParkedCar) -> String {
        if car.reminder == .off { return "Automatic sends an alert 30 and 10 minutes before you’d need to move." }
        if car.mustMove(at: parked.now) { return "Your reminder has passed." }
        guard let next = car.reminders(after: parked.now).first else { return "Nothing to remind you about here." }
        return next.kind.title(ParkedText.when(next.date, from: parked.now)) + ". You’ll get an alert 30 and 10 minutes before."
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { pages.open(.about) } label: { Label("Use Siri, widgets and the Lock Screen", systemImage: "iphone").tapTarget() }
                .buttonStyle(.plain).font(.callout.weight(.medium))
            Text("The sign on the street is what counts. This comes from council data and can’t know about suspended bays.")
                .font(.footnote)
        }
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
        let car = ParkedCar(latitude: 0, longitude: 0, place: place, area: nil, parkedAt: now, start: start, rules: steps, reminder: .off)
        return [car.nowText(at: now), car.detail(at: now)].compactMap { $0 }.joined(separator: ". ")
    }
}


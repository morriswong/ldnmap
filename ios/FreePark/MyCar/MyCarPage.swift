import SwiftUI

/// The driver's own car: what still has to be paid, and the dates that end in a fine when they're missed.
struct MyCarPage: View {
    let mine: MyCarModel
    let pages: SheetPages
    @State private var confirmsRemoval = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        SheetPage(title: mine.car.record?.name ?? "My car", subtitle: mine.car.record?.about, close: pages.close) {
            if let record = mine.car.record, shapes.count > 1, mine.car.shape == nil {
                ShapePicker(record: record) { shape in Task { await mine.pick(shape: shape) } }
            } else {
                CarPicture(record: mine.car.record, shape: mine.car.shape).carFrame()
            }
            if mine.car.record == nil { addCar }
            if let error = mine.error { Label(error, systemImage: "exclamationmark.triangle.fill").font(.callout) }
            RecallNotice(record: mine.car.record)
            toPay
            dates
            CarDetails(record: mine.car.record, now: mine.now)
            footer
        }
    }

    private var shapes: [CarPhoto] { mine.car.record.map(CarPhoto.choices) ?? [] }

    @ViewBuilder private var addCar: some View {
        Text("Add your car and get a reminder before anything ends in a fine.").foregroundStyle(.secondary)
        Button("Add your car") { pages.open(.addcar) }.buttonStyle(.main)
    }

    // MARK: To pay

    @ViewBuilder private var toPay: some View {
        if !mine.car.bills.isEmpty { RowGroup(title: "To pay") { ForEach(mine.car.bills, content: billRow) } }
        VStack(spacing: 10) {
            let drove = Menu {
                ForEach(Bill.Kind.charges) { kind in Button(kind.name) { Task { await mine.add(kind) } } }
            } label: { Label("I drove through a charge", systemImage: "road.lanes") }
            // One yellow button a page: until there's a car, that's adding it.
            if mine.car.record == nil { drove.buttonStyle(.quiet) } else { drove.buttonStyle(.main) }
            Button { Task { await mine.add(.ticket) } } label: { Label("I got a ticket", systemImage: "doc.text") }.buttonStyle(.quiet)
        }
    }

    private func billRow(_ bill: Bill) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(bill.kind.name).font(.headline)
                Text(bill.line(now: mine.now)).font(.subheadline)
                    .foregroundStyle(bill.nextDay(now: mine.now).map { CarText.days(to: $0, from: mine.now) <= 1 } ?? true ? Color.urgent : .secondary)
                if let penalty = bill.kind.penalty { Text("Missing it can cost £\(penalty)").font(.footnote).foregroundStyle(.secondary) }
                if bill.kind == .ticket {
                    Text("Challenging it doesn’t pause the half price unless the council agrees. Go by the dates on the ticket: private car park tickets have their own.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            DatePicker(bill.kind == .ticket ? "Got it on" : "Drove on", selection: Binding(get: { bill.day }, set: { day in Task { await mine.move(bill, to: day) } }),
                       in: ...mine.now, displayedComponents: .date)
                .font(.subheadline).environment(\.timeZone, ParkedText.london.timeZone)
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                Link(bill.kind == .ticket ? "Find the council" : "Official page", destination: bill.kind.url).buttonStyle(.quiet)
                Button(bill.kind == .ticket ? "It’s dealt with" : "I’ve paid") { Task { await mine.done(bill) } }.buttonStyle(.quiet)
            }
        }
    }

    // MARK: Dates

    private var dates: some View {
        RowGroup(title: "Don’t miss") {
            ForEach(CarDate.allCases) { which in
                CarDateRow(car: mine.car, which: which, now: mine.now) { date in Task { await mine.set(which, to: date) } }
            }
        }
    }

    // MARK: Footer

    @ViewBuilder private var footer: some View {
        if mine.alertsDenied {
            VStack(alignment: .leading, spacing: 8) {
                Label("Notifications are off for CanPark, so you won’t be reminded.", systemImage: "bell.slash.fill").font(.footnote)
                SettingsButton()
            }
        }
        Text(note).font(.footnote).foregroundStyle(.secondary)
        if let photo = mine.car.record.flatMap({ CarPhoto.of($0, body: mine.car.shape) }) { Link(destination: photo.page) { Text(photo.credit).tapTarget() }.font(.footnote).tint(Color.action) }
        if mine.car.record != nil {
            if mine.car.shape != nil { Button("Change \(shapes.map { ($0.body ?? "").lowercased() }.joined(separator: " or "))") { Task { await mine.pick(shape: nil) } }.buttonStyle(.quiet) }
            Button("Remove my car") { confirmsRemoval = true }.buttonStyle(.quiet)
                .confirmationDialog("Remove your car?", isPresented: $confirmsRemoval, titleVisibility: .visible) {
                    Button("Remove", role: .destructive) { Task { await mine.removeCar() } }
                } message: { Text("This clears its number plate, dates and their reminders.") }
        }
    }

    private var note: String {
        [mine.car.checked.map { "\(mine.car.isEditable(.tax) ? "MOT" : "MOT and tax") checked \(CarText.day($0, from: mine.now)). A renewal can take a few days to show." },
         "Reminders come 30 days, 7 days and a day before each date. Your number plate is saved only on this iPhone, and sent only to look it up with DVSA and DVLA. CanPark never takes payments."]
            .compactMap { $0 }.joined(separator: " ")
    }
}

/// The way to My car, beside the search box: the car itself (a question mark until there is one), with a dot when something needs doing.
struct MyCarButton: View {
    let mine: MyCarModel
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            CarPicture(record: mine.car.record, shape: mine.car.shape, keepsTurning: false)
                .frame(width: 44, height: 44).background(Color(.tertiarySystemFill), in: Circle()).clipShape(Circle())
            .overlay(alignment: .bottomTrailing) {
                if mine.car.record == nil {     // not their car yet
                    Image(systemName: "plus.circle.fill").font(.footnote.bold()).symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color(UIColor.signBlue))
                }
            }
            .overlay(alignment: .topTrailing) {
                if mine.needsAttention {
                    Circle().fill(Color(ParkingStatus.tfl.uiColor)).stroke(Color(.systemBackground), lineWidth: 2).frame(width: 13, height: 13)
                }
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.label(hasCar: mine.car.record != nil, needsAttention: mine.needsAttention))
    }

    /// There can be something to pay before there's a car.
    static func label(hasCar: Bool, needsAttention: Bool) -> String {
        (hasCar ? "My car" : "Add my car") + (needsAttention ? ", needs attention" : "")
    }
}

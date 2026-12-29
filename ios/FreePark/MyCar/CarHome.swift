import SwiftUI

/// The car part of the home page: what still has to be paid, and the dates that end in a fine when they're missed.
struct CarHome: View {
    let mine: MyCarModel
    @Binding var height: PresentationDetent
    @State private var plate = ""
    @State private var confirmsRemoval = false
    @FocusState private var isTyping: Bool

    var body: some View {
        if let record = mine.car.record { header(record) } else { setUp }
        if let error = mine.error { Label(error, systemImage: "exclamationmark.triangle.fill").font(.callout) }
        toPay
        dates
        footer
    }

    // MARK: The car

    private var setUp: some View {
        VStack(alignment: .leading, spacing: Space.item) {
            Text("Add your number plate and get a reminder before anything ends in a fine.").font(.subheadline).foregroundStyle(.secondary)
            plateLook {
                TextField("", text: $plate, prompt: Text("YOUR PLATE").foregroundStyle(.black.opacity(0.45)))
                    .focused($isTyping).multilineTextAlignment(.center)
                    .textInputAutocapitalization(.characters).autocorrectionDisabled()
                    .submitLabel(.search).onSubmit(find)
                    .accessibilityLabel("Your number plate")
            }
            Button(action: find) { if mine.isLooking { ProgressView().tint(.black) } else { Text("Find my car") } }
                .buttonStyle(.main).disabled(plate.isEmpty || mine.isLooking)
        }
        .onChange(of: isTyping) { _, typing in height = typing ? .large : SheetHeight.half }     // clear of the keyboard
    }

    private func find() { isTyping = false; Task { await mine.find(plate) } }

    private func header(_ record: PlateRecord) -> some View {
        HStack(spacing: Space.item) {
            plateLook { Text(Plate.spaced(record.registration)) }.fixedSize()
            VStack(alignment: .leading, spacing: 1) {
                Text((record.make ?? "Your car").capitalized).font(.headline)
                Text([record.colour?.capitalized, record.year.map(String.init)].compactMap { $0 }.joined(separator: ", ")).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// A UK rear plate.
    private func plateLook(@ViewBuilder _ content: () -> some View) -> some View {
        content().font(.title2.weight(.heavy)).foregroundStyle(.black).tint(.black)
            .padding(.horizontal, 14).frame(minHeight: 50)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(UIColor.brandYellow)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.black.opacity(0.7), lineWidth: 1.5))
    }

    // MARK: To pay

    @ViewBuilder private var toPay: some View {
        if !mine.car.bills.isEmpty { RowGroup(title: "To pay") { ForEach(mine.car.bills, content: billRow) } }
        VStack(spacing: 10) {
            let drove = Menu {
                ForEach(Bill.Kind.charges) { kind in Button(kind.name) { Task { await mine.add(kind) } } }
            } label: { Label("I drove through a charge", systemImage: "road.lanes") }
            // One yellow button a page: until there's a car, that's finding it.
            if mine.car.record == nil { drove.buttonStyle(.quiet) } else { drove.buttonStyle(.main) }
            Button { Task { await mine.add(.ticket) } } label: { Label("I got a ticket", systemImage: "doc.text") }.buttonStyle(.quiet)
        }
    }

    private func billRow(_ bill: Bill) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(bill.kind.name).font(.headline)
                Text(bill.line(now: mine.now)).font(.subheadline)
                    .foregroundStyle(bill.nextDay(now: mine.now).map { CarText.days(to: $0, from: mine.now) <= 1 } ?? true ? Color(ParkingStatus.tfl.uiColor) : .secondary)
                if let penalty = bill.kind.penalty { Text("Missing it can cost £\(penalty)").font(.footnote).foregroundStyle(.secondary) }
                if bill.kind == .ticket {
                    Text("Challenging it doesn’t pause the half price unless the council agrees. Go by the dates on the ticket: private car park tickets have their own.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            DatePicker(bill.kind == .ticket ? "Got it on" : "Drove on", selection: Binding(get: { bill.day }, set: { day in Task { await mine.move(bill, to: day) } }),
                       in: ...mine.now, displayedComponents: .date)
                .font(.subheadline).environment(\.timeZone, ParkedText.london.timeZone)
            HStack(spacing: 10) {
                Link(bill.kind == .ticket ? "Find the council" : "Official page", destination: bill.kind.url).buttonStyle(.quiet)
                Button(bill.kind == .ticket ? "It’s dealt with" : "I’ve paid") { Task { await mine.done(bill) } }.buttonStyle(.quiet)
            }
        }
    }

    // MARK: Dates

    private var dates: some View {
        RowGroup(title: "Don’t miss") { ForEach(CarDate.allCases, content: dateRow) }
    }

    private func dateRow(_ which: CarDate) -> some View {
        let car = mine.car, date = car.date(which), isUrgent = car.isUrgent(which, now: mine.now)
        return HStack(spacing: Space.item) {
            VStack(alignment: .leading, spacing: 1) {
                Text(which.name).font(.headline)
                Text(car.line(which, now: mine.now)).font(.subheadline).foregroundStyle(isUrgent ? Color(ParkingStatus.tfl.uiColor) : .secondary)
                if isUrgent, let link = which.link { Link(link.name, destination: link.url).font(.subheadline.weight(.semibold)).frame(minHeight: 44) }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if car.isEditable(which) {
                if let date {
                    DatePicker(which.name, selection: Binding(get: { date }, set: { new in Task { await mine.set(which, to: new) } }), displayedComponents: .date)
                        .labelsHidden().environment(\.timeZone, ParkedText.london.timeZone)
                    Button { Task { await mine.set(which, to: nil) } } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(width: 30, height: 44) }
                        .buttonStyle(.plain).accessibilityLabel("Remove the \(which.name) date")
                } else {
                    Button("Add") { Task { await mine.set(which, to: mine.now) } }.buttonStyle(.quiet).fixedSize().accessibilityLabel("Add the \(which.name) date")
                }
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
        if mine.car.record != nil {
            Button("Remove my car") { confirmsRemoval = true }.buttonStyle(.quiet)
                .confirmationDialog("Remove your car?", isPresented: $confirmsRemoval, titleVisibility: .visible) {
                    Button("Remove", role: .destructive) { plate = ""; Task { await mine.removeCar() } }
                } message: { Text("This clears its number plate, dates and their reminders.") }
        }
    }

    private var note: String {
        [mine.car.checked.map { "MOT and tax checked with DVLA \(CarText.days(to: $0, from: mine.now) == 0 ? "today" : CarText.day($0, from: mine.now)). A renewal can take a few days to show." },
         "Reminders come 30 days, 7 days and a day before each date. Your number plate is saved only on this iPhone, and sent only to look it up with DVLA. CanPark never takes payments."]
            .compactMap { $0 }.joined(separator: " ")
    }
}

import SwiftUI

/// Adding a car in three steps: its number plate, whether the lookup found the right one, and the dates to be reminded of.
struct AddCarPage: View {
    let mine: MyCarModel
    let pages: SheetPages
    @Binding var height: PresentationDetent
    @State private var plate = ""
    @FocusState private var isTyping: Bool

    var body: some View {
        SheetPage(title: title, subtitle: "Step \(mine.step.rawValue) of \(MyCarModel.AddStep.allCases.count)", close: close) {
            switch mine.step {
            case .plate: askPlate
            case .check: if let car = mine.draft, let record = car.record { check(car, record) }
            case .dates: if let car = mine.draft { dates(car) }
            }
            if let error = mine.error { Label(error, systemImage: "exclamationmark.triangle.fill").font(.callout) }
        }
        .animation(.snappy, value: mine.step)
        .onAppear { height = .large }
    }

    private var title: String {
        switch mine.step { case .plate: "Add your car"; case .check: "Is this your car?"; case .dates: "Never miss a date" }
    }
    private func close() { mine.stopAdding(); pages.close() }
    private func find() { isTyping = false; Task { await mine.find(plate) } }

    // MARK: Steps

    @ViewBuilder private var askPlate: some View {
        Text("Type your number plate and we’ll find your car and its MOT date.").foregroundStyle(.secondary)
        TextField("", text: $plate, prompt: Text("YOUR PLATE").foregroundStyle(.black.opacity(0.45)))
            .focused($isTyping).multilineTextAlignment(.center)
            .textInputAutocapitalization(.characters).autocorrectionDisabled()
            .submitLabel(.search).onSubmit(find)
            .accessibilityLabel("Your number plate")
            .font(.largeTitle.weight(.heavy)).foregroundStyle(.black).tint(.black)
            .padding(.horizontal, 14).frame(minHeight: 72)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(UIColor.brandYellow)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.black.opacity(0.7), lineWidth: 1.5))
            .onAppear { isTyping = true }
        Button(action: find) { if mine.isLooking { ProgressView().tint(.black) } else { Text("Find my car") } }
            .buttonStyle(.main).disabled(plate.isEmpty || mine.isLooking)
        Text("It’s saved only on this iPhone, and sent only to look it up with DVSA and DVLA.").font(.footnote).foregroundStyle(.secondary)
    }

    @ViewBuilder private func check(_ car: MyCar, _ record: PlateRecord) -> some View {
        let asksShape = CarPhoto.choices(for: record).count > 1
        VStack(alignment: .leading, spacing: 2) {
            Text(record.name ?? "Your car").font(.title3.bold())
            Text(record.about).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        if asksShape {
            ShapePicker(record: record, picked: car.shape) { shape in mine.editDraft { $0.shape = shape } }
        } else {
            CarPicture(record: record).carFrame()
        }
        VStack(spacing: 10) {
            Button("Yes, that’s my car", action: mine.confirm).buttonStyle(.main).disabled(asksShape && car.shape == nil)
            Button("No, try another plate") { mine.stopAdding() }.buttonStyle(.quiet)
        }
    }

    @ViewBuilder private func dates(_ car: MyCar) -> some View {
        Text("We’ll remind you 30 days, 7 days and a day before each one. Add any you know now, or later.").foregroundStyle(.secondary)
        RowGroup {
            ForEach(CarDate.allCases) { which in
                CarDateRow(car: car, which: which, now: mine.now) { date in mine.editDraft { $0.ownDates[which.rawValue] = date } }
            }
        }
        Button("Save my car") { Task { if await mine.saveDraft() { pages.close() } } }.buttonStyle(.main)
    }
}

/// "Which one is yours?", for a car that comes as both a hatchback and a saloon.
struct ShapePicker: View {
    let record: PlateRecord
    var picked: String?
    let pick: (String?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Which one is yours?").font(.headline)
            HStack(spacing: 10) {
                ForEach(CarPhoto.choices(for: record)) { photo in
                    let isPicked = picked != nil && photo.body == picked
                    Button { pick(photo.body) } label: {
                        VStack(spacing: 6) {
                            CarPicture(record: record, shape: photo.body, keepsTurning: false).aspectRatio(2.2, contentMode: .fit)
                            Text(photo.body ?? "").font(.subheadline.weight(.semibold))
                        }
                        .padding(12).frame(maxWidth: .infinity).background(CarBack())
                        .overlay(RoundedRectangle(cornerRadius: Space.radius, style: .continuous).strokeBorder(.primary, lineWidth: isPicked ? 2.5 : 0))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(isPicked ? .isSelected : [])
                }
            }
        }
    }
}

/// One of the car's dates: what's known about it, and a way to set it when the lookup can't.
struct CarDateRow: View {
    let car: MyCar
    let which: CarDate
    let now: Date
    let set: (Date?) -> Void

    var body: some View {
        let date = car.date(which), isUrgent = car.isUrgent(which, now: now)
        HStack(spacing: Space.item) {
            VStack(alignment: .leading, spacing: 1) {
                Text(which.name).font(.headline)
                Text(car.line(which, now: now)).font(.subheadline).foregroundStyle(isUrgent ? Color(ParkingStatus.tfl.uiColor) : .secondary)
                if isUrgent, let link = which.link { Link(link.name, destination: link.url).font(.subheadline.weight(.semibold)).frame(minHeight: 44) }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if car.isEditable(which) {
                if let date {
                    DatePicker(which.name, selection: Binding(get: { date }, set: { set($0) }), displayedComponents: .date)
                        .labelsHidden().environment(\.timeZone, ParkedText.london.timeZone)
                    Button { set(nil) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(width: 30, height: 44) }
                        .buttonStyle(.plain).accessibilityLabel("Remove the \(which.name) date")
                } else {
                    Button("Add") { set(now) }.buttonStyle(.quiet).fixedSize().accessibilityLabel("Add the \(which.name) date")
                }
            }
        }
    }
}

struct CarBack: View {
    var body: some View { RoundedRectangle(cornerRadius: Space.radius, style: .continuous).fill(Color(.quaternarySystemFill)) }
}
extension CarPicture {
    /// The big picture at the top of a page.
    func carFrame() -> some View {
        frame(maxWidth: .infinity).aspectRatio(1.9, contentMode: .fit).background(CarBack()).accessibilityHidden(true)
    }
}

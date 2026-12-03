import SwiftUI
import SwiftData
import UIKit
import UniformTypeIdentifiers

// MARK: - Plan list

/// Trips being planned, with the "Do this next" strip on top. Ported from
/// We Should Go's Your Plan / My Trips, sorted the way its spec asks:
/// trip date (sectioned Upcoming / Ideas / Past), date modified, date added.
struct PlanListView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppRouter.self) private var router
    @Query private var trips: [PlannedTrip]
    @AppStorage("planSort") private var sortRaw = PlanSort.tripDate.rawValue
    @State private var showNewTrip = false
    @State private var showPast = false

    enum PlanSort: String, CaseIterable, Identifiable {
        case tripDate = "Trip Date", modified = "Date Modified", added = "Date Added"
        var id: String { rawValue }
    }

    private var sort: PlanSort { PlanSort(rawValue: sortRaw) ?? .tripDate }

    var body: some View {
        let today = Calendar.current.startOfDay(for: .now)
        let next = PlanAgenda.nextActions(for: trips, today: today)

        List {
            if !next.isEmpty {
                Section("Do this next") {
                    ForEach(next) { action in
                        NextActionRow(action: action) {
                            trips.first { $0.planID == action.planID }?
                                .setChecklist(action.item.key, done: true)
                        }
                    }
                }
            }

            switch sort {
            case .tripDate:
                let upcoming = trips
                    .filter { trip in trip.endDate.map { $0 >= today } ?? false }
                    .sorted { ($0.startDate ?? .distantFuture) < ($1.startDate ?? .distantFuture) }
                let ideas = trips.filter { $0.startDate == nil }
                    .sorted { $0.modifiedAt > $1.modifiedAt }
                let past = trips
                    .filter { trip in trip.endDate.map { $0 < today } ?? false }
                    .sorted { ($0.startDate ?? .distantPast) > ($1.startDate ?? .distantPast) }

                if !upcoming.isEmpty {
                    Section("Upcoming") { rows(upcoming) }
                }
                if !ideas.isEmpty {
                    Section("Ideas (no dates)") { rows(ideas) }
                }
                if !past.isEmpty {
                    Section {
                        DisclosureGroup("Past (\(past.count))", isExpanded: $showPast) {
                            rows(past)
                        }
                    }
                }
            case .modified:
                Section { rows(trips.sorted { $0.modifiedAt > $1.modifiedAt }) }
            case .added:
                Section { rows(trips.sorted { $0.createdAt > $1.createdAt }) }
            }
        }
        .listStyle(.insetGrouped)
        .overlay {
            if trips.isEmpty {
                ContentUnavailableView {
                    Label("No Trips Planned", systemImage: "calendar")
                } description: {
                    Text("Find a trip and tap Add to Plan, or start one by hand.")
                } actions: {
                    Button("Find a Trip") { router.open(.finder) }
                        .buttonStyle(.borderedProminent)
                    Button("New Trip") { showNewTrip = true }
                }
            }
        }
        .navigationTitle("Plan")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New Trip", systemImage: "plus") { showNewTrip = true }
            }
            ToolbarItem(placement: .secondaryAction) {
                Picker("Sort By", selection: $sortRaw) {
                    ForEach(PlanSort.allCases) { Text($0.rawValue).tag($0.rawValue) }
                }
            }
            ToolbarItem(placement: .secondaryAction) {
                if trips.contains(where: { $0.startDate != nil }) {
                    ShareLink(item: ICSExport(text: PlanExport.ics(for: trips)),
                              preview: SharePreview("Travelr Trips")) {
                        Label("Export to Calendar (.ics)", systemImage: "calendar.badge.plus")
                    }
                }
            }
        }
        .sheet(isPresented: $showNewTrip) {
            NewPlanSheet()
        }
    }

    @ViewBuilder
    private func rows(_ list: [PlannedTrip]) -> some View {
        ForEach(list) { trip in
            NavigationLink {
                PlannedTripView(trip: trip)
            } label: {
                PlanRow(trip: trip)
            }
            .swipeActions(edge: .trailing) {
                Button("Delete", systemImage: "trash", role: .destructive) {
                    context.delete(trip)
                }
                Button("Duplicate", systemImage: "plus.square.on.square") {
                    context.insert(trip.duplicate())
                }
                .tint(.indigo)
            }
            .swipeActions(edge: .leading) {
                if trip.status != .completed {
                    Button("Done", systemImage: "flag.checkered") {
                        trip.status = .completed
                        trip.touch()
                    }
                    .tint(.green)
                }
            }
        }
    }
}

struct PlanRow: View {
    let trip: PlannedTrip

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(trip.name.isEmpty ? "Untitled trip" : trip.name)
                    .font(.headline)
                Spacer()
                StatusChip(status: trip.status)
            }
            Text(dateLine)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                if trip.travelMode != .unknown {
                    Label(trip.travelHours > 0
                          ? "\(trip.travelHours.formatted(.number.precision(.fractionLength(0...1)))) hr"
                          : trip.travelMode.title,
                          systemImage: trip.travelMode.icon)
                }
                let checks = trip.checklist()
                Label("\(checks.filter(\.done).count)/\(checks.count)", systemImage: "checklist")
                    .accessibilityLabel("\(checks.filter(\.done).count) of \(checks.count) checklist items done")
                if !(trip.bookings ?? []).isEmpty {
                    Label("\(trip.bookings?.count ?? 0)", systemImage: "ticket")
                        .accessibilityLabel("\(trip.bookings?.count ?? 0) bookings")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    private var dateLine: String {
        guard let start = trip.startDate, let end = trip.endDate else { return "Idea · no dates yet" }
        let range = "\(start.formatted(.dateTime.month(.abbreviated).day())) – \(end.formatted(.dateTime.month(.abbreviated).day().year()))"
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: .now), to: start).day ?? 0
        let countdown = days > 1 ? "in \(days) days" : days == 1 ? "tomorrow" : days == 0 ? "today" : ""
        return countdown.isEmpty ? range : "\(range) · \(countdown)"
    }
}

struct StatusChip: View {
    let status: PlanStatus

    var body: some View {
        Label(status.title, systemImage: status.icon)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.15))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }

    private var color: Color {
        switch status {
        case .idea: .orange
        case .planning: .accentColor
        case .booked: .green
        case .completed: .secondary
        case .cancelled: .red
        }
    }
}

struct NextActionRow: View {
    let action: NextAction
    let onDone: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Button(action: onDone) {
                Image(systemName: "circle")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Mark done")
            VStack(alignment: .leading, spacing: 2) {
                Text(action.item.title)
                Text(action.tripName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            DueBadge(due: action.item.due)
        }
    }
}

struct DueBadge: View {
    let due: Date

    var body: some View {
        Text(label)
            .font(.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(color)
    }

    private var days: Int {
        Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: .now),
                                        to: due).day ?? 0
    }

    private var label: String {
        if days < 0 { return "\(-days)d late" }
        if days == 0 { return "today" }
        if days <= 14 { return "in \(days)d" }
        return due.formatted(.dateTime.month(.abbreviated).day())
    }

    private var color: Color {
        days < 0 ? .red : days <= 14 ? .orange : .secondary
    }
}

/// The .ics file shared from the Plan list.
nonisolated struct ICSExport: Transferable, Sendable {
    let text: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .calendarEvent) { export in
            let url = URL.temporaryDirectory.appending(path: "Travelr Trips.ics")
            try Data(export.text.utf8).write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}

// MARK: - Trip detail

struct PlannedTripView: View {
    @Bindable var trip: PlannedTrip

    // Add-booking draft
    @State private var bookingKind = BookingKind.flight
    @State private var bookingTitle = ""
    @State private var bookingDetail = ""
    @State private var bookingCode = ""
    // Add-stop draft; day 0 = option
    @State private var stopName = ""
    @State private var stopDay = 0
    @State private var stopTime = ""
    // Packing draft
    @State private var packingName = ""

    var body: some View {
        Form {
            overviewSection
            datesSection
            checklistSection
            bookingsSection
            dayByDaySections
            optionsSection
            addStopSection
            packingSection

            Section("Notes") {
                TextField("Notes", text: binding(\.notes), axis: .vertical)
                    .lineLimit(3...12)
            }
        }
        .navigationTitle(trip.name.isEmpty ? "Trip" : trip.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ShareLink(item: PlanExport.summary(for: trip),
                          subject: Text(trip.name),
                          preview: SharePreview(trip.name)) {
                    Label("Share Summary", systemImage: "square.and.arrow.up")
                }
            }
        }
    }

    /// Writes through to the trip and bumps its modified date.
    private func binding<Value>(_ keyPath: ReferenceWritableKeyPath<PlannedTrip, Value>) -> Binding<Value> {
        Binding(get: { trip[keyPath: keyPath] },
                set: { trip[keyPath: keyPath] = $0; trip.touch() })
    }

    // MARK: Overview

    private var overviewSection: some View {
        Section {
            TextField("Trip name", text: binding(\.name))
                .font(.headline)
            TextField("Destination", text: binding(\.destinationName))
            Picker("Status", selection: binding(\.status)) {
                ForEach(PlanStatus.allCases) { Label($0.title, systemImage: $0.icon).tag($0) }
            }
            Picker("Who's Going", selection: binding(\.party)) {
                ForEach(TravelParty.allCases) { Text($0.title).tag($0) }
            }
            Picker("Getting There", selection: binding(\.travelMode)) {
                ForEach(TravelMode.allCases) { Label($0.title, systemImage: $0.icon).tag($0) }
            }
            if trip.travelMode != .unknown {
                LabeledContent("Hours One Way") {
                    TextField("Hours", value: binding(\.travelHours),
                              format: .number.precision(.fractionLength(0...1)))
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                }
            }
        }
    }

    // MARK: Dates

    private var datesSection: some View {
        Section {
            Toggle("Dates Picked", isOn: Binding(
                get: { trip.startDate != nil },
                set: { on in
                    trip.startDate = on
                        ? RecommendationEngine.firstSaturday(
                            ofMonth: Calendar.current.component(.month, from: .now) % 12 + 1,
                            onOrAfter: .now)
                        : nil
                    if on && trip.status == .idea { trip.status = .planning }
                    trip.touch()
                }))
            if trip.startDate != nil {
                DatePicker("Start", selection: Binding(
                    get: { trip.startDate ?? .now },
                    set: { trip.startDate = Calendar.current.startOfDay(for: $0); trip.touch() }),
                           displayedComponents: .date)
                Stepper("\(trip.nights) night\(trip.nights == 1 ? "" : "s")",
                        value: binding(\.nights), in: 1...60)
                if let end = trip.endDate {
                    LabeledContent("Home", value: end.formatted(date: .abbreviated, time: .omitted))
                }
            }
        } header: {
            Text("Dates")
        } footer: {
            if trip.startDate == nil {
                Text("Ideas without dates stay in their own section of the plan.")
            }
        }
    }

    // MARK: Checklist

    private var checklistSection: some View {
        Section("Checklist") {
            ForEach(trip.checklist()) { item in
                Button {
                    trip.setChecklist(item.key, done: !item.done)
                } label: {
                    HStack(alignment: .firstTextBaseline) {
                        Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(item.done ? Color.green : Color.secondary)
                        Text(item.title)
                            .strikethrough(item.done)
                            .foregroundStyle(item.done ? .secondary : .primary)
                        Spacer()
                        if !item.done { DueBadge(due: item.due) }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityValue(item.done ? "Done" : "Not done")
            }
            if trip.bookAheadDays > 0 || !trip.anchorBooking.isEmpty {
                LabeledContent("Book Ahead") {
                    TextField("Days", value: binding(\.bookAheadDays), format: .number)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                }
            }
        }
    }

    // MARK: Bookings

    private var bookingsSection: some View {
        Section {
            ForEach(trip.sortedBookings) { booking in
                VStack(alignment: .leading, spacing: 2) {
                    Label(booking.title.isEmpty ? booking.kind.title : booking.title,
                          systemImage: booking.kind.icon)
                    if !booking.detail.isEmpty {
                        Text(booking.detail).font(.subheadline).foregroundStyle(.secondary)
                    }
                    if !booking.confirmationCode.isEmpty {
                        Text("Confirmation \(booking.confirmationCode)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                .swipeActions {
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        trip.remove(booking)
                    }
                }
                .contextMenu {
                    if !booking.confirmationCode.isEmpty {
                        Button("Copy Confirmation", systemImage: "doc.on.doc") {
                            UIPasteboard.general.string = booking.confirmationCode
                        }
                    }
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        trip.remove(booking)
                    }
                }
            }
            DisclosureGroup("Add Booking") {
                Picker("Kind", selection: $bookingKind) {
                    ForEach(BookingKind.allCases) { Label($0.title, systemImage: $0.icon).tag($0) }
                }
                TextField("What (e.g. SAN → OGG, Hotel name)", text: $bookingTitle)
                TextField("Details (times, address)", text: $bookingDetail)
                TextField("Confirmation code", text: $bookingCode)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                Button("Add") {
                    trip.addBooking(kind: bookingKind,
                                    title: bookingTitle.trimmingCharacters(in: .whitespaces),
                                    detail: bookingDetail.trimmingCharacters(in: .whitespaces),
                                    code: bookingCode.trimmingCharacters(in: .whitespaces))
                    bookingTitle = ""
                    bookingDetail = ""
                    bookingCode = ""
                }
                .disabled(bookingTitle.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        } header: {
            Text("Getting There & Stays")
        }
    }

    // MARK: Day by day

    @ViewBuilder
    private var dayByDaySections: some View {
        ForEach(1...trip.dayCount, id: \.self) { day in
            Section {
                let stops = trip.plannedStops(onDay: day)
                if stops.isEmpty {
                    Text("Nothing planned — schedule an option or add a stop.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                ForEach(stops) { stop in
                    HStack(alignment: .firstTextBaseline) {
                        Text(stop.time.isEmpty ? "Anytime" : stop.time)
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 64, alignment: .leading)
                        Text(stop.name)
                    }
                    .swipeActions {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            trip.remove(stop)
                        }
                        Button("To Options", systemImage: "arrow.uturn.down") {
                            trip.moveToOptions(stop)
                        }
                        .tint(.orange)
                    }
                }
            } header: {
                Text(dayLabel(day))
            }
        }
    }

    private func dayLabel(_ day: Int) -> String {
        guard let start = trip.startDate,
              let date = Calendar.current.date(byAdding: .day, value: day - 1, to: start) else {
            return "Day \(day)"
        }
        return "Day \(day) · \(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))"
    }

    // MARK: Options

    @ViewBuilder
    private var optionsSection: some View {
        let options = trip.options
        if !options.isEmpty {
            Section {
                ForEach(options) { stop in
                    HStack {
                        Text(stop.name)
                        Spacer()
                        Menu("Schedule") {
                            ForEach(1...trip.dayCount, id: \.self) { day in
                                Button(dayLabel(day)) { trip.schedule(stop, onDay: day) }
                            }
                        }
                        .font(.subheadline)
                    }
                    .swipeActions {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            trip.remove(stop)
                        }
                    }
                }
            } header: {
                Text("Options")
            } footer: {
                Text("Maybes for this trip. Schedule one to put it on a day.")
            }
        }
    }

    private var addStopSection: some View {
        Section("Add a Stop or Activity") {
            TextField("Name (e.g. Two Bunch Palms)", text: $stopName)
            Picker("When", selection: $stopDay) {
                Text("Option (no day yet)").tag(0)
                ForEach(1...trip.dayCount, id: \.self) { day in
                    Text(dayLabel(day)).tag(day)
                }
            }
            if stopDay != 0 {
                TextField("Time (optional, e.g. 9:00)", text: $stopTime)
            }
            Button("Add") {
                trip.addStop(name: stopName.trimmingCharacters(in: .whitespaces),
                             day: stopDay == 0 ? nil : stopDay,
                             time: stopTime.trimmingCharacters(in: .whitespaces))
                stopName = ""
                stopTime = ""
            }
            .disabled(stopName.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    // MARK: Packing

    private var packingSection: some View {
        Section {
            ForEach(trip.sortedPacking) { item in
                Button {
                    item.isPacked.toggle()
                    trip.touch()
                } label: {
                    HStack {
                        Image(systemName: item.isPacked ? "checkmark.square.fill" : "square")
                            .foregroundStyle(item.isPacked ? Color.green : Color.secondary)
                        Text(item.name)
                            .strikethrough(item.isPacked)
                            .foregroundStyle(item.isPacked ? .secondary : .primary)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityValue(item.isPacked ? "Packed" : "Not packed")
                .swipeActions {
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        trip.remove(item)
                    }
                }
            }
            HStack {
                TextField("Add item", text: $packingName)
                    .onSubmit(addPackingItem)
                Button("Add", action: addPackingItem)
                    .disabled(packingName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Menu {
                ForEach(PackingTemplates.all) { template in
                    Button(template.name) {
                        trip.addPackingItems(PackingTemplates.items(named: template.name,
                                                                    days: trip.dayCount))
                    }
                }
            } label: {
                Label("Add from Template (\(trip.dayCount) days)", systemImage: "list.bullet.rectangle")
            }
        } header: {
            let items = trip.sortedPacking
            Text(items.isEmpty ? "Packing" : "Packing · \(items.filter(\.isPacked).count) of \(items.count)")
        }
    }

    private func addPackingItem() {
        let name = packingName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        trip.addPackingItems([name])
        packingName = ""
    }
}

// MARK: - Add to plan

/// Dates, length and who's going for a pick, then it joins the plan.
struct AddToPlanSheet: View {
    let destination: Destination
    let suggestedStart: Date?
    let party: TravelParty

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var hasDates = true
    @State private var start = Date.now
    @State private var nights = 3
    @State private var chosenParty = TravelParty.family
    @State private var status = PlanStatus.planning

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(destination.name).font(.headline)
                    if !destination.travelLabel.isEmpty || !destination.region.isEmpty {
                        Text([destination.region, destination.travelLabel].filter { !$0.isEmpty }
                            .joined(separator: " · "))
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    Toggle("Pick Dates Now", isOn: $hasDates)
                    if hasDates {
                        DatePicker("Start", selection: $start, in: Date.now..., displayedComponents: .date)
                        Stepper("\(nights) night\(nights == 1 ? "" : "s")", value: $nights, in: 1...60)
                        Picker("Status", selection: $status) {
                            Text(PlanStatus.planning.title).tag(PlanStatus.planning)
                            Text(PlanStatus.booked.title).tag(PlanStatus.booked)
                        }
                    }
                } footer: {
                    if hasDates, destination.bookAheadDays > 0,
                       let bookBy = Calendar.current.date(byAdding: .day, value: -destination.bookAheadDays, to: start) {
                        Text(bookBy < .now
                             ? "The usual \(destination.bookAheadDays)-day booking lead time has already passed — book soon."
                             : "Book by \(bookBy.formatted(date: .abbreviated, time: .omitted))"
                               + (destination.anchorBooking.isEmpty ? "." : ": \(destination.anchorBooking)."))
                    } else if !hasDates {
                        Text("Saved as an idea in your plan until you pick dates.")
                    }
                }

                Section("Who's Going") {
                    Picker("Who's Going", selection: $chosenParty) {
                        ForEach(TravelParty.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
            }
            .navigationTitle("Add to Plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        let trip = PlannedTrip.make(from: destination,
                                                    start: hasDates ? start : nil,
                                                    nights: nights,
                                                    party: chosenParty,
                                                    status: status)
                        context.insert(trip)
                        dismiss()
                    }
                }
            }
            .onAppear {
                start = suggestedStart ?? RecommendationEngine.suggestedStart(for: destination) ?? .now
                nights = destination.suggestedNights
                chosenParty = party
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - New trip by hand

struct NewPlanSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var name = ""
    @State private var destination = ""
    @State private var hasDates = false
    @State private var start = Date.now
    @State private var nights = 3
    @State private var status = PlanStatus.planning

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Trip name (e.g. Big Bear Snow Weekend)", text: $name)
                    TextField("Destination (e.g. Big Bear Lake, CA)", text: $destination)
                }
                Section {
                    Toggle("Pick Dates Now", isOn: $hasDates)
                    if hasDates {
                        DatePicker("Start", selection: $start, displayedComponents: .date)
                        Stepper("\(nights) night\(nights == 1 ? "" : "s")", value: $nights, in: 1...60)
                        Picker("Status", selection: $status) {
                            Text(PlanStatus.planning.title).tag(PlanStatus.planning)
                            Text(PlanStatus.booked.title).tag(PlanStatus.booked)
                        }
                    }
                }
            }
            .navigationTitle("New Trip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        let trip = PlannedTrip()
                        trip.name = name.trimmingCharacters(in: .whitespaces)
                        trip.destinationName = destination.trimmingCharacters(in: .whitespaces)
                        trip.startDate = hasDates ? Calendar.current.startOfDay(for: start) : nil
                        trip.nights = nights
                        trip.status = hasDates ? status : .idea
                        trip.bookAheadDays = 60
                        context.insert(trip)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

import SwiftData
import SwiftUI
import WeShouldGoDomain

/// Edits live models; the detail view saves when the editor closes.
struct EntryEditor: View {
    let target: EditTarget
    let trip: Trip
    let travelers: [Traveler]
    let onDone: () -> Void

    @Environment(AppModel.self) private var app

    var body: some View {
        NavigationStack {
            Group {
                switch target {
                case .transport(let leg): TransportEditor(leg: leg, trip: trip, travelers: travelers)
                case .lodging(let stay): LodgingEditor(stay: stay, travelers: travelers)
                case .place(let place): PlaceEditor(place: place, trip: trip, travelers: travelers)
                case .item(let item): ItineraryItemEditor(item: item, trip: trip, travelers: travelers)
                }
            }
            .formStyle(.grouped)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: onDone)
                }
                ToolbarItem(placement: .destructiveAction) {
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        delete()
                        onDone()
                    }
                }
            }
        }
    }

    private func delete() {
        switch target {
        case .transport(let model): app.context.delete(model)
        case .lodging(let model): app.context.delete(model)
        case .place(let model): app.context.delete(model)
        case .item(let model): app.context.delete(model)
        }
    }
}

/// "Day 2 · Sun, Apr 11" picker for relative trip days.
struct DayIndexPicker: View {
    let trip: Trip
    @Binding var dayIndex: Int?
    var allowsUnscheduled = true

    var body: some View {
        let count = max(trip.dayCount ?? 7, (dayIndex ?? 0) + 1)
        Picker("Day", selection: $dayIndex) {
            if allowsUnscheduled {
                Text("Not scheduled").tag(Int?.none)
            }
            ForEach(0..<count, id: \.self) { index in
                Text(label(index)).tag(Int?.some(index))
            }
        }
    }

    private func label(_ index: Int) -> String {
        guard let start = trip.start else { return String(localized: "Day \(index + 1)") }
        return Fmt.dayHeader(.date(start.adding(days: index)), tripStart: start)
    }
}

struct TransportEditor: View {
    @Bindable var leg: Transport
    let trip: Trip
    let travelers: [Traveler]

    @Environment(AppModel.self) private var app

    var body: some View {
        Form {
            Picker("Kind", selection: Binding(get: { leg.kind }, set: { leg.kind = $0 })) {
                ForEach(TransportKind.allCases, id: \.self) { kind in
                    Label(kind.label, systemImage: kind.symbol).tag(kind)
                }
            }

            if leg.kind == .flight {
                flightSection
            } else {
                routeSection
            }

            Section("Departure") {
                ZonedDatePicker(title: "Departs", date: $leg.departAt, timeZoneID: $leg.departTimeZoneID,
                                defaultDate: trip.start?.date(atMinutes: 9 * 60, in: leg.departTimeZone) ?? .now)
            }
            Section("Arrival") {
                ZonedDatePicker(title: "Arrives", date: $leg.arriveAt, timeZoneID: $leg.arriveTimeZoneID,
                                defaultDate: leg.departAt?.addingTimeInterval(3 * 3600) ?? .now)
                if let depart = leg.departAt, let arrive = leg.arriveAt, arrive <= depart {
                    DateWarning(text: "This arrives before it departs. Check the dates and time zones.")
                }
            }

            if leg.kind == .drive {
                driveSection
            }

            if leg.kind == .flight {
                BookingChecklistSection(leg: leg, travelers: flightTravelers)
                familySection
            }

            Section("Who's doing what") {
                AssigneePicker(selection: $leg.assigneeIDs, travelers: travelers)
                ResponsiblePicker(selection: $leg.responsibleID, travelers: travelers,
                                  title: leg.kind == .drive ? "Driver" : "Who's booking")
            }

            Section("Booking") {
                TextField("Confirmation code", text: $leg.confirmationCode)
                    .autocorrectionDisabled()
                    .monospaced()
                TextField("Cost", value: $leg.cost, format: .currency(code: leg.currencyCode))
                TextField("Notes", text: $leg.notes, axis: .vertical)
            }
        }
        .navigationTitle(leg.kind.label)
    }

    private var flightTravelers: [Traveler] {
        leg.assigneeIDs.isEmpty ? travelers : travelers.filter { leg.assigneeIDs.contains($0.id) }
    }

    private var flightSection: some View {
        Section("Flight") {
            TextField("Airline", text: $leg.airline)
            TextField("Flight number", text: $leg.flightNumber)
                #if os(iOS)
                .textContentType(.flightNumber)
                .textInputAutocapitalization(.characters)
                #endif
            HStack {
                TextField("From (IATA)", text: uppercased(\.departAirport))
                TextField("Terminal", text: $leg.departTerminal)
            }
            HStack {
                TextField("To (IATA)", text: uppercased(\.arriveAirport))
                TextField("Terminal", text: $leg.arriveTerminal)
            }
            TextField("Seats", text: $leg.seats)
            ForEach(leg.connections.indices, id: \.self) { index in
                HStack {
                    TextField("Connection (IATA)", text: $leg.connections.element(index, \.airport, default: ""))
                    TextField("Terminal", text: $leg.connections.element(index, \.terminal, default: ""))
                }
            }
            .onDelete { leg.connections.remove(atOffsets: $0) }
            Button("Add Connection", systemImage: "plus") {
                leg.connections.append(FlightConnection())
            }
        }
    }

    private var routeSection: some View {
        Section("Route") {
            placeField("From", place: $leg.departPlace, zone: $leg.departTimeZoneID)
            placeField("To", place: $leg.arrivePlace, zone: $leg.arriveTimeZoneID)
        }
    }

    private var driveSection: some View {
        Section {
            if let computed = leg.computedDurationSeconds {
                LabeledContent("Estimated drive", value: Fmt.duration(computed))
                if let distance = leg.computedDistanceMeters {
                    LabeledContent("Distance", value: Fmt.distance(distance))
                }
            }
            Button("Recalculate with Maps", systemImage: "arrow.triangle.2.circlepath") {
                Task { await app.driveTimes.recompute(trip, force: true) }
            }
            Toggle("Override drive time", isOn: Binding(
                get: { leg.manualDurationSeconds != nil },
                set: { leg.manualDurationSeconds = $0 ? (leg.computedDurationSeconds ?? 2 * 3600) : nil }
            ))
            if let manual = leg.manualDurationSeconds {
                Stepper("Drive time: \(Fmt.duration(manual))", value: Binding(
                    get: { manual / 60 },
                    set: { leg.manualDurationSeconds = $0 * 60 }
                ), in: 5...(48 * 60), step: 5)
            }
            TextField("Route notes", text: $leg.routeNotes, axis: .vertical)
        } header: {
            Text("Drive")
        }
    }

    @ViewBuilder
    private var familySection: some View {
        let kids = travelers.filter { $0.info.isChild(on: trip.start ?? .today()) }
        if !kids.isEmpty {
            Section("Kids on this flight") {
                ForEach(kids) { kid in
                    let lapUntil = kid.info.lapInfantUntil
                    VStack(alignment: .leading) {
                        Toggle("\(kid.name): lap infant", isOn: membership(\.lapInfantTravelerIDs, kid.id))
                        if let lapUntil {
                            Text("Lap infant until \(Fmt.shortDate(lapUntil))")
                                .font(.caption)
                                .foregroundStyle(lapUntil <= (trip.end ?? lapUntil) ? Color.orange : .secondary)
                        }
                    }
                    Toggle("\(kid.name): car seat on board", isOn: membership(\.carSeatOnboardTravelerIDs, kid.id))
                }
                Toggle("Gate-check stroller", isOn: $leg.strollerGateCheck)
            }
        }
    }

    private func placeField(_ title: LocalizedStringKey, place: Binding<PlaceRef>, zone: Binding<String>) -> some View {
        HStack {
            TextField(title, text: place.name)
            PlaceSearchButton(title: "Find", initialQuery: place.wrappedValue.name) { result in
                place.wrappedValue = PlaceRef(name: result.name, address: result.address, latitude: result.latitude, longitude: result.longitude)
                if let identifier = result.timeZoneID { zone.wrappedValue = identifier }
            }
            .labelStyle(.iconOnly)
        }
    }

    /// Uppercases IATA codes and, for known airports, fills the place and its time zone (spec §8.4).
    private func uppercased(_ keyPath: ReferenceWritableKeyPath<Transport, String>) -> Binding<String> {
        Binding(get: { leg[keyPath: keyPath] }, set: { newValue in
            let code = newValue.uppercased()
            leg[keyPath: keyPath] = code
            guard let airport = ReferenceData.airport(code) else { return }
            let place = PlaceRef(name: airport.name, address: airport.city, latitude: airport.latitude, longitude: airport.longitude)
            if keyPath == \Transport.departAirport {
                if let depart = leg.departAt { leg.departAt = WallClock.reinterpret(depart, from: leg.departTimeZone, to: .resolved(airport.timeZoneID)) }
                leg.departTimeZoneID = airport.timeZoneID
                leg.departPlace = place
            } else if keyPath == \Transport.arriveAirport {
                if let arrive = leg.arriveAt { leg.arriveAt = WallClock.reinterpret(arrive, from: leg.arriveTimeZone, to: .resolved(airport.timeZoneID)) }
                leg.arriveTimeZoneID = airport.timeZoneID
                leg.arrivePlace = place
            }
        })
    }

    private func membership(_ keyPath: ReferenceWritableKeyPath<Transport, [UUID]>, _ id: UUID) -> Binding<Bool> {
        Binding(
            get: { leg[keyPath: keyPath].contains(id) },
            set: { isOn in
                if isOn { leg[keyPath: keyPath].append(id) } else { leg[keyPath: keyPath].removeAll { $0 == id } }
            }
        )
    }
}

private struct DateWarning: View {
    let text: LocalizedStringKey

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .font(.caption)
            .foregroundStyle(.orange)
    }
}

struct LodgingEditor: View {
    @Bindable var stay: Lodging
    let travelers: [Traveler]

    @State private var copiedRequest = false

    var body: some View {
        Form {
            Section {
                HStack {
                    TextField("Name", text: $stay.name)
                    PlaceSearchButton(title: "Find", initialQuery: stay.name) { result in
                        if stay.name.isEmpty { stay.name = result.name }
                        stay.address = result.address
                        stay.latitude = result.latitude
                        stay.longitude = result.longitude
                        if let zone = result.timeZoneID {
                            if let checkIn = stay.checkIn { stay.checkIn = WallClock.reinterpret(checkIn, from: stay.timeZone, to: .resolved(zone)) }
                            if let checkOut = stay.checkOut { stay.checkOut = WallClock.reinterpret(checkOut, from: stay.timeZone, to: .resolved(zone)) }
                            stay.timeZoneID = zone
                        }
                    }
                    .labelStyle(.iconOnly)
                }
                Picker("Kind", selection: Binding(get: { stay.kind }, set: { stay.kind = $0 })) {
                    ForEach(LodgingKind.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                TextField("Address", text: $stay.address, axis: .vertical)
                    .textContentType(.fullStreetAddress)
            }

            Section("Dates") {
                ZonedDatePicker(title: "Check in", date: $stay.checkIn, timeZoneID: $stay.timeZoneID)
                if let checkOut = stay.checkOut {
                    DatePicker("Check out", selection: Binding(get: { checkOut }, set: { stay.checkOut = $0 }))
                        .environment(\.timeZone, stay.timeZone)
                } else {
                    Button("Add check out") { stay.checkOut = stay.checkIn?.addingTimeInterval(3 * 24 * 3600) ?? .now }
                }
                if let checkIn = stay.checkIn, let checkOut = stay.checkOut, checkOut <= checkIn {
                    DateWarning(text: "Check-out is before check-in.")
                }
                Toggle("Free cancellation deadline", isOn: Binding(
                    get: { stay.freeCancellationUntil != nil },
                    set: { stay.freeCancellationUntil = $0 ? (stay.checkIn?.addingTimeInterval(-7 * 24 * 3600) ?? .now) : nil }
                ))
                if let deadline = stay.freeCancellationUntil {
                    DatePicker("Cancel by", selection: Binding(get: { deadline }, set: { stay.freeCancellationUntil = $0 }))
                        .environment(\.timeZone, stay.timeZone)
                }
            }

            Section("Booking") {
                TextField("Confirmation code", text: $stay.confirmationCode)
                    .autocorrectionDisabled()
                    .monospaced()
                TextField("Website", text: $stay.urlString)
                    .textContentType(.URL)
                    .autocorrectionDisabled()
                TextField("Phone", text: $stay.phone)
                    .textContentType(.telephoneNumber)
                TextField("Host contact", text: $stay.hostContact)
                TextField("Cost", value: $stay.cost, format: .currency(code: stay.currencyCode))
            }

            Section {
                ForEach(FamilyAmenities.allKeyPaths, id: \.label) { amenity in
                    Picker(amenity.label, selection: $stay.amenities[dynamicMember: amenity.keyPath]) {
                        ForEach(AmenityState.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                }
                Button(copiedRequest ? "Copied" : "Copy request for host", systemImage: "doc.on.doc") {
                    Clipboard.copy(hostRequest)
                    copiedRequest = true
                }
                .disabled(hostRequest.isEmpty)
            } header: {
                Text("Family amenities")
            }

            Section("Rooms") {
                ForEach($stay.rooms) { $room in
                    VStack(alignment: .leading) {
                        TextField("Room", text: $room.name)
                        AssigneePicker(selection: $room.occupantIDs, travelers: travelers, title: "In this room")
                    }
                }
                .onDelete { stay.rooms.remove(atOffsets: $0) }
                Button("Add Room", systemImage: "plus") { stay.rooms.append(Room(name: String(localized: "Room \(stay.rooms.count + 1)"))) }
            }

            Section("Who's doing what") {
                AssigneePicker(selection: $stay.assigneeIDs, travelers: travelers)
                ResponsiblePicker(selection: $stay.responsibleID, travelers: travelers, title: "Who's booking")
            }

            Section("Notes") {
                TextField("Notes", text: $stay.notes, axis: .vertical)
            }
        }
        .navigationTitle(stay.name.isEmpty ? String(localized: "Stay") : stay.name)
    }

    /// "Request from host" quick-copy message for amenities we need but don't know about (spec §6.13).
    private var hostRequest: String {
        let asks = FamilyAmenities.allKeyPaths.filter { stay.amenities[keyPath: $0.keyPath] == .unknown }.map(\.label)
        guard !asks.isEmpty else { return "" }
        return String(localized: "Hi! We're traveling with a little one. Could you let us know if the place has: \(asks.formatted(.list(type: .and)))? Thank you!")
    }
}

struct PlaceEditor: View {
    @Bindable var place: Place
    let trip: Trip
    let travelers: [Traveler]

    var body: some View {
        Form {
            Section {
                HStack {
                    TextField("Name", text: $place.name)
                    PlaceSearchButton(title: "Find", initialQuery: place.name.isEmpty ? trip.destinationName : place.name) { result in
                        place.name = result.name
                        place.address = result.address
                        place.latitude = result.latitude
                        place.longitude = result.longitude
                        place.mapItemIdentifier = result.mapItemIdentifier
                        if let zone = result.timeZoneID, zone != trip.timeZoneID { place.timeZoneID = zone }
                    }
                    .labelStyle(.iconOnly)
                }
                Picker("Category", selection: Binding(get: { place.category }, set: { place.category = $0 })) {
                    ForEach(PlaceCategory.allCases, id: \.self) { Label($0.label, systemImage: $0.symbol).tag($0) }
                }
                Picker("Status", selection: Binding(get: { place.status }, set: { newValue in
                    place.status = newValue
                    if newValue == .planned, place.dayIndex == nil { place.dayIndex = 0 }
                })) {
                    ForEach(PlaceStatus.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Toggle("Must-do", isOn: $place.isMustDo)
            }

            if place.status == .planned || place.status == .visited {
                Section("When") {
                    DayIndexPicker(trip: trip, dayIndex: $place.dayIndex)
                    OptionalClockPicker(title: "Start", minutes: $place.startMinutes)
                    if place.startMinutes != nil {
                        OptionalClockPicker(title: "End", minutes: $place.endMinutes, defaultMinutes: (place.startMinutes ?? 540) + 60)
                    }
                }
            }

            Section("Family") {
                Picker("Kid-friendly", selection: Binding(get: { place.isKidFriendly }, set: { place.isKidFriendly = $0 })) {
                    Text("Unknown").tag(TriState.unknown)
                    Text("Yes").tag(TriState.yes)
                    Text("No").tag(TriState.no)
                }
                TextField("Ages (e.g. 1–5)", text: $place.ageRange)
                AssigneePicker(selection: $place.assigneeIDs, travelers: travelers)
            }

            Section("Details") {
                TextField("Address", text: $place.address, axis: .vertical)
                TextField("Website", text: $place.urlString)
                    .textContentType(.URL)
                    .autocorrectionDisabled()
                TextField("Phone", text: $place.phone)
                    .textContentType(.telephoneNumber)
                TextField("Notes", text: $place.notes, axis: .vertical)
                if let url = MapsLink.url(name: place.name, latitude: place.latitude, longitude: place.longitude, address: place.address) {
                    Link(destination: url) {
                        Label("Open in Maps", systemImage: "map")
                    }
                }
            }
        }
        .navigationTitle(place.name.isEmpty ? String(localized: "Place") : place.name)
    }
}

struct ItineraryItemEditor: View {
    @Bindable var item: ItineraryItem
    let trip: Trip
    let travelers: [Traveler]

    var body: some View {
        Form {
            Section {
                TextField("Title", text: $item.title)
                DayIndexPicker(trip: trip, dayIndex: Binding(get: { item.dayIndex }, set: { item.dayIndex = $0 ?? 0 }), allowsUnscheduled: false)
                OptionalClockPicker(title: "Start", minutes: $item.startMinutes)
                if item.startMinutes != nil {
                    OptionalClockPicker(title: "End", minutes: $item.endMinutes, defaultMinutes: (item.startMinutes ?? 540) + 60)
                }
            }
            Section("Who's doing what") {
                AssigneePicker(selection: $item.assigneeIDs, travelers: travelers)
                ResponsiblePicker(selection: $item.responsibleID, travelers: travelers, title: "Responsible")
            }
            Section("Notes") {
                TextField("Notes", text: $item.notes, axis: .vertical)
            }
        }
        .navigationTitle(item.title.isEmpty ? String(localized: "Activity") : item.title)
    }
}

/// Split one slot into parallel entries for different people (spec §6.22).
struct SplitGroupSheet: View {
    let item: ItineraryItem
    let travelers: [Traveler]

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var groupOf: [UUID: Int] = [:]
    @State private var secondTitle = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(travelers) { traveler in
                        Picker(selection: Binding(get: { groupOf[traveler.id] ?? 0 }, set: { groupOf[traveler.id] = $0 })) {
                            Text("Group 1").tag(0)
                            Text("Group 2").tag(1)
                        } label: {
                            HStack {
                                TravelerBadge(traveler: traveler)
                                Text(traveler.name)
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                } footer: {
                    Text("Group 1 keeps “\(item.title)”. Group 2 gets its own entry at the same time.")
                }
                Section("Group 2 plans") {
                    TextField("What group 2 is doing", text: $secondTitle)
                }
            }
            .navigationTitle("Split Group")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Split", action: split)
                        .disabled(groups.contains { $0.isEmpty })
                }
            }
            .onAppear {
                for traveler in travelers { groupOf[traveler.id] = groupOf[traveler.id] ?? 0 }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var groups: [[UUID]] {
        [travelers.filter { (groupOf[$0.id] ?? 0) == 0 }.map(\.id), travelers.filter { groupOf[$0.id] == 1 }.map(\.id)]
    }

    private func split() {
        let parts = app.repository.split(item, into: groups)
        if parts.count > 1, !secondTitle.isEmpty { parts[1].title = secondTitle }
        app.repository.trySave()
        dismiss()
    }
}

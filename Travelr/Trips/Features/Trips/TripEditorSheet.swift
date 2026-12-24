import CoreLocation
import MapKit
import PhotosUI
import SwiftData
import SwiftUI
import WeShouldGoAI
import WeShouldGoDomain
import WeShouldGoMaps

/// Fields the description bar can fill in — used to mark suggestions (spec: suggested ≠ user-entered).
enum DraftField: Hashable {
    case title, destination, dates, timeZone, travelers, tags, mode, driveTimes, airports
}

/// Value copy of the editable trip fields, so Cancel never touches the store.
struct TripDraft {
    var title = ""
    var destinationName = ""
    var destinationLatitude: Double?
    var destinationLongitude: Double?
    var status: TripStatus = .planning
    var hasDates = false
    var start = LocalDate.today().adding(days: 30)
    var end = LocalDate.today().adding(days: 33)
    var datesAreTentative = false
    var targetWindow = ""
    var timeZoneID = TimeZone.current.identifier
    var travelerIDs: [UUID] = []
    var tagsText = ""
    var showNapBlocks = true
    var coverImageData: Data?
    var coverThumbnailData: Data?

    // Getting there (new trips)
    var mode: WeShouldGoAI.TravelMode?
    var addDriveFromHome = true
    var addDriveHome = true
    var driveDepartMinutes = 9 * 60
    var driveReturnMinutes = 10 * 60
    var departureAirports: [String] = []

    /// Fields filled by suggestion rather than typed or spoken by the user.
    var suggested: Set<DraftField> = []

    init() {}

    init(_ trip: Trip) {
        title = trip.title
        destinationName = trip.destinationName
        destinationLatitude = trip.destinationLatitude
        destinationLongitude = trip.destinationLongitude
        status = trip.status
        hasDates = trip.start != nil
        start = trip.start ?? start
        end = trip.end ?? trip.start ?? end
        datesAreTentative = trip.datesAreTentative
        targetWindow = trip.targetWindow
        timeZoneID = trip.timeZoneID
        travelerIDs = trip.travelerIDs
        tagsText = trip.tags.joined(separator: ", ")
        showNapBlocks = trip.showNapBlocks
        coverImageData = trip.coverImageData
        coverThumbnailData = trip.coverThumbnailData
    }

    func apply(to trip: Trip) {
        trip.title = title.trimmingCharacters(in: .whitespaces)
        trip.destinationName = destinationName
        trip.destinationLatitude = destinationLatitude
        trip.destinationLongitude = destinationLongitude
        trip.status = status
        trip.start = hasDates ? start : nil
        trip.end = hasDates ? max(start, end) : nil
        trip.datesAreTentative = hasDates && datesAreTentative
        trip.targetWindow = targetWindow
        trip.timeZoneID = timeZoneID
        trip.travelerIDs = travelerIDs
        trip.tags = tagsText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        trip.showNapBlocks = showNapBlocks
        trip.coverImageData = coverImageData
        trip.coverThumbnailData = coverThumbnailData
    }
}

/// Prefill handed to the New Trip sheet — from the nonstop explorer, and
/// from Travelr's Finder, trip options and idea list ("Add to Plan").
struct TripPrefill {
    var destination: String
    /// When nil, the editor looks the destination up in Apple Maps.
    var latitude: Double?
    var longitude: Double?
    var timeZoneID: String?
    var window: ClosedRange<LocalDate>?
    var departureAirports: [String]
    var title: String? = nil
    var mode: WeShouldGoAI.TravelMode? = .fly
    var tags: [String] = []
    /// Only travelers 18 and over ("Adults only" in the Finder).
    var adultsOnly = false
    /// Book-ahead lead time from a curated pick; becomes a reminder when the
    /// trip is saved with dates.
    var bookAheadDays = 0
    var anchorBooking = ""
    /// A day-by-day plan from Travelr's itinerary planner, added to the trip
    /// on save.
    var itinerary: TripItinerary? = nil
}

/// Create (trip == nil) or edit a trip's basics.
struct TripEditorSheet: View {
    let trip: Trip?

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Query(sort: [SortDescriptor(\Traveler.sortOrder), SortDescriptor(\Traveler.createdAt)]) private var travelers: [Traveler]
    @State private var draft = TripDraft()
    @State private var didLoad = false
    @State private var photoItem: PhotosPickerItem?
    @State private var description = ""
    @State private var isParsing = false
    @State private var driveEstimate: DriveEstimate?
    @State private var isShowingNonstop = false
    /// Kept after load so save can add the booking reminder.
    @State private var prefill: TripPrefill?
    /// Days the start moved, while asking whether the bookings move too.
    @State private var pendingMove: Int?

    private var isNew: Bool { trip == nil }
    private var home: HouseholdSettings { app.repository.householdSettings() }

    var body: some View {
        NavigationStack {
            Form {
                if isNew {
                    DescribeTripBar(text: $description, isParsing: isParsing) { Task { await describe() } }
                }

                Section {
                    HStack {
                        TextField("Trip name", text: tracked(\.title, .title))
                            .font(.title3)
                        SuggestedBadge(isShown: draft.suggested.contains(.title))
                    }
                    HStack {
                        TextField("Destination", text: tracked(\.destinationName, .destination))
                            .textContentType(.addressCity)
                        SuggestedBadge(isShown: draft.suggested.contains(.destination))
                        PlaceSearchButton(title: "Find", initialQuery: draft.destinationName) { result in
                            setDestination(result, suggested: false)
                        }
                        .labelStyle(.iconOnly)
                    }
                    Picker("Status", selection: $draft.status) {
                        ForEach(TripStatus.allCases, id: \.self) { status in
                            Label(status.label, systemImage: status.symbol).tag(status)
                        }
                    }
                }

                Section {
                    Toggle(isOn: Binding(get: { draft.hasDates }, set: { draft.hasDates = $0; draft.suggested.remove(.dates) }).animation()) {
                        HStack {
                            Text("Set dates")
                            SuggestedBadge(isShown: draft.suggested.contains(.dates))
                        }
                    }
                    if draft.hasDates {
                        DatePicker("Start", selection: floating(\.start), displayedComponents: .date)
                        DatePicker("End", selection: floating(\.end), in: draft.start.floatingDate..., displayedComponents: .date)
                        Toggle("Dates are tentative", isOn: $draft.datesAreTentative)
                        if app.calendarOverlay.hasAccess {
                            BusyDayStrip(start: draft.start, end: max(draft.start, draft.end), overlay: app.calendarOverlay)
                        }
                    }
                    TextField("Target window (e.g. Presidents Day weekend 2027)", text: $draft.targetWindow)
                    HStack {
                        TimeZonePicker(title: "Trip time zone", identifier: tracked(\.timeZoneID, .timeZone))
                        SuggestedBadge(isShown: draft.suggested.contains(.timeZone))
                    }
                } header: {
                    Text("When")
                }
                .environment(\.timeZone, .gmt)

                if isNew {
                    gettingThereSection
                }

                Section {
                    if travelers.isEmpty {
                        Text("Add your family in the Family tab to assign people to trips.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(travelers) { traveler in
                        Toggle(isOn: Binding(
                            get: { draft.travelerIDs.contains(traveler.id) },
                            set: { isOn in
                                draft.suggested.remove(.travelers)
                                if isOn {
                                    draft.travelerIDs.append(traveler.id)
                                } else {
                                    draft.travelerIDs.removeAll { $0 == traveler.id }
                                }
                            }
                        )) {
                            HStack {
                                TravelerBadge(traveler: traveler)
                                Text(traveler.name)
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("Who's going")
                        SuggestedBadge(isShown: draft.suggested.contains(.travelers))
                    }
                }

                Section("Details") {
                    HStack {
                        TextField("Tags (snow, beach, hiking…)", text: tracked(\.tagsText, .tags))
                            .autocorrectionDisabled()
                        SuggestedBadge(isShown: draft.suggested.contains(.tags))
                    }
                    Toggle("Show nap & bedtime blocks", isOn: $draft.showNapBlocks)
                    // PhotosPicker's label closure is nonisolated: capture values first.
                    let hasCover = draft.coverImageData != nil
                    let thumbnail = draft.coverThumbnailData
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        HStack {
                            Label(hasCover ? "Change cover photo" : "Add cover photo", systemImage: "photo")
                            Spacer()
                            CoverThumbnail(data: thumbnail, symbol: "photo", size: 44)
                        }
                    }
                    if draft.coverImageData != nil {
                        Button("Remove cover photo", role: .destructive) {
                            draft.coverImageData = nil
                            draft.coverThumbnailData = nil
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(isNew ? "New Trip" : "Edit Trip")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? "Create" : "Done", action: save)
                        .disabled(draft.title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear(perform: load)
            .confirmationDialog(
                "Move the bookings too?",
                isPresented: Binding(get: { pendingMove != nil }, set: { if !$0 { pendingMove = nil } }),
                titleVisibility: .visible,
                presenting: pendingMove
            ) { days in
                Button("Move Them \(abs(days)) Day\(abs(days) == 1 ? "" : "s") \(days > 0 ? "Later" : "Earlier")") { commit(movingBookingsBy: days) }
                Button("Keep Their Dates") { commit(movingBookingsBy: 0) }
            } message: { _ in
                Text("\(trip?.datedBookingCount ?? 0) flights, drives or stays have their own dates. Keep them if they're already booked for those days.")
            }
            .onChange(of: photoItem) { _, item in
                Task { await loadPhoto(item) }
            }
            .task(id: driveKey) { await estimateDrive() }
            .sheet(isPresented: $isShowingNonstop) {
                NonstopExplorerView(
                    initialOrigins: Set(draft.departureAirports),
                    initialWindow: draft.hasDates ? draft.start...max(draft.start, draft.end) : nil
                ) { destination, window in
                    applyNonstop(destination, window: window)
                }
            }
        }
    }

    // MARK: Getting there

    @ViewBuilder
    private var gettingThereSection: some View {
        Section {
            Picker(selection: Binding(get: { draft.mode }, set: { draft.mode = $0; draft.suggested.remove(.mode) })) {
                Text("Not sure yet").tag(WeShouldGoAI.TravelMode?.none)
                Label("Drive", systemImage: "car.fill").tag(WeShouldGoAI.TravelMode?.some(.drive))
                Label("Fly", systemImage: "airplane").tag(WeShouldGoAI.TravelMode?.some(.fly))
            } label: {
                HStack {
                    Text("Travel by")
                    SuggestedBadge(isShown: draft.suggested.contains(.mode))
                }
            }

            if draft.mode == .drive {
                Toggle("Drive from home", isOn: $draft.addDriveFromHome)
                if draft.addDriveFromHome {
                    if home.homeLatitude == nil {
                        Text("Add your home address in Settings so the drive can start from home.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    HStack {
                        OptionalClockPicker(title: "Leave home", minutes: Binding(
                            get: { draft.driveDepartMinutes },
                            set: { draft.driveDepartMinutes = $0 ?? 9 * 60; draft.suggested.remove(.driveTimes) }
                        ))
                        SuggestedBadge(isShown: draft.suggested.contains(.driveTimes))
                    }
                    if let estimate = driveEstimate {
                        LabeledContent("Drive time", value: "≈ \(Fmt.duration(estimate.durationSeconds)) · \(Fmt.distance(estimate.distanceMeters))")
                    } else if draft.destinationLatitude != nil, home.homeLatitude != nil {
                        LabeledContent("Drive time") { ProgressView() }
                    }
                    Toggle("Drive home at the end", isOn: $draft.addDriveHome)
                    if draft.addDriveHome {
                        OptionalClockPicker(title: "Leave for home", minutes: Binding(
                            get: { draft.driveReturnMinutes },
                            set: { draft.driveReturnMinutes = $0 ?? 10 * 60; draft.suggested.remove(.driveTimes) }
                        ))
                    }
                }
            } else if draft.mode == .fly {
                HStack {
                    AirportCodesField(title: "From airports (e.g. SAN, LAX)", codes: Binding(
                        get: { draft.departureAirports },
                        set: {
                            draft.departureAirports = $0
                            draft.suggested.remove(.airports)
                        }
                    ))
                    SuggestedBadge(isShown: draft.suggested.contains(.airports))
                }
            }
            Button("Where can we fly nonstop?", systemImage: "airplane.departure") { isShowingNonstop = true }
        } header: {
            Text("Getting there")
        } footer: {
            if draft.mode == .drive, draft.addDriveFromHome {
                Text("Adds a drive from home on the first day\(draft.addDriveHome ? " and back on the last" : ""). Drive times come from Apple Maps.")
            }
        }
    }

    private var driveKey: String {
        "\(draft.mode?.rawValue ?? "")-\(draft.destinationLatitude ?? 0)-\(draft.destinationLongitude ?? 0)"
    }

    private func estimateDrive() async {
        driveEstimate = nil
        guard draft.mode == .drive, let lat = draft.destinationLatitude, let lon = draft.destinationLongitude,
              let homeLat = home.homeLatitude, let homeLon = home.homeLongitude else { return }
        driveEstimate = try? await DriveTimeService.eta(
            from: WeShouldGoMaps.Coordinate(latitude: homeLat, longitude: homeLon),
            to: WeShouldGoMaps.Coordinate(latitude: lat, longitude: lon)
        )
    }

    // MARK: Describe your trip

    /// Parses the description, fills stated fields as entered, and suggests the rest.
    private func describe() async {
        let text = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        isParsing = true
        defer { isParsing = false }
        let today = LocalDate.today()
        let parsed = await TripDescriptionParser.parse(
            text, today: today, travelerNames: travelers.map(\.name), airportCodes: Set(ReferenceData.airports.keys)
        )
        var suggested = Set<DraftField>()

        // Stated by the user.
        if let destination = parsed.destination { draft.destinationName = destination }
        if let start = parsed.start {
            draft.hasDates = true
            draft.start = start
            draft.end = parsed.end ?? start.adding(days: parsed.nights ?? 2)
        }
        if let window = parsed.targetWindow { draft.targetWindow = window }
        if !parsed.travelerNames.isEmpty {
            let names = Set(parsed.travelerNames.map { $0.lowercased() })
            draft.travelerIDs = travelers.filter { names.contains($0.name.lowercased()) }.map(\.id)
        }
        if let mode = parsed.mode { draft.mode = mode }
        if !parsed.departureAirports.isEmpty { draft.departureAirports = parsed.departureAirports }
        if !parsed.tags.isEmpty { draft.tagsText = parsed.tags.joined(separator: ", ") }
        if let title = parsed.title { draft.title = title }

        // Resolve the destination with Maps: coordinates and time zone are suggestions.
        if !draft.destinationName.isEmpty, let result = await firstPlace(draft.destinationName) {
            setDestination(result, suggested: true)
            suggested.insert(.timeZone)
        }

        // Suggestions for anything not described.
        if parsed.title == nil {
            draft.title = suggestedTitle(parsed)
            suggested.insert(.title)
        }
        if parsed.start == nil {
            // The first weekend of the month they named, else one at least three weeks out.
            let earliest = parsed.targetMonth.map { max($0, today.adding(days: 1)) } ?? today.adding(days: 21)
            let friday = TripDescriptionParser.nextFriday(onOrAfter: earliest, calendar: Calendar(identifier: .gregorian))
            draft.hasDates = true
            draft.start = friday
            draft.end = friday.adding(days: parsed.nights ?? 2)
            draft.datesAreTentative = true
            suggested.insert(.dates)
        }
        if parsed.travelerNames.isEmpty {
            draft.travelerIDs = travelers.map(\.id)
            suggested.insert(.travelers)
        }
        if parsed.mode == nil {
            draft.mode = suggestedMode()
            if draft.mode != nil { suggested.insert(.mode) }
        }
        if draft.mode == .fly, parsed.departureAirports.isEmpty {
            draft.departureAirports = home.homeAirports
            if !draft.departureAirports.isEmpty { suggested.insert(.airports) }
        }
        if draft.mode == .drive { suggested.insert(.driveTimes) }
        if parsed.tags.isEmpty, let tags = suggestedTags() {
            draft.tagsText = tags
            suggested.insert(.tags)
        }
        draft.status = parsed.start == nil ? .idea : .planning
        draft.suggested = suggested
    }

    private func suggestedTitle(_ parsed: TripDescription) -> String {
        let place = draft.destinationName.split(separator: ",").first.map(String.init) ?? String(localized: "New")
        let kind = parsed.tags.first.map { " \($0)" } ?? ""
        if parsed.nights.map({ $0 <= 3 }) ?? true, draft.hasDates || parsed.start == nil {
            return String(localized: "\(place)\(kind) weekend")
        }
        return String(localized: "\(place)\(kind) trip")
    }

    /// Drive when the destination is within ~6 hours (about 500 km straight-line) of home.
    private func suggestedMode() -> WeShouldGoAI.TravelMode? {
        guard let lat = draft.destinationLatitude, let lon = draft.destinationLongitude,
              let homeLat = home.homeLatitude, let homeLon = home.homeLongitude else { return nil }
        let meters = CLLocation(latitude: lat, longitude: lon).distance(from: CLLocation(latitude: homeLat, longitude: homeLon))
        return meters < 500_000 ? .drive : .fly
    }

    private func suggestedTags() -> String? {
        let name = draft.destinationName.lowercased()
        var tags: [String] = []
        if ["beach", "maui", "hawaii", "cancun", "cabo"].contains(where: name.contains) { tags.append("beach") }
        if ["mammoth", "big bear", "tahoe", "ski"].contains(where: name.contains) { tags.append("snow") }
        if ["national park", "yosemite", "zion", "sequoia", "joshua tree"].contains(where: name.contains) { tags.append("hiking") }
        if let lat = draft.destinationLatitude, let lon = draft.destinationLongitude,
           let airport = NonstopFinder.nearestAirport(latitude: lat, longitude: lon, airports: ReferenceData.airports, withinMeters: 200_000),
           airport.country != "US" {
            tags.append("international")
        }
        return tags.isEmpty ? nil : tags.joined(separator: ", ")
    }

    private func firstPlace(_ query: String) async -> PlaceSearchResult? {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        guard let item = try? await MKLocalSearch(request: request).start().mapItems.first else { return nil }
        return PlaceSearchResult(item)
    }

    private func setDestination(_ result: PlaceSearchResult, suggested: Bool) {
        if !suggested || draft.destinationName.isEmpty { draft.destinationName = result.name }
        draft.destinationLatitude = result.latitude
        draft.destinationLongitude = result.longitude
        if let zone = result.timeZoneID { draft.timeZoneID = zone }
        if !suggested {
            draft.suggested.remove(.destination)
            draft.suggested.remove(.timeZone)
        }
    }

    private func applyNonstop(_ destination: NonstopDestination, window: ClosedRange<LocalDate>) {
        draft.destinationName = destination.airport.city
        draft.destinationLatitude = destination.airport.latitude
        draft.destinationLongitude = destination.airport.longitude
        draft.timeZoneID = destination.airport.timeZoneID
        draft.mode = .fly
        draft.departureAirports = destination.origins
        if !draft.hasDates {
            draft.hasDates = true
            draft.start = window.lowerBound
            draft.end = window.upperBound
            draft.datesAreTentative = true
            draft.suggested.insert(.dates)
        }
        if draft.title.isEmpty {
            draft.title = String(localized: "\(destination.airport.city) trip")
            draft.suggested.insert(.title)
        }
        draft.suggested.subtract([.destination, .mode, .airports, .timeZone])
    }

    // MARK: Helpers

    /// A binding that clears the field's "Suggested" mark as soon as the user edits it.
    private func tracked(_ keyPath: WritableKeyPath<TripDraft, String>, _ field: DraftField) -> Binding<String> {
        let value = $draft[dynamicMember: keyPath]
        let marks = $draft.suggested
        let latitude = $draft.destinationLatitude, longitude = $draft.destinationLongitude
        return Binding(
            get: { value.wrappedValue },
            set: { newValue in
                let changed = newValue != value.wrappedValue
                if changed { marks.wrappedValue.remove(field) }
                value.wrappedValue = newValue
                if changed, field == .destination {
                    // The pin belonged to the old name; saving looks the new one up.
                    latitude.wrappedValue = nil
                    longitude.wrappedValue = nil
                }
            }
        )
    }

    private func floating(_ keyPath: WritableKeyPath<TripDraft, LocalDate>) -> Binding<Date> {
        let day = $draft[dynamicMember: keyPath]
        let end = $draft.end
        let marks = $draft.suggested
        let isStart = keyPath == \TripDraft.start
        return Binding(
            get: { day.wrappedValue.floatingDate },
            set: {
                let picked = LocalDate(floating: $0)
                // Moving the start keeps the trip's length.
                if isStart { end.wrappedValue = end.wrappedValue.adding(days: day.wrappedValue.days(until: picked)) }
                day.wrappedValue = picked
                marks.wrappedValue.remove(.dates)
            }
        )
    }

    private func load() {
        guard !didLoad else { return }
        didLoad = true
        if let trip {
            draft = TripDraft(trip)
        } else {
            // Everyone in the family goes by default.
            draft.travelerIDs = travelers.map(\.id)
            draft.departureAirports = home.homeAirports
            if let prefill = app.newTripPrefill {
                app.newTripPrefill = nil
                self.prefill = prefill
                draft.destinationName = prefill.destination
                draft.destinationLatitude = prefill.latitude
                draft.destinationLongitude = prefill.longitude
                if let zone = prefill.timeZoneID { draft.timeZoneID = zone }
                draft.mode = prefill.mode
                if !prefill.departureAirports.isEmpty { draft.departureAirports = prefill.departureAirports }
                draft.title = prefill.title ?? String(localized: "\(prefill.destination) trip")
                draft.suggested = [.title]
                if !prefill.tags.isEmpty {
                    draft.tagsText = prefill.tags.joined(separator: ", ")
                    draft.suggested.insert(.tags)
                }
                if prefill.adultsOnly {
                    let today = LocalDate.today()
                    draft.travelerIDs = travelers
                        .filter { ($0.info.age(on: today) ?? 18) >= 18 }
                        .map(\.id)
                    draft.suggested.insert(.travelers)
                }
                if prefill.latitude == nil || prefill.timeZoneID == nil {
                    // Place it on the map and pick up its time zone. Coordinates that came with
                    // the pick are kept: a name search can land on a different place.
                    let query = prefill.destination
                    Task {
                        guard let result = await firstPlace(query) else { return }
                        if let lat = draft.destinationLatitude, let lon = draft.destinationLongitude {
                            let distance = CLLocation(latitude: lat, longitude: lon)
                                .distance(from: CLLocation(latitude: result.latitude, longitude: result.longitude))
                            if distance < 300_000, let zone = result.timeZoneID { draft.timeZoneID = zone }
                        } else {
                            setDestination(result, suggested: true)
                        }
                    }
                }
                if let window = prefill.window {
                    draft.hasDates = true
                    draft.start = window.lowerBound
                    draft.end = window.upperBound
                    draft.datesAreTentative = true
                    draft.suggested.insert(.dates)
                }
            }
        }
    }

    private func loadPhoto(_ item: PhotosPickerItem?) async {
        guard let item, let data = try? await item.loadTransferable(type: Data.self) else { return }
        draft.coverImageData = ImageData.downscaled(data, maxPixel: 2400) ?? data
        draft.coverThumbnailData = ImageData.downscaled(data, maxPixel: 240)
    }

    private func save() {
        // Flights, drives and stays are fixed dates; ask before leaving them behind.
        if let trip, draft.hasDates, let oldStart = trip.start, oldStart != draft.start, trip.datedBookingCount > 0 {
            pendingMove = oldStart.days(until: draft.start)
        } else {
            commit(movingBookingsBy: 0)
        }
    }

    private func commit(movingBookingsBy days: Int) {
        let target = trip ?? app.repository.newTrip(title: draft.title)
        draft.apply(to: target)
        app.repository.moveBookings(of: target, byDays: days)
        if isNew, target.status == .planning, !draft.hasDates {
            target.status = .idea
        }
        var plannedPlaces: [Place] = []
        if isNew {
            addGettingThere(to: target)
            addBookingReminder(to: target)
            plannedPlaces = addItinerary(to: target)
        }
        app.repository.trySave()
        if !plannedPlaces.isEmpty { locate(plannedPlaces) }
        if target.destinationLatitude == nil, !draft.destinationName.trimmingCharacters(in: .whitespaces).isEmpty {
            locateDestination(of: target)
        }
        dismiss()
        if isNew { app.openTrip(target.id) }
    }

    /// Looks up a typed destination after saving, for the map, weather, nonstop filter and drive time.
    private func locateDestination(of trip: Trip) {
        let name = draft.destinationName
        let repository = app.repository
        Task {
            guard let result = await firstPlace(name), !trip.isDeleted, trip.destinationName == name,
                  trip.destinationLatitude == nil else { return }
            trip.destinationLatitude = result.latitude
            trip.destinationLongitude = result.longitude
            // The drive to (and from) it was created without a pin.
            for leg in trip.transports where leg.kind == .drive {
                if leg.arrivePlace.name == name, !leg.arrivePlace.hasCoordinate {
                    leg.arrivePlace.latitude = result.latitude
                    leg.arrivePlace.longitude = result.longitude
                }
                if leg.departPlace.name == name, !leg.departPlace.hasCoordinate {
                    leg.departPlace.latitude = result.latitude
                    leg.departPlace.longitude = result.longitude
                }
            }
            repository.trySave()
        }
    }

    /// A pick's book-ahead lead time becomes a reminder ("Book: campsite on
    /// recreation.gov") at 9 AM that many days before the start — or
    /// tomorrow morning if that's already passed.
    private func addBookingReminder(to trip: Trip) {
        guard let prefill, prefill.bookAheadDays > 0, draft.hasDates else { return }
        let due = draft.start.adding(days: -prefill.bookAheadDays).date(atMinutes: 9 * 60, in: .current)
        let soonest = LocalDate.today().adding(days: 1).date(atMinutes: 9 * 60, in: .current)
        let what = prefill.anchorBooking.isEmpty ? String(localized: "lodging and travel") : prefill.anchorBooking
        let reminder = Reminder(kind: .bookBy, fireAt: max(due, soonest),
                                message: String(localized: "Book for \(draft.title): \(what)"))
        app.context.insert(reminder)
        reminder.trip = trip
    }

    /// The itinerary's days become the trip's plan: named places as planned
    /// stops (on the timeline and the map), other activities as itinerary
    /// items, where to stay on day 1, and the tips as a trip note.
    /// - Returns: the new places, to look up on the map after saving.
    private func addItinerary(to trip: Trip) -> [Place] {
        guard let plan = prefill?.itinerary else { return [] }
        let lastDay = draft.hasDates ? max(0, draft.start.days(until: max(draft.start, draft.end))) : Int.max
        var places: [Place] = []

        if !plan.stayArea.isEmpty {
            let stay = app.repository.addItineraryItem(
                to: trip, dayIndex: 0, title: String(localized: "Stay around \(plan.stayArea)"))
            stay.notes = plan.stayReason
        }
        for day in plan.days where day.index <= lastDay {
            for (order, stop) in day.stops.enumerated() {
                if stop.placeName.isEmpty {
                    let item = app.repository.addItineraryItem(to: trip, dayIndex: day.index, title: stop.title)
                    item.startMinutes = stop.minutes
                    item.notes = stop.note
                } else {
                    let place = app.repository.addPlace(to: trip, name: stop.placeName, status: .planned)
                    place.category = PlaceCategory(rawValue: stop.category) ?? .sight
                    place.dayIndex = day.index
                    place.startMinutes = stop.minutes
                    place.orderInDay = order
                    place.foundVia = .brainstorm
                    let what = stop.title == stop.placeName ? "" : stop.title
                    place.notes = [what, stop.note].filter { !$0.isEmpty }.joined(separator: " — ")
                    places.append(place)
                }
            }
        }
        if !plan.tips.isEmpty {
            let note = Note(body: plan.tips.map { "• \($0)" }.joined(separator: "\n"))
            app.context.insert(note)
            note.trip = trip
        }
        trip.source = .brainstorm
        return places
    }

    /// Best-effort Apple Maps lookup for the itinerary's places, near the
    /// destination, so they show on the trip map.
    private func locate(_ places: [Place]) {
        let near = draft.destinationLatitude.flatMap { lat in
            draft.destinationLongitude.map { CLLocationCoordinate2D(latitude: lat, longitude: $0) }
        }
        let destination = draft.destinationName
        let repository = app.repository
        Task {
            for place in places.prefix(20) {
                let request = MKLocalSearch.Request()
                request.naturalLanguageQuery = near == nil ? "\(place.name), \(destination)" : place.name
                if let near {
                    request.region = MKCoordinateRegion(center: near, latitudinalMeters: 60_000, longitudinalMeters: 60_000)
                }
                guard let item = try? await MKLocalSearch(request: request).start().mapItems.first else { continue }
                let result = PlaceSearchResult(item)
                place.latitude = result.latitude
                place.longitude = result.longitude
                if place.address.isEmpty { place.address = result.address }
            }
            repository.trySave()
        }
    }

    /// Drive trips get legs from home (and back); MapKit fills in the times after saving.
    private func addGettingThere(to trip: Trip) {
        guard draft.mode == .drive, draft.addDriveFromHome else { return }
        let homeZone = TimeZone.current
        let homePlace = PlaceRef(name: String(localized: "Home"), address: home.homeAddress,
                                 latitude: home.homeLatitude, longitude: home.homeLongitude)
        let destination = PlaceRef(name: draft.destinationName, latitude: draft.destinationLatitude, longitude: draft.destinationLongitude)

        let outbound = app.repository.addTransport(.drive, to: trip)
        outbound.departPlace = homePlace
        outbound.arrivePlace = destination
        outbound.departTimeZoneID = homeZone.identifier
        outbound.arriveTimeZoneID = draft.timeZoneID
        if draft.hasDates { outbound.departAt = draft.start.date(atMinutes: draft.driveDepartMinutes, in: homeZone) }
        if let estimate = driveEstimate {
            outbound.computedDurationSeconds = estimate.durationSeconds
            outbound.computedDistanceMeters = estimate.distanceMeters
            outbound.computedAt = estimate.computedAt
        }

        if draft.addDriveHome {
            let back = app.repository.addTransport(.drive, to: trip)
            back.departPlace = destination
            back.arrivePlace = homePlace
            back.departTimeZoneID = draft.timeZoneID
            back.arriveTimeZoneID = homeZone.identifier
            if draft.hasDates { back.departAt = max(draft.start, draft.end).date(atMinutes: draft.driveReturnMinutes, in: .resolved(draft.timeZoneID)) }
            if let estimate = driveEstimate {
                back.computedDurationSeconds = estimate.durationSeconds
                back.computedDistanceMeters = estimate.distanceMeters
                back.computedAt = estimate.computedAt
            }
        }
    }
}

/// "Describe your trip" — type, or tap the mic and say it.
private struct DescribeTripBar: View {
    @Binding var text: String
    let isParsing: Bool
    let onSubmit: () -> Void

    @State private var dictation = SpeechDictation()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Section {
            HStack(alignment: .top) {
                Image(systemName: "sparkles")
                    .foregroundStyle(.tint)
                    .padding(.top, 2)
                    .accessibilityHidden(true)
                TextField("“Drive to Big Bear with the kids the weekend of Feb 13 to play in the snow”", text: $text, axis: .vertical)
                    .lineLimit(1...4)
                    .submitLabel(.go)
                    .onSubmit(onSubmit)
                micButton
                if isParsing {
                    ProgressView()
                } else {
                    Button("Fill in", systemImage: "arrow.up.circle.fill", action: onSubmit)
                        .labelStyle(.iconOnly)
                        .font(.title2)
                        .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty || dictation.isListening)
                        .buttonStyle(.borderless)
                }
            }
            if dictation.isListening {
                Label("Listening… tap the mic when you're done", systemImage: "waveform")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .symbolEffect(.variableColor.iterative, isActive: !reduceMotion)
            }
            if case .unavailable(let message) = dictation.state {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
        } header: {
            Text("Describe your trip")
        } footer: {
            Text("Type, or tap the mic and say it. Anything you don't mention is filled in for you and marked Suggested.")
        }
        // Live transcript streams into the field.
        .onChange(of: dictation.transcript) { _, transcript in
            if dictation.isListening || !transcript.isEmpty { text = transcript }
        }
        // When listening ends with something said, fill in the trip.
        .onChange(of: dictation.isListening) { wasListening, isListening in
            if wasListening, !isListening, !text.trimmingCharacters(in: .whitespaces).isEmpty { onSubmit() }
        }
        .onDisappear { dictation.stop() }
        .sensoryFeedback(.start, trigger: dictation.isListening) { _, new in new }
    }

    private var micButton: some View {
        Button {
            Task { await dictation.toggle() }
        } label: {
            Image(systemName: dictation.isListening ? "stop.circle.fill" : "mic.circle.fill")
                .font(.title2)
                .foregroundStyle(dictation.isListening ? Color.red : Color.accentColor)
                .symbolEffect(.pulse, isActive: dictation.isListening && !reduceMotion)
                .frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.borderless)
        .disabled(isParsing)
        .accessibilityLabel(dictation.isListening ? "Stop listening" : "Describe your trip out loud")
    }
}

/// Marks a value the app filled in, so it's never mistaken for something the user entered.
struct SuggestedBadge: View {
    let isShown: Bool

    var body: some View {
        if isShown {
            Label("Suggested", systemImage: "sparkles")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.purple)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(.purple.opacity(0.12), in: Capsule())
                .fixedSize()
                .accessibilityLabel("Suggested — not entered by you")
        }
    }
}

/// Days around the chosen dates with a dot where my calendar has events (spec §6.23).
private struct BusyDayStrip: View {
    let start: LocalDate
    let end: LocalDate
    let overlay: CalendarOverlay

    var body: some View {
        let first = start.adding(days: -3)
        let last = end.adding(days: 3)
        let busy = overlay.busyDays(from: first, to: last)
        let days = (0...max(0, first.days(until: last))).map { first.adding(days: $0) }
        VStack(alignment: .leading, spacing: 4) {
            Text("Your calendar").font(.caption).foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(days, id: \.self) { day in
                        let inTrip = day >= start && day <= end
                        VStack(spacing: 2) {
                            Text("\(day.day)")
                                .font(.caption.monospacedDigit())
                                .fontWeight(inTrip ? .semibold : .regular)
                            Circle()
                                .fill(busy.contains(day) ? Color.orange : .clear)
                                .frame(width: 6, height: 6)
                        }
                        .frame(width: 28, height: 36)
                        .background(inTrip ? Color.accentColor.opacity(0.15) : .clear, in: .rect(cornerRadius: 6))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text("\(Fmt.day(day))\(busy.contains(day) ? String(localized: ", busy") : "")"))
                    }
                }
            }
        }
    }
}

#Preview {
    TripEditorSheet(trip: nil)
        .previewEnvironment()
}

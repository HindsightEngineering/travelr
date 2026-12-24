import SwiftData
import SwiftUI
import WeShouldGoDomain
import WeShouldGoSync

struct TripListView: View {
    /// true in the split view (List selection drives the detail column).
    let usesSelection: Bool

    @Environment(AppModel.self) private var app
    @Environment(\.openWindow) private var openWindow
    @Query(sort: \Trip.startDate) private var trips: [Trip]
    @AppStorage(DeviceSettingsKey.tripSort) private var sortRaw = TripSort.tripDate.rawValue
    @AppStorage(DeviceSettingsKey.tripSortAscending) private var ascending = true
    @State private var searchText = ""
    @State private var statusFilter: TripStatus?
    @State private var tagFilter: String?
    @State private var isPastExpanded = false
    @State private var isShowingStats = false
    @State private var sharedTripToDelete: Trip?
    @State private var isShowingNonstop = false
    @State private var nonstopOrigins: Set<String> = []
    @Namespace private var zoom

    private var sort: TripSort { TripSort(rawValue: sortRaw) ?? .tripDate }
    private var today: LocalDate { .today() }

    private var visibleTrips: [Trip] {
        trips.filter { trip in
            guard !app.isPendingDeletion(trip.id) else { return false }
            if let statusFilter, trip.status != statusFilter { return false }
            if let tagFilter, !trip.tags.contains(tagFilter) { return false }
            // Nonstop from the chosen airports during the trip's dates (any month for ideas).
            if !nonstopOrigins.isEmpty, !NonstopFinder.isReachable(trip, from: nonstopOrigins, table: ReferenceData.nonstopTable, airports: ReferenceData.airports) {
                return false
            }
            guard !searchText.isEmpty else { return true }
            return trip.title.localizedStandardContains(searchText)
                || trip.destinationName.localizedStandardContains(searchText)
                || trip.tags.contains { $0.localizedStandardContains(searchText) }
        }
    }

    private var allTags: [String] {
        Array(Set(trips.flatMap(\.tags))).sorted()
    }

    var body: some View {
        let byID = Dictionary(visibleTrips.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let groups = TripListOrganizer.organize(visibleTrips.map(TripListItem.init), sort: sort, ascending: ascending, today: today)

        list(groups: groups, byID: byID)
            .navigationTitle("Trips")
            .searchable(text: $searchText, prompt: "Title, destination or tag")
            .toolbar { toolbar }
            .sheet(isPresented: $isShowingStats) { TravelStatsView() }
            .sheet(isPresented: $isShowingNonstop) {
                NonstopExplorerView { destination, window in
                    app.newTripPrefill = TripPrefill(
                        destination: destination.airport.city, latitude: destination.airport.latitude,
                        longitude: destination.airport.longitude, timeZoneID: destination.airport.timeZoneID,
                        window: window, departureAirports: destination.origins
                    )
                    // Let the explorer dismiss before presenting New Trip.
                    Task {
                        try? await Task.sleep(for: .milliseconds(400))
                        app.isShowingNewTrip = true
                    }
                }
            }
            .safeAreaInset(edge: .top) {
                if !nonstopOrigins.isEmpty {
                    HStack {
                        Label("Nonstop from \(nonstopOrigins.sorted().joined(separator: ", ")) in each trip's dates", systemImage: "airplane.departure")
                            .font(.caption)
                        Spacer()
                        Button("Clear", systemImage: "xmark.circle.fill") { nonstopOrigins.removeAll() }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.borderless)
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 6)
                    .background(.bar)
                }
            }
            .confirmationDialog("Delete for everyone?", isPresented: Binding(get: { sharedTripToDelete != nil }, set: { if !$0 { sharedTripToDelete = nil } }), titleVisibility: .visible) {
                Button("Delete for Everyone", role: .destructive) {
                    if let trip = sharedTripToDelete { app.delete(trip) }
                    sharedTripToDelete = nil
                }
            } message: {
                Text("This trip is shared. Deleting it removes it from every participant's devices.")
            }
            .overlay {
                if trips.isEmpty {
                    ContentUnavailableView {
                        Label("No trips yet", systemImage: "suitcase")
                    } description: {
                        Text("Start with a destination, a date, or just an idea.")
                    } actions: {
                        Button("Plan your first trip") { app.isShowingNewTrip = true }
                            .buttonStyle(.borderedProminent)
                    }
                } else if visibleTrips.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                }
            }
    }

    @ViewBuilder
    private func list(groups: [TripListGroup], byID: [UUID: Trip]) -> some View {
        @Bindable var app = app
        if usesSelection {
            List(selection: $app.selectedTripID) {
                sections(groups: groups, byID: byID)
            }
        } else {
            List {
                sections(groups: groups, byID: byID)
            }
            .navigationDestination(for: UUID.self) { id in
                TripDestination(tripID: id)
                    .modifier(ZoomDestination(id: id, namespace: zoom))
            }
        }
    }

    @ViewBuilder
    private func sections(groups: [TripListGroup], byID: [UUID: Trip]) -> some View {
        ForEach(groups) { group in
            if let section = group.section {
                if section == .past {
                    Section(isExpanded: $isPastExpanded) {
                        rows(group.items, byID: byID)
                    } header: {
                        Text(title(for: section))
                    }
                } else {
                    Section(title(for: section)) {
                        rows(group.items, byID: byID)
                    }
                }
            } else {
                Section {
                    rows(group.items, byID: byID, showsStatus: true)
                }
            }
        }
    }

    private func rows(_ items: [TripListItem], byID: [UUID: Trip], showsStatus: Bool = false) -> some View {
        ForEach(items) { item in
            if let trip = byID[item.id] {
                NavigationLink(value: trip.id) {
                    TripRow(trip: trip, today: today, zoom: zoom)
                }
                .swipeActions(edge: .leading) {
                    if trip.status != .completed, !app.isReadOnly(trip) {
                        Button("Completed", systemImage: "flag.checkered") { markCompleted(trip) }
                            .tint(.green)
                    }
                }
                .swipeActions(edge: .trailing) {
                    Button("Delete", systemImage: "trash", role: .destructive) { requestDelete(trip) }
                    Button("Duplicate", systemImage: "plus.square.on.square") { duplicate(trip) }
                        .tint(.indigo)
                }
                .contextMenu {
                    if trip.status != .completed, !app.isReadOnly(trip) {
                        Button("Mark Completed", systemImage: "flag.checkered") { markCompleted(trip) }
                    }
                    Button("Duplicate", systemImage: "plus.square.on.square") { duplicate(trip) }
                    Button("Open in New Window", systemImage: "macwindow.badge.plus") {
                        openWindow(value: trip.id)
                    }
                    Divider()
                    Button("Delete", systemImage: "trash", role: .destructive) { requestDelete(trip) }
                }
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu("New", systemImage: "plus") {
                Button("New Trip", systemImage: "suitcase") { app.isShowingNewTrip = true }
                Button("Where Can We Fly Nonstop?", systemImage: "airplane.departure") { isShowingNonstop = true }
            } primaryAction: {
                app.isShowingNewTrip = true
            }
        }
        ToolbarItemGroup(placement: .secondaryAction) {
            Button("Travel Stats", systemImage: "chart.bar") { isShowingStats = true }
            Picker("Sort by", selection: $sortRaw) {
                Text("Trip date").tag(TripSort.tripDate.rawValue)
                Text("Date added").tag(TripSort.dateAdded.rawValue)
                Text("Date modified").tag(TripSort.dateModified.rawValue)
            }
            Toggle("Ascending", isOn: $ascending)
            Menu("Filter", systemImage: "line.3.horizontal.decrease") {
                Picker("Status", selection: $statusFilter) {
                    Text("Any status").tag(TripStatus?.none)
                    ForEach(TripStatus.allCases, id: \.self) { status in
                        Label(status.label, systemImage: status.symbol).tag(TripStatus?.some(status))
                    }
                }
                if !allTags.isEmpty {
                    Picker("Tag", selection: $tagFilter) {
                        Text("Any tag").tag(String?.none)
                        ForEach(allTags, id: \.self) { tag in
                            Text(tag).tag(String?.some(tag))
                        }
                    }
                }
                Menu("Nonstop From", systemImage: "airplane.departure") {
                    ForEach(ReferenceData.nonstopTable.originCodes, id: \.self) { code in
                        Toggle(code, isOn: Binding(
                            get: { nonstopOrigins.contains(code) },
                            set: { isOn in
                                if isOn { nonstopOrigins.insert(code) } else { nonstopOrigins.remove(code) }
                            }
                        ))
                    }
                    if !nonstopOrigins.isEmpty {
                        Divider()
                        Button("Any Airport", systemImage: "xmark") { nonstopOrigins.removeAll() }
                    }
                }
            }
        }
        ToolbarItem(placement: .navigation) {
            Button("Settings", systemImage: "gearshape") { app.isShowingSettings = true }
        }
    }

    private func title(for section: TripListSection) -> LocalizedStringKey {
        switch section {
        case .upcoming: "Upcoming"
        case .ideas: "Ideas"
        case .past: "Past"
        }
    }

    /// Undo toast normally; shared trips confirm first. Participants leave from the trip instead.
    private func requestDelete(_ trip: Trip) {
        if app.isSharedWithMe(trip) {
            app.selectedTripID = trip.id
        } else if app.zoneInfo(for: trip)?.isShared == true {
            sharedTripToDelete = trip
        } else {
            app.delete(trip)
        }
    }

    private func markCompleted(_ trip: Trip) {
        trip.status = .completed
        app.repository.trySave()
    }

    private func duplicate(_ trip: Trip) {
        let copy = app.repository.duplicate(trip)
        app.repository.trySave()
        if usesSelection { app.selectedTripID = copy.id }
    }
}

/// Zoom from the cover thumbnail; Reduce Motion gets the standard push instead (spec §8.7).
private struct ZoomDestination: ViewModifier {
    let id: UUID
    let namespace: Namespace.ID
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        #if os(iOS)
        if reduceMotion {
            content
        } else {
            content.navigationTransition(.zoom(sourceID: id, in: namespace))
        }
        #else
        content
        #endif
    }
}

struct TripRow: View {
    let trip: Trip
    let today: LocalDate
    var zoom: Namespace.ID?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // Accessibility sizes stack instead of truncating (spec §8.7).
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        layout {
            thumbnail
            VStack(alignment: .leading, spacing: 3) {
                Text(trip.title.isEmpty ? String(localized: "Untitled trip") : trip.title)
                    .font(.headline)
                if !trip.destinationName.isEmpty {
                    Text(trip.destinationName)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { details }
                    VStack(alignment: .leading, spacing: 3) { details }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            if !dynamicTypeSize.isAccessibilitySize {
                Spacer(minLength: 0)
                if let kind = trip.primaryTransportKind {
                    Image(systemName: kind.symbol)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(kind.label)
                }
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var thumbnail: some View {
        let cover = CoverThumbnail(data: trip.coverThumbnailData, symbol: trip.primaryTransportKind?.symbol ?? "suitcase")
        #if os(iOS)
        if let zoom {
            cover.matchedTransitionSource(id: trip.id, in: zoom)
        } else {
            cover
        }
        #else
        cover
        #endif
    }

    @ViewBuilder
    private var details: some View {
        if let range = Fmt.dateRange(start: trip.start, end: trip.end) {
            Text(range)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(trip.targetWindow.isEmpty ? String(localized: "Idea") : trip.targetWindow)
        }
        if let countdown = Fmt.countdown(TripCountdown(start: trip.start, end: trip.end, today: today)) {
            Text(countdown).foregroundStyle(.tint)
        }
        TripStatusChip(status: trip.status)
    }
}

#Preview {
    NavigationStack {
        TripListView(usesSelection: false)
    }
    .previewEnvironment()
}

import SwiftData
import SwiftUI
import WeShouldGoDomain
import WeShouldGoSync

enum TripDetailSection: String, CaseIterable, Identifiable {
    case plan, map, bookings, lists
    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .plan: "Plan"
        case .map: "Map"
        case .bookings: "Bookings"
        case .lists: "Lists"
        }
    }
}

/// Which record an editor is open for.
enum EditTarget: Identifiable, Hashable {
    case transport(Transport)
    case lodging(Lodging)
    case place(Place)
    case item(ItineraryItem)

    var id: UUID {
        switch self {
        case .transport(let model): model.id
        case .lodging(let model): model.id
        case .place(let model): model.id
        case .item(let model): model.id
        }
    }
}

/// Shared state for a trip's detail screens.
@MainActor
@Observable
final class TripDetailModel {
    enum PlanLayout { case list, calendar }

    var section: TripDetailSection = .plan
    var planLayout: PlanLayout?
    var peopleFilter: PeopleFilter = .everyone
    var editTarget: EditTarget?
    var isEditingTrip = false
    var splitItem: ItineraryItem?
}

struct TripDetailView: View {
    @Bindable var trip: Trip

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Query(sort: [SortDescriptor(\Traveler.sortOrder), SortDescriptor(\Traveler.createdAt)]) private var allTravelers: [Traveler]
    @AppStorage(DeviceSettingsKey.meTravelerID) private var meStorage = ""
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var model = TripDetailModel()
    @State private var isConfirmingSharedDelete = false
    @State private var isConfirmingLeave = false
    @State private var isAskingWhichTraveler = false

    private var tripTravelers: [Traveler] {
        let ids = Set(trip.travelerIDs)
        return allTravelers.filter { ids.contains($0.id) }
    }

    var body: some View {
        Group {
            switch model.section {
            case .plan:
                // Week grid is the default on wide screens (spec §6.23).
                if (model.planLayout ?? (sizeClass == .compact ? .list : .calendar)) == .calendar {
                    PlanCalendarView(trip: trip, travelers: tripTravelers, model: model)
                } else {
                    PlanView(trip: trip, travelers: tripTravelers, model: model)
                }
            case .map:
                TripMapView(trip: trip, travelers: tripTravelers, model: model)
            case .bookings:
                BookingsView(trip: trip, travelers: tripTravelers, model: model)
            case .lists:
                ListsView(trip: trip, travelers: tripTravelers, model: model)
            }
        }
        // Section switcher sits under the navigation bar so it never fights the toolbar for space.
        .safeAreaBar(edge: .top) {
            Picker("Section", selection: $model.section) {
                ForEach(TripDetailSection.allCases) { section in
                    Text(section.title).tag(section)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal)
            .padding(.bottom, 6)
            .frame(maxWidth: 560)
        }
        .navigationTitle(trip.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar { toolbar }
        .inspector(isPresented: Binding(get: { model.editTarget != nil }, set: { if !$0 { model.editTarget = nil } })) {
            if let target = model.editTarget {
                EntryEditor(target: target, trip: trip, travelers: tripTravelers) {
                    model.editTarget = nil
                }
                .disabled(isReadOnly)
                .inspectorColumnWidth(min: 320, ideal: 380)
                .id(target.id)
            }
        }
        .environment(\.isTripReadOnly, isReadOnly)
        .confirmationDialog("Delete “\(trip.title)” for everyone?", isPresented: $isConfirmingSharedDelete, titleVisibility: .visible) {
            Button("Delete for Everyone", role: .destructive) {
                app.delete(trip)
                dismiss()
            }
        } message: {
            Text("This trip is shared. Deleting it removes it from every participant's devices.")
        }
        .confirmationDialog("Leave “\(trip.title)”?", isPresented: $isConfirmingLeave, titleVisibility: .visible) {
            Button("Leave Trip", role: .destructive) {
                Task {
                    await app.cloudSync?.leave(zoneName: SyncZone.trip(trip.id).zoneName)
                    dismiss()
                }
            }
        } message: {
            Text("It disappears from your devices. The owner and other participants keep it.")
        }
        .sheet(isPresented: $isAskingWhichTraveler) {
            if let user = app.cloudSync?.currentUserRecordName {
                WhichTravelerSheet(trip: trip, travelers: tripTravelers, userRecordName: user)
            }
        }
        .task {
            await app.cloudSync?.refreshShare(zoneName: SyncZone.trip(trip.id).zoneName)
            // Shared with me and not yet mapped: ask once who I am in this trip.
            if app.isSharedWithMe(trip), let user = app.cloudSync?.currentUserRecordName,
               trip.participantTravelerMap[user] == nil, !tripTravelers.isEmpty, !isReadOnly {
                isAskingWhichTraveler = true
            }
        }
        .sheet(isPresented: $model.isEditingTrip) {
            TripEditorSheet(trip: trip)
        }
        .sheet(item: $model.splitItem) { item in
            SplitGroupSheet(item: item, travelers: tripTravelers)
        }
        .onChange(of: model.editTarget) { old, new in
            // Persist whenever an editor closes.
            if old != nil, new == nil { app.repository.trySave() }
        }
    }

    private var isReadOnly: Bool { app.isReadOnly(trip) }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if !isReadOnly {
            ToolbarItem(placement: .primaryAction) {
                AddMenu(trip: trip, section: model.section) { target in
                    model.editTarget = target
                }
            }
        }
        if model.section == .plan {
            ToolbarItem {
                let isCalendar = (model.planLayout ?? (sizeClass == .compact ? .list : .calendar)) == .calendar
                Button(isCalendar ? "List" : "Calendar", systemImage: isCalendar ? "list.bullet" : "calendar") {
                    model.planLayout = isCalendar ? .list : .calendar
                }
            }
        }
        if model.section == .plan || model.section == .map {
            ToolbarItem {
                PeopleFilterMenu(filter: $model.peopleFilter, travelers: tripTravelers, meID: app.me(in: trip) ?? UUID(storage: meStorage))
            }
        }
        ToolbarItem(placement: .secondaryAction) {
            Menu("More", systemImage: "ellipsis") {
                ShareTripButton(trip: trip)
                if app.isSharedWithMe(trip) {
                    if app.cloudSync?.currentUserRecordName != nil, !isReadOnly {
                        Button("Which Traveler Am I?", systemImage: "person.crop.circle.badge.questionmark") { isAskingWhichTraveler = true }
                    }
                    Button("Leave Trip", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { isConfirmingLeave = true }
                }
                if !isReadOnly {
                    Button("Edit Trip", systemImage: "pencil") { model.isEditingTrip = true }
                }
                TripExportMenu(trip: trip, travelers: tripTravelers)
                Button("Duplicate", systemImage: "plus.square.on.square") {
                    let copy = app.repository.duplicate(trip)
                    app.repository.trySave()
                    app.openTrip(copy.id)
                }
                if trip.status != .completed, !isReadOnly {
                    Button("Mark Completed", systemImage: "flag.checkered") {
                        trip.status = .completed
                        app.repository.trySave()
                    }
                }
                // Delete is owner-only; shared trips confirm because it reaches other people (spec §5.1).
                if !app.isSharedWithMe(trip) {
                    Divider()
                    Button("Delete Trip", systemImage: "trash", role: .destructive) {
                        if app.zoneInfo(for: trip)?.isShared == true {
                            isConfirmingSharedDelete = true
                        } else {
                            app.delete(trip)
                            dismiss()
                        }
                    }
                }
            }
        }
    }
}

/// "Add" — one obvious primary action per screen (spec §8.2), contents depend on the section.
struct AddMenu: View {
    let trip: Trip
    let section: TripDetailSection
    let onCreated: (EditTarget) -> Void

    @Environment(AppModel.self) private var app

    var body: some View {
        Menu("Add", systemImage: "plus") {
            switch section {
            case .plan, .map:
                Button("Activity", systemImage: "star") { addItem() }
                Button("Stop", systemImage: "mappin") { addPlace(.planned) }
                Button("Saved option", systemImage: "mappin.circle") { addPlace(.option) }
                Divider()
                legButtons
                Button("Stay", systemImage: "bed.double.fill") { addLodging() }
            case .bookings, .lists:
                legButtons
                Button("Stay", systemImage: "bed.double.fill") { addLodging() }
            }
        }
    }

    @ViewBuilder
    private var legButtons: some View {
        ForEach(TransportKind.allCases, id: \.self) { kind in
            Button(kind.label, systemImage: kind.symbol) {
                let leg = app.repository.addTransport(kind, to: trip)
                onCreated(.transport(leg))
            }
        }
    }

    private func addItem() {
        let item = app.repository.addItineraryItem(to: trip, dayIndex: defaultDay, title: String(localized: "New activity"))
        onCreated(.item(item))
    }

    private func addPlace(_ status: PlaceStatus) {
        let place = app.repository.addPlace(to: trip, status: status)
        if status == .planned { place.dayIndex = defaultDay }
        onCreated(.place(place))
    }

    private func addLodging() {
        onCreated(.lodging(app.repository.addLodging(to: trip)))
    }

    /// Today during a trip, otherwise day 1.
    private var defaultDay: Int {
        guard let start = trip.start, trip.isInProgress(today: .today()) else { return 0 }
        return start.days(until: .today())
    }
}

struct PeopleFilterMenu: View {
    @Binding var filter: PeopleFilter
    let travelers: [Traveler]
    let meID: UUID?

    var body: some View {
        Menu {
            Picker("Show plan for", selection: $filter) {
                Label("Everyone", systemImage: "person.3").tag(PeopleFilter.everyone)
                if let meID, travelers.contains(where: { $0.id == meID }) {
                    Label("Me", systemImage: "person.crop.circle").tag(PeopleFilter.traveler(meID))
                }
                ForEach(travelers) { traveler in
                    Text(traveler.name).tag(PeopleFilter.traveler(traveler.id))
                }
            }
        } label: {
            Label("People", systemImage: filter == .everyone ? "person.2" : "person.fill")
        }
        .accessibilityLabel("Show plan for")
    }
}

#Preview {
    let app = SampleData.previewApp
    NavigationStack {
        if let trip = try? app.context.fetch(FetchDescriptor<Trip>()).first(where: { $0.title.hasPrefix("Maui") }) {
            TripDetailView(trip: trip)
        }
    }
    .previewEnvironment(app)
}

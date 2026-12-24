import CoreLocation
import Foundation
import Observation
import SwiftData
import WeShouldGoDomain
import WeShouldGoReference
import WeShouldGoSync

/// App-wide state: the store, the repository (the only write path) and cross-screen UI state.
@MainActor
@Observable
final class AppModel {
    let container: ModelContainer
    let repository: Repository
    let sync: any SyncService

    /// Tabs and Settings live on AppRouter (shared with Travelr's Finder,
    /// intents and links); these forward so the trip screens keep working.
    var selectedTab: AppTab {
        get { AppRouter.shared.selectedTab }
        set { AppRouter.shared.selectedTab = newValue }
    }
    var selectedTripID: UUID?
    var isShowingSettings: Bool {
        get { AppRouter.shared.showSettings }
        set { AppRouter.shared.showSettings = newValue }
    }
    var isShowingNewTrip = false

    /// Shows a trip from anywhere (a new trip, a widget, a notification),
    /// closing whatever sheet is in the way.
    func openTrip(_ id: UUID) {
        AppRouter.shared.showQuickAdd = false
        AppRouter.shared.showSettings = false
        selectedTab = .trips
        selectedTripID = id
    }

    /// Handed to the next New Trip sheet (e.g. from the nonstop explorer).
    var newTripPrefill: TripPrefill?
    /// Trips hidden while their Undo toast is showing (spec §5.1: undo instead of confirm).
    private(set) var pendingDeletion: PendingDeletion?
    @ObservationIgnored private var deletionTask: Task<Void, Never>?

    struct PendingDeletion: Equatable {
        var tripIDs: Set<UUID>
        var message: String
    }

    @ObservationIgnored private(set) var driveTimes: DriveTimeCoordinator!
    @ObservationIgnored private(set) var reminders: ReminderCoordinator!
    @ObservationIgnored private(set) var widgets: WidgetSnapshotWriter!
    let calendarOverlay = CalendarOverlay()

    /// Foreground: pull in widget check-offs, refresh the snapshot, start any due drive Live Activity.
    func didBecomeActive() {
        widgets.applyWidgetCheckoffs()
        widgets.write()
        reminders.scheduleReplan()
        #if os(iOS)
        Task { await DriveLiveActivity.endFinished() }
        DriveLiveActivity.autoStartIfDue(trips: (try? context.fetch(FetchDescriptor<Trip>())) ?? [])
        #endif
    }

    /// The trip happening today with its next entry, for the "Up next" bottom accessory.
    func upNext(now: Date = .now) -> (trip: Trip, entry: TimelineEntry)? {
        let trips = (try? context.fetch(FetchDescriptor<Trip>())) ?? []
        for trip in trips where trip.isInProgress(today: .today(in: trip.timeZone)) && !isPendingDeletion(trip.id) {
            let me = UUID(storage: UserDefaults.standard.string(forKey: DeviceSettingsKey.meTravelerID) ?? "")
            if let entry = TimelineBuilder.nextUp(in: trip.allTimelineEntries(), after: now, filter: me.map(PeopleFilter.traveler) ?? .everyone) {
                return (trip, entry)
            }
        }
        return nil
    }

    /// The running app (share-acceptance callbacks arrive outside SwiftUI).
    static weak var current: AppModel?

    /// Production iCloud sync, when enabled (nil in previews and tests).
    var cloudSync: CloudSyncService? { sync as? CloudSyncService }

    init(container: ModelContainer, usesCloudSync: Bool = false) {
        self.container = container
        let repository = Repository(context: container.mainContext)
        self.repository = repository
        self.sync = usesCloudSync
            ? CloudSyncService(containerIdentifier: CloudConfig.containerID, repository: repository)
            : LocalOnlySyncService()
        driveTimes = DriveTimeCoordinator(app: self)
        reminders = ReminderCoordinator(app: self)
        widgets = WidgetSnapshotWriter(app: self)
        syncObserver = SyncObserver(sync: sync)
        repository.addObserver(driveTimes)
        repository.addObserver(reminders)
        repository.addObserver(widgets)
        repository.addObserver(syncObserver)
        sync.start()
        if usesCloudSync { Self.current = self }
    }

    @ObservationIgnored private var syncObserver: SyncObserver!

    /// "Me" for a trip: the share-participant mapping first, then this device's setting (spec §6.22).
    func me(in trip: Trip) -> UUID? {
        if let user = cloudSync?.currentUserRecordName, let mapped = trip.participantTravelerMap[user] { return mapped }
        return UUID(storage: UserDefaults.standard.string(forKey: DeviceSettingsKey.meTravelerID) ?? "")
    }

    func zoneInfo(for trip: Trip) -> ZoneInfo? { cloudSync?.zoneInfo(for: trip) }

    func isReadOnly(_ trip: Trip) -> Bool { zoneInfo(for: trip)?.permission == .readOnly }

    func isSharedWithMe(_ trip: Trip) -> Bool { zoneInfo(for: trip).map { !$0.isOwnedByMe } ?? false }

    var context: ModelContext { container.mainContext }

    // MARK: Delete with undo
    // (Shared trips confirm first in the UI, because deleting removes them for everyone.)

    func isPendingDeletion(_ id: UUID) -> Bool {
        pendingDeletion?.tripIDs.contains(id) ?? false
    }

    func delete(_ trip: Trip) {
        commitPendingDeletion()
        if selectedTripID == trip.id { selectedTripID = nil }
        pendingDeletion = PendingDeletion(tripIDs: [trip.id], message: "Deleted “\(trip.title)”")
        deletionTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.commitPendingDeletion()
        }
    }

    func undoDeletion() {
        deletionTask?.cancel()
        pendingDeletion = nil
    }

    func commitPendingDeletion() {
        deletionTask?.cancel()
        guard let pending = pendingDeletion else { return }
        pendingDeletion = nil
        let ids = Array(pending.tripIDs)
        let descriptor = FetchDescriptor<Trip>(predicate: #Predicate { ids.contains($0.id) })
        for trip in (try? context.fetch(descriptor)) ?? [] {
            repository.delete(trip)
        }
        repository.trySave()
    }

    // MARK: Lookups

    func trip(id: UUID) -> Trip? {
        var descriptor = FetchDescriptor<Trip>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    func travelers() -> [Traveler] {
        repository.travelers()
    }

    // MARK: Home

    /// Places a typed home address on the map, so drives and the Finder's distance check work
    /// even when it wasn't picked from Maps.
    func locateHomeIfNeeded() {
        let home = repository.householdSettings()
        let address = home.homeAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard home.homeLatitude == nil, !address.isEmpty else { return }
        Task {
            guard let place = await PlaceLookup.locate(address),
                  home.homeLatitude == nil, home.homeAddress.trimmingCharacters(in: .whitespacesAndNewlines) == address else { return }
            home.homeLatitude = place.coordinate.latitude
            home.homeLongitude = place.coordinate.longitude
            repository.trySave()
        }
    }

    // MARK: Seeding

    private static let seededTemplatesKey = "device.seededTemplateIDs"

    /// Adds each built-in packing template once. Never overwrites edits, and never brings back one
    /// that was deleted. Every device gives a template the same ID, so sync doesn't double them.
    func seedReferenceDataIfNeeded() {
        guard let pack = try? ReferencePack.packingTemplates() else { return }
        let existing = (try? context.fetch(FetchDescriptor<PackingTemplate>())) ?? []
        let seeded = Set(UserDefaults.standard.stringArray(forKey: Self.seededTemplatesKey) ?? [])
        let existingIDs = Set(existing.compactMap(\.builtInID)).union(seeded)
        for (index, template) in pack.templates.enumerated() where !existingIDs.contains(template.id) {
            let items = template.items.map {
                TemplateItem(name: $0.name, category: $0.category, quantity: $0.quantity, scale: PackingScale(rawValue: $0.scale) ?? .fixed)
            }
            let model = PackingTemplate(name: template.name, symbolName: template.symbol, items: items, builtInID: template.id)
            model.id = StableID.uuid("template:\(template.id)")
            model.modifiedAt = StableID.seededAt
            model.sortOrder = index
            context.insert(model)
        }
        UserDefaults.standard.set(existingIDs.union(pack.templates.map(\.id)).sorted(), forKey: Self.seededTemplatesKey)
        repository.trySave()
    }

    // MARK: Store

    static func makeContainer() -> ModelContainer {
        // Same file name as in We Should Go, so the store layout matches its docs.
        let url = URL.applicationSupportDirectory.appending(path: "WeShouldGo.store")
        do {
            try FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
            let container = try WeShouldGoSchema.makeContainer(url: url)
            // The Travel IDs store exists now; make sure it has complete file protection.
            WeShouldGoSchema.protect(url.deletingLastPathComponent().appending(path: "TravelIDs.store"))
            return container
        } catch {
            fatalError("Could not open the trip store: \(error)")
        }
    }
}

/// Forwards repository saves to the sync layer.
@MainActor
private final class SyncObserver: RepositoryObserver {
    let sync: any SyncService
    init(sync: any SyncService) { self.sync = sync }
    func repositoryDidSave(_ summary: SaveSummary) { sync.recordsChanged(summary) }
}

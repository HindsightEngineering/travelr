import Foundation
import SwiftData

/// Notified after every save so the app can re-plan reminders, refresh widgets and sync.
@MainActor
public protocol RepositoryObserver: AnyObject {
    func repositoryDidSave(_ summary: SaveSummary)
}

public struct SaveSummary: Sendable {
    public var changedTripIDs: Set<UUID>
    public var deletedTripIDs: Set<UUID>
    public var householdChanged: Bool
    /// False when the change came from sync (no local timestamp bump).
    public var isLocalEdit: Bool
    /// Exactly which records were saved or deleted, for the sync layer.
    public var recordChanges: [RecordChange] = []
}

/// All writes go through here (spec §2): the single place that bumps `modifiedAt`,
/// keeps denormalized fields current and notifies observers.
@MainActor
public final class Repository {
    public let context: ModelContext
    private var observers: [ObjectIdentifier: WeakObserver] = [:]

    public init(context: ModelContext) {
        self.context = context
    }

    public func addObserver(_ observer: any RepositoryObserver) {
        observers[ObjectIdentifier(observer)] = WeakObserver(value: observer)
    }

    // MARK: Save

    /// Saves pending changes. Local edits bump `modifiedAt` on each changed record and its trip.
    /// Sync passes `isLocalEdit: false` so server timestamps are kept.
    @discardableResult
    public func save(isLocalEdit: Bool = true) throws -> SaveSummary {
        let now = Date.now
        var changedTrips: [UUID: Trip] = [:]
        var deletedTripIDs = Set<UUID>()
        var householdChanged = false

        for model in context.insertedModelsArray + context.changedModelsArray {
            if let trip = model as? Trip {
                if isLocalEdit { trip.modifiedAt = now }
                changedTrips[trip.id] = trip
            } else if let child = model as? any TripChild {
                if isLocalEdit { child.modifiedAt = now }
                if let trip = child.parentTrip {
                    if isLocalEdit { trip.modifiedAt = now }
                    changedTrips[trip.id] = trip
                }
            } else {
                householdChanged = true
            }
        }
        if isLocalEdit {
            // New household records keep the timestamp they were created with (seeds are "old").
            for case let record as any HouseholdRecord in context.changedModelsArray { record.modifiedAt = now }
        }
        for model in context.deletedModelsArray {
            if let trip = model as? Trip {
                deletedTripIDs.insert(trip.id)
            } else if let child = model as? any TripChild, let trip = child.parentTrip, !trip.isDeleted {
                if isLocalEdit { trip.modifiedAt = now }
                changedTrips[trip.id] = trip
            } else {
                householdChanged = true
            }
        }
        for trip in changedTrips.values where !trip.isDeleted {
            refreshDenormalizedFields(trip)
        }

        // Capture record identities (and zones of deleted records) before the save detaches them.
        var recordChanges: [RecordChange] = []
        for model in context.insertedModelsArray + context.changedModelsArray {
            guard let record = model as? any SyncIdentifiable, let zone = record.syncZone else { continue }
            recordChanges.append(RecordChange(recordType: type(of: record).syncRecordType, id: record.id, zone: zone, isDeletion: false))
        }
        // Deleting a list takes its items with it, and those deletes have to sync too.
        let deleted: [any PersistentModel] = context.deletedModelsArray
            + context.deletedModelsArray.compactMap { $0 as? PackingList }.flatMap(\.items)
        var deletedIDs = Set<UUID>()
        for model in deleted {
            guard let record = model as? any SyncIdentifiable, let zone = record.syncZone,
                  deletedIDs.insert(record.id).inserted else { continue }
            recordChanges.append(RecordChange(recordType: type(of: record).syncRecordType, id: record.id, zone: zone, isDeletion: true))
        }
        // Parents touched by a child edit (modifiedAt bump) must be sent too.
        for trip in changedTrips.values where !trip.isDeleted && !recordChanges.contains(where: { $0.id == trip.id }) {
            recordChanges.append(RecordChange(recordType: Trip.syncRecordType, id: trip.id, zone: .trip(trip.id), isDeletion: false))
        }

        try context.save()

        let summary = SaveSummary(
            changedTripIDs: Set(changedTrips.keys).subtracting(deletedTripIDs),
            deletedTripIDs: deletedTripIDs,
            householdChanged: householdChanged,
            isLocalEdit: isLocalEdit,
            recordChanges: recordChanges
        )
        observers = observers.filter { $0.value.value != nil }
        for observer in observers.values {
            observer.value?.repositoryDidSave(summary)
        }
        return summary
    }

    /// Saves and swallows the error into a log line; for UI actions that can't surface errors inline.
    public func trySave() {
        do {
            try save()
        } catch {
            print("Repository save failed: \(error)")
        }
    }

    private func refreshDenormalizedFields(_ trip: Trip) {
        let kinds = Set(trip.transports.map(\.kind))
        let primary: TransportKind? = kinds.contains(.flight) ? .flight
            : kinds.contains(.drive) ? .drive
            : trip.orderedTransports.first?.kind
        if trip.primaryTransportKindRaw != primary?.rawValue {
            trip.primaryTransportKindRaw = primary?.rawValue
        }
    }

    // MARK: Trips

    @discardableResult
    public func newTrip(title: String, destination: String = "", travelers: [Traveler] = []) -> Trip {
        let trip = Trip(title: title, destinationName: destination)
        trip.travelerIDs = travelers.map(\.id)
        context.insert(trip)
        return trip
    }

    /// Copies structure (stops, itinerary skeleton, packing lists, legs and stays) without dates or
    /// confirmation codes — handy for annual trips (spec §6.10).
    @discardableResult
    public func duplicate(_ source: Trip) -> Trip {
        let copy = Trip(title: "\(source.title) (copy)", destinationName: source.destinationName, status: .idea)
        copy.source = .duplicate
        copy.destinationLatitude = source.destinationLatitude
        copy.destinationLongitude = source.destinationLongitude
        copy.coverImageData = source.coverImageData
        copy.coverThumbnailData = source.coverThumbnailData
        copy.timeZoneID = source.timeZoneID
        copy.travelerIDs = source.travelerIDs
        copy.tags = source.tags
        copy.showNapBlocks = source.showNapBlocks
        context.insert(copy)

        for leg in source.orderedTransports {
            let newLeg = Transport(kind: leg.kind, order: leg.order)
            newLeg.departPlace = leg.departPlace
            newLeg.arrivePlace = leg.arrivePlace
            newLeg.departTimeZoneID = leg.departTimeZoneID
            newLeg.arriveTimeZoneID = leg.arriveTimeZoneID
            newLeg.airline = leg.airline
            newLeg.departAirport = leg.departAirport
            newLeg.arriveAirport = leg.arriveAirport
            newLeg.computedDurationSeconds = leg.computedDurationSeconds
            newLeg.computedDistanceMeters = leg.computedDistanceMeters
            newLeg.computedAt = leg.computedAt
            newLeg.manualDurationSeconds = leg.manualDurationSeconds
            newLeg.routeNotes = leg.routeNotes
            newLeg.notes = leg.notes
            newLeg.connections = leg.connections
            newLeg.assigneeIDs = leg.assigneeIDs
            newLeg.responsibleID = leg.responsibleID
            newLeg.trip = copy
        }
        for stay in source.lodgings {
            let newStay = Lodging(name: stay.name, kind: stay.kind)
            newStay.address = stay.address
            newStay.latitude = stay.latitude
            newStay.longitude = stay.longitude
            newStay.timeZoneID = stay.timeZoneID
            newStay.urlString = stay.urlString
            newStay.phone = stay.phone
            newStay.hostContact = stay.hostContact
            newStay.amenities = stay.amenities
            newStay.rooms = stay.rooms
            newStay.notes = stay.notes
            newStay.assigneeIDs = stay.assigneeIDs
            newStay.responsibleID = stay.responsibleID
            newStay.trip = copy
        }
        for place in source.places where place.status != .skipped {
            let newPlace = Place(name: place.name, category: place.category, status: place.status == .visited ? .planned : place.status)
            newPlace.address = place.address
            newPlace.latitude = place.latitude
            newPlace.longitude = place.longitude
            newPlace.urlString = place.urlString
            newPlace.phone = place.phone
            newPlace.notes = place.notes
            newPlace.mapItemIdentifier = place.mapItemIdentifier
            newPlace.foundVia = place.foundVia
            newPlace.isKidFriendly = place.isKidFriendly
            newPlace.ageRange = place.ageRange
            newPlace.dayIndex = place.dayIndex
            newPlace.startMinutes = place.startMinutes
            newPlace.endMinutes = place.endMinutes
            newPlace.timeZoneID = place.timeZoneID
            newPlace.orderInDay = place.orderInDay
            newPlace.isMustDo = place.isMustDo
            newPlace.assigneeIDs = place.assigneeIDs
            newPlace.responsibleID = place.responsibleID
            newPlace.trip = copy
        }
        for item in source.itineraryItems {
            let newItem = ItineraryItem(title: item.title, dayIndex: item.dayIndex, startMinutes: item.startMinutes, endMinutes: item.endMinutes)
            newItem.notes = item.notes
            newItem.timeZoneID = item.timeZoneID
            newItem.orderInDay = item.orderInDay
            newItem.assigneeIDs = item.assigneeIDs
            newItem.responsibleID = item.responsibleID
            newItem.splitGroupID = item.splitGroupID
            newItem.trip = copy
        }
        for list in source.packingLists {
            let newList = PackingList(name: list.name, travelerID: list.travelerID)
            newList.sourceTemplateID = list.sourceTemplateID
            newList.trip = copy
            for item in list.sortedItems {
                let newItem = PackingItem(name: item.name, category: item.category, quantity: item.quantity)
                newItem.sortOrder = item.sortOrder
                newItem.responsibleID = item.responsibleID
                newItem.list = newList
            }
        }
        return copy
    }

    public func delete(_ trip: Trip) {
        context.delete(trip)
    }

    // MARK: Children

    @discardableResult
    public func addTransport(_ kind: TransportKind, to trip: Trip) -> Transport {
        let leg = Transport(kind: kind, order: (trip.transports.map(\.order).max() ?? -1) + 1)
        if let previous = trip.orderedTransports.last {
            // Next leg starts where the last one ended.
            leg.departPlace = previous.arrivePlace
            leg.departTimeZoneID = previous.arriveTimeZoneID
            leg.arriveTimeZoneID = previous.arriveTimeZoneID
            if kind == .flight { leg.departAirport = previous.arriveAirport }
        } else {
            leg.arriveTimeZoneID = trip.timeZoneID
        }
        context.insert(leg)
        leg.trip = trip
        return leg
    }

    @discardableResult
    public func addLodging(to trip: Trip) -> Lodging {
        let stay = Lodging(name: "")
        stay.timeZoneID = trip.timeZoneID
        if let start = trip.start {
            stay.checkIn = start.date(atMinutes: 15 * 60, in: trip.timeZone)
        }
        if let end = trip.end {
            stay.checkOut = end.date(atMinutes: 11 * 60, in: trip.timeZone)
        }
        context.insert(stay)
        stay.trip = trip
        return stay
    }

    @discardableResult
    public func addPlace(to trip: Trip, name: String = "", status: PlaceStatus = .planned) -> Place {
        let place = Place(name: name, status: status)
        context.insert(place)
        place.trip = trip
        return place
    }

    @discardableResult
    public func addItineraryItem(to trip: Trip, dayIndex: Int, title: String = "") -> ItineraryItem {
        let sameDay = trip.itineraryItems.filter { $0.dayIndex == dayIndex }
        let item = ItineraryItem(title: title, dayIndex: dayIndex)
        item.orderInDay = (sameDay.map(\.orderInDay).max() ?? -1) + 1
        context.insert(item)
        item.trip = trip
        return item
    }

    /// Option → planned stop: it joins the itinerary (and, from Phase 3, drive times recompute).
    public func makeStop(_ place: Place, dayIndex: Int? = nil) {
        place.status = .planned
        if let dayIndex { place.dayIndex = dayIndex }
        // Options found along a drive land on the drive's day at their ETA.
        if place.dayIndex == nil, let trip = place.trip, let start = trip.start,
           let leg = trip.transports.first(where: { $0.id == place.anchorTransportID }), let eta = place.etaAtPlace ?? leg.departAt {
            let zone = leg.departTimeZone
            place.dayIndex = max(0, start.days(until: LocalDate(eta, in: zone)))
            if place.etaAtPlace != nil {
                let parts = Calendar.gregorian(in: zone).dateComponents([.hour, .minute], from: eta)
                place.startMinutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
                place.timeZoneID = leg.departTimeZoneID
            }
        }
        if place.dayIndex == nil { place.dayIndex = 0 }
    }

    /// "Split group": the original keeps the first group; each other group gets a parallel copy.
    @discardableResult
    public func split(_ item: ItineraryItem, into groups: [[UUID]]) -> [ItineraryItem] {
        guard let trip = item.trip, let first = groups.first else { return [item] }
        let groupID = item.splitGroupID ?? UUID()
        item.splitGroupID = groupID
        item.assigneeIDs = first
        var result = [item]
        for group in groups.dropFirst() {
            let copy = ItineraryItem(title: item.title, dayIndex: item.dayIndex, startMinutes: item.startMinutes, endMinutes: item.endMinutes)
            copy.timeZoneID = item.timeZoneID
            copy.orderInDay = item.orderInDay
            copy.assigneeIDs = group
            copy.splitGroupID = groupID
            context.insert(copy)
            copy.trip = trip
            result.append(copy)
        }
        return result
    }

    /// Reorders untimed itinerary items and planned places within one day.
    public func reorder(_ sourceIDs: [UUID], in trip: Trip) {
        for (index, id) in sourceIDs.enumerated() {
            if let item = trip.itineraryItems.first(where: { $0.id == id }) {
                item.orderInDay = index
            } else if let place = trip.places.first(where: { $0.id == id }) {
                place.orderInDay = index
            }
        }
    }

    /// Copies a template into a new list (no live link), scaling quantities by trip length.
    @discardableResult
    public func addPackingList(to trip: Trip, from template: PackingTemplate, travelerID: UUID? = nil, name: String? = nil) -> PackingList {
        let list = PackingList(name: name ?? template.name, travelerID: travelerID)
        list.sourceTemplateID = template.builtInID ?? template.id.uuidString
        context.insert(list)
        list.trip = trip
        let days = trip.dayCount ?? 1
        let nights = trip.nights ?? 1
        for (index, templateItem) in template.items.enumerated() {
            let item = PackingItem(
                name: templateItem.name, category: templateItem.category,
                quantity: templateItem.quantity(days: days, nights: nights)
            )
            item.sortOrder = index
            context.insert(item)
            item.list = list
        }
        return list
    }

    // MARK: Household

    public func householdSettings() -> HouseholdSettings {
        // Oldest first, so every screen agrees until duplicates are merged.
        let descriptor = FetchDescriptor<HouseholdSettings>(sortBy: [SortDescriptor(\.createdAt)])
        if let existing = try? context.fetch(descriptor).first {
            return existing
        }
        let settings = HouseholdSettings()
        settings.id = StableID.uuid("household-settings")
        settings.modifiedAt = StableID.seededAt
        context.insert(settings)
        return settings
    }

    public func travelers() -> [Traveler] {
        let descriptor = FetchDescriptor<Traveler>(sortBy: [SortDescriptor(\.sortOrder), SortDescriptor(\.createdAt)])
        return (try? context.fetch(descriptor)) ?? []
    }

    /// Merges household records two devices created separately before their first sync: one settings
    /// record, one copy of each built-in template. Returns true if anything was merged.
    @discardableResult
    public func mergeDuplicateHouseholdRecords() -> Bool {
        var merged = false
        let settings = ((try? context.fetch(FetchDescriptor<HouseholdSettings>())) ?? [])
            .sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
        if let keep = settings.first, settings.count > 1 {
            // Most recently edited values win; blanks never overwrite anything.
            for other in settings.dropFirst().sorted(by: { $0.modifiedAt < $1.modifiedAt }) {
                let newer = other.modifiedAt > keep.modifiedAt
                if !other.homeAddress.isEmpty, newer || keep.homeAddress.isEmpty {
                    keep.homeAddress = other.homeAddress
                    keep.homeLatitude = other.homeLatitude
                    keep.homeLongitude = other.homeLongitude
                }
                if !other.homeAirports.isEmpty, newer || keep.homeAirports.isEmpty { keep.homeAirports = other.homeAirports }
                if !other.emergencyContactName.isEmpty, newer || keep.emergencyContactName.isEmpty { keep.emergencyContactName = other.emergencyContactName }
                if !other.emergencyContactPhone.isEmpty, newer || keep.emergencyContactPhone.isEmpty { keep.emergencyContactPhone = other.emergencyContactPhone }
                keep.hasCompletedOnboarding = keep.hasCompletedOnboarding || other.hasCompletedOnboarding
                context.delete(other)
                merged = true
            }
        }
        let templates = ((try? context.fetch(FetchDescriptor<PackingTemplate>())) ?? []).filter { $0.builtInID != nil }
        for copies in Dictionary(grouping: templates, by: \.builtInID).values where copies.count > 1 {
            let ordered = copies.sorted { ($0.modifiedAt, $0.id.uuidString) > ($1.modifiedAt, $1.id.uuidString) }
            for extra in ordered.dropFirst() {
                context.delete(extra)
                merged = true
            }
        }
        return merged
    }

    /// Removes a person everywhere: their Travel IDs, their place on trips, and their assignments.
    /// An entry assigned only to them keeps that assignment rather than silently becoming "Everyone".
    public func deleteTraveler(_ traveler: Traveler) {
        let id = traveler.id
        func without(_ ids: [UUID]) -> [UUID]? {
            let rest = ids.filter { $0 != id }
            return rest.count != ids.count && !rest.isEmpty ? rest : nil
        }
        for trip in (try? context.fetch(FetchDescriptor<Trip>())) ?? [] where trip.travelerIDs.contains(id) {
            trip.travelerIDs.removeAll { $0 == id }
            for leg in trip.transports {
                if let rest = without(leg.assigneeIDs) { leg.assigneeIDs = rest }
                if leg.lapInfantTravelerIDs.contains(id) { leg.lapInfantTravelerIDs.removeAll { $0 == id } }
                if leg.carSeatOnboardTravelerIDs.contains(id) { leg.carSeatOnboardTravelerIDs.removeAll { $0 == id } }
                if leg.responsibleID == id { leg.responsibleID = nil }
            }
            for stay in trip.lodgings {
                if let rest = without(stay.assigneeIDs) { stay.assigneeIDs = rest }
                if stay.responsibleID == id { stay.responsibleID = nil }
            }
            for place in trip.places {
                if let rest = without(place.assigneeIDs) { place.assigneeIDs = rest }
                if place.responsibleID == id { place.responsibleID = nil }
            }
            for item in trip.itineraryItems {
                if let rest = without(item.assigneeIDs) { item.assigneeIDs = rest }
                if item.responsibleID == id { item.responsibleID = nil }
            }
            for item in trip.packingLists.flatMap(\.items) where item.responsibleID == id { item.responsibleID = nil }
        }
        for record in (try? context.fetch(FetchDescriptor<TrustedTravelerProgram>())) ?? [] where record.travelerID == id { context.delete(record) }
        for record in (try? context.fetch(FetchDescriptor<LoyaltyAccount>())) ?? [] where record.travelerID == id { context.delete(record) }
        for record in (try? context.fetch(FetchDescriptor<PassportInfo>())) ?? [] where record.travelerID == id { context.delete(record) }
        for record in (try? context.fetch(FetchDescriptor<RedressNumber>())) ?? [] where record.travelerID == id { context.delete(record) }
        context.delete(traveler)
    }

    // MARK: Moving a trip

    /// Flights, drives and stays are fixed instants, so they don't follow the trip's dates by
    /// themselves. This moves them, keeping each one's local clock time across DST changes.
    public func moveBookings(of trip: Trip, byDays days: Int) {
        guard days != 0 else { return }
        func moved(_ date: Date?, _ zone: TimeZone) -> Date? {
            date.flatMap { Calendar.gregorian(in: zone).date(byAdding: .day, value: days, to: $0) }
        }
        for leg in trip.transports {
            leg.departAt = moved(leg.departAt, leg.departTimeZone)
            leg.arriveAt = moved(leg.arriveAt, leg.arriveTimeZone)
        }
        for stay in trip.lodgings {
            stay.checkIn = moved(stay.checkIn, stay.timeZone)
            stay.checkOut = moved(stay.checkOut, stay.timeZone)
            stay.freeCancellationUntil = moved(stay.freeCancellationUntil, stay.timeZone)
        }
        for place in trip.places where place.etaAtPlace != nil {
            place.etaAtPlace = moved(place.etaAtPlace, trip.timeZone)
        }
        for reminder in trip.reminders where reminder.kind == .bookBy && !reminder.isDone {
            reminder.fireAt = moved(reminder.fireAt, .current) ?? reminder.fireAt
        }
    }
}

extension Trip {
    /// How many flights, drives and stays have fixed dates.
    public var datedBookingCount: Int {
        transports.count { $0.departAt != nil } + lodgings.count { $0.checkIn != nil }
    }

    /// What the bookings add up to, per currency, largest first.
    public var bookedCosts: [(currencyCode: String, total: Decimal)] {
        var totals: [String: Decimal] = [:]
        for leg in transports { if let cost = leg.cost { totals[leg.currencyCode, default: 0] += cost } }
        for stay in lodgings { if let cost = stay.cost { totals[stay.currencyCode, default: 0] += cost } }
        return totals.filter { $0.value > 0 }
            .sorted { ($1.value, $0.key) < ($0.value, $1.key) }
            .map { (currencyCode: $0.key, total: $0.value) }
    }
}

private struct WeakObserver {
    weak var value: (any RepositoryObserver)?
}

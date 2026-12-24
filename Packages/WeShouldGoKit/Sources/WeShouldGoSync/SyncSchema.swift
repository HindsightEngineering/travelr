import Foundation
import SwiftData
import WeShouldGoDomain

/// Everything the mapper needs to know about a synced model type.
public protocol SyncMappable: PersistentModel, SyncIdentifiable {
    init(syncID: UUID)
    static var syncFields: [SyncField<Self>] { get }
    /// Re-attach to the parent after a remote insert (trip from the zone; list from a field).
    func link(zone: SyncZone, fields: [String: NSObject], context: ModelContext)
    /// Field keys that reference a parent other than the zone's trip.
    static var parentKeys: [String] { get }
}

extension SyncMappable {
    public static var parentKeys: [String] { [] }
}

/// Finds a trip by ID (used when linking children to the zone's trip).
func fetchTrip(_ id: UUID, in context: ModelContext) -> Trip? {
    var descriptor = FetchDescriptor<Trip>(predicate: #Predicate { $0.id == id })
    descriptor.fetchLimit = 1
    return try? context.fetch(descriptor).first
}

/// The zone's trip, or an empty stand-in when its record hasn't arrived yet. Every child edit bumps
/// the trip, so in a large first sync the trip record often comes *after* its children; without the
/// stand-in they'd be orphaned for good. Its old timestamp lets the real record win the merge.
func fetchOrStubTrip(_ id: UUID, in context: ModelContext) -> Trip {
    if let trip = fetchTrip(id, in: context) { return trip }
    let trip = Trip(syncID: id)
    trip.modifiedAt = StableID.seededAt
    context.insert(trip)
    return trip
}

// MARK: - Models

extension Trip: SyncMappable {
    public convenience init(syncID: UUID) {
        self.init(title: "")
        self.id = syncID
    }

    public static var syncFields: [SyncField<Trip>] {
        [
            .date("createdAt", \.createdAt), .date("modifiedAt", \.modifiedAt),
            .string("title", \.title), .string("destinationName", \.destinationName),
            .optionalDouble("destinationLatitude", \.destinationLatitude), .optionalDouble("destinationLongitude", \.destinationLongitude),
            .asset("coverImage", \.coverImageData), .optionalData("coverThumbnail", \.coverThumbnailData),
            .optionalDate("startDate", \.startDate), .optionalDate("endDate", \.endDate),
            .bool("datesAreTentative", \.datesAreTentative), .string("targetWindow", \.targetWindow),
            .string("timeZoneID", \.timeZoneID), .string("source", \.sourceRaw),
            .optionalUUID("sourceAttachmentID", \.sourceAttachmentID), .optionalUUID("eventID", \.eventID),
            .optionalInt("eventYear", \.eventYear), .int("arriveDaysBefore", \.arriveDaysBefore), .int("leaveDaysAfter", \.leaveDaysAfter),
            .string("status", \.statusRaw), .codable("travelerIDs", \.travelerIDs, default: []),
            .codable("participantTravelerMap", \.participantTravelerMap, default: [:]),
            .codable("tags", \.tags, default: []), .optionalData("aiBrief", \.aiBriefData), .bool("showNapBlocks", \.showNapBlocks),
        ]
    }

    public func link(zone: SyncZone, fields: [String: NSObject], context: ModelContext) {}
}

extension Transport: SyncMappable {
    public convenience init(syncID: UUID) {
        self.init(kind: .other)
        self.id = syncID
    }

    public static var syncFields: [SyncField<Transport>] {
        [
            .date("createdAt", \.createdAt), .date("modifiedAt", \.modifiedAt),
            .string("kind", \.kindRaw), .int("order", \.order),
            .codable("departPlace", \.departPlace, default: PlaceRef()), .codable("arrivePlace", \.arrivePlace, default: PlaceRef()),
            .optionalDate("departAt", \.departAt), .optionalDate("arriveAt", \.arriveAt),
            .string("departTimeZoneID", \.departTimeZoneID), .string("arriveTimeZoneID", \.arriveTimeZoneID),
            .string("airline", \.airline), .string("flightNumber", \.flightNumber), .string("confirmationCode", \.confirmationCode),
            .string("seats", \.seats), .string("departAirport", \.departAirport), .string("arriveAirport", \.arriveAirport),
            .string("departTerminal", \.departTerminal), .string("arriveTerminal", \.arriveTerminal),
            .codable("connections", \.connections, default: []),
            .codable("lapInfantTravelerIDs", \.lapInfantTravelerIDs, default: []),
            .codable("carSeatOnboardTravelerIDs", \.carSeatOnboardTravelerIDs, default: []),
            .bool("strollerGateCheck", \.strollerGateCheck),
            .optionalDouble("computedDurationSeconds", \.computedDurationSeconds), .optionalDouble("computedDistanceMeters", \.computedDistanceMeters),
            .optionalDate("computedAt", \.computedAt), .optionalDouble("manualDurationSeconds", \.manualDurationSeconds),
            .optionalString("computedRouteKey", \.computedRouteKey), .string("routeNotes", \.routeNotes),
            .codable("bookingChecklist", \.bookingChecklist, default: [:]),
            .codable("cost", \.cost, default: nil), .string("currencyCode", \.currencyCode), .string("notes", \.notes),
            .codable("assigneeIDs", \.assigneeIDs, default: []), .optionalUUID("responsibleID", \.responsibleID),
            .optionalString("sourceEmailID", \.sourceEmailID), .optionalString("reservationNumber", \.reservationNumber),
        ]
    }

    public func link(zone: SyncZone, fields: [String: NSObject], context: ModelContext) {
        if case .trip(let id) = zone, trip?.id != id { trip = fetchOrStubTrip(id, in: context) }
    }
}

extension Lodging: SyncMappable {
    public convenience init(syncID: UUID) {
        self.init(name: "")
        self.id = syncID
    }

    public static var syncFields: [SyncField<Lodging>] {
        [
            .date("createdAt", \.createdAt), .date("modifiedAt", \.modifiedAt),
            .string("kind", \.kindRaw), .string("name", \.name), .string("address", \.address),
            .optionalDouble("latitude", \.latitude), .optionalDouble("longitude", \.longitude),
            .optionalDate("checkIn", \.checkIn), .optionalDate("checkOut", \.checkOut), .string("timeZoneID", \.timeZoneID),
            .string("confirmationCode", \.confirmationCode), .string("url", \.urlString), .string("hostContact", \.hostContact),
            .string("phone", \.phone), .codable("cost", \.cost, default: nil), .string("currencyCode", \.currencyCode),
            .optionalDate("freeCancellationUntil", \.freeCancellationUntil),
            .codable("amenities", \.amenities, default: FamilyAmenities()), .codable("rooms", \.rooms, default: []),
            .string("notes", \.notes), .codable("assigneeIDs", \.assigneeIDs, default: []), .optionalUUID("responsibleID", \.responsibleID),
            .optionalString("sourceEmailID", \.sourceEmailID), .optionalString("reservationNumber", \.reservationNumber),
        ]
    }

    public func link(zone: SyncZone, fields: [String: NSObject], context: ModelContext) {
        if case .trip(let id) = zone, trip?.id != id { trip = fetchOrStubTrip(id, in: context) }
    }
}

extension Place: SyncMappable {
    public convenience init(syncID: UUID) {
        self.init(name: "")
        self.id = syncID
    }

    public static var syncFields: [SyncField<Place>] {
        [
            .date("createdAt", \.createdAt), .date("modifiedAt", \.modifiedAt),
            .string("name", \.name), .string("address", \.address),
            .optionalDouble("latitude", \.latitude), .optionalDouble("longitude", \.longitude),
            .string("category", \.categoryRaw), .string("url", \.urlString), .string("phone", \.phone), .string("notes", \.notes),
            .optionalString("mapItemIdentifier", \.mapItemIdentifier), .string("status", \.statusRaw), .string("foundVia", \.foundViaRaw),
            .optionalUUID("anchorTransportID", \.anchorTransportID), .optionalUUID("anchorLodgingID", \.anchorLodgingID),
            .optionalUUID("anchorPlaceID", \.anchorPlaceID), .optionalString("anchorAirport", \.anchorAirport),
            .optionalDouble("routeMile", \.routeMile), .optionalDate("etaAtPlace", \.etaAtPlace),
            .optionalDouble("detourMinutes", \.detourMinutes), .optionalDouble("distanceFromAnchorMeters", \.distanceFromAnchorMeters),
            .string("isKidFriendly", \.isKidFriendlyRaw), .string("ageRange", \.ageRange),
            .optionalInt("dayIndex", \.dayIndex), .optionalInt("startMinutes", \.startMinutes), .optionalInt("endMinutes", \.endMinutes),
            .optionalString("timeZoneID", \.timeZoneID), .int("orderInDay", \.orderInDay), .bool("isMustDo", \.isMustDo),
            .codable("assigneeIDs", \.assigneeIDs, default: []), .optionalUUID("responsibleID", \.responsibleID),
        ]
    }

    public func link(zone: SyncZone, fields: [String: NSObject], context: ModelContext) {
        if case .trip(let id) = zone, trip?.id != id { trip = fetchOrStubTrip(id, in: context) }
    }
}

extension ItineraryItem: SyncMappable {
    public convenience init(syncID: UUID) {
        self.init(title: "", dayIndex: 0)
        self.id = syncID
    }

    public static var syncFields: [SyncField<ItineraryItem>] {
        [
            .date("createdAt", \.createdAt), .date("modifiedAt", \.modifiedAt),
            .string("title", \.title), .string("notes", \.notes), .int("dayIndex", \.dayIndex),
            .optionalInt("startMinutes", \.startMinutes), .optionalInt("endMinutes", \.endMinutes),
            .optionalString("timeZoneID", \.timeZoneID), .int("orderInDay", \.orderInDay),
            .optionalUUID("linkedPlaceID", \.linkedPlaceID), .optionalUUID("linkedTransportID", \.linkedTransportID),
            .optionalUUID("linkedLodgingID", \.linkedLodgingID),
            .codable("assigneeIDs", \.assigneeIDs, default: []), .optionalUUID("responsibleID", \.responsibleID),
            .optionalUUID("splitGroupID", \.splitGroupID),
        ]
    }

    public func link(zone: SyncZone, fields: [String: NSObject], context: ModelContext) {
        if case .trip(let id) = zone, trip?.id != id { trip = fetchOrStubTrip(id, in: context) }
    }
}

extension PackingList: SyncMappable {
    public convenience init(syncID: UUID) {
        self.init(name: "")
        self.id = syncID
    }

    public static var syncFields: [SyncField<PackingList>] {
        [
            .date("createdAt", \.createdAt), .date("modifiedAt", \.modifiedAt),
            .string("name", \.name), .optionalUUID("travelerID", \.travelerID), .optionalString("sourceTemplateID", \.sourceTemplateID),
        ]
    }

    public func link(zone: SyncZone, fields: [String: NSObject], context: ModelContext) {
        if case .trip(let id) = zone, trip?.id != id { trip = fetchOrStubTrip(id, in: context) }
    }
}

extension PackingItem: SyncMappable {
    public convenience init(syncID: UUID) {
        self.init(name: "")
        self.id = syncID
    }

    /// The list this item belongs to, sent as a plain field. Writing is a no-op:
    /// `link(zone:fields:context:)` attaches the list after a remote insert.
    public var listIDValue: UUID? {
        get { list?.id }
        set { _ = newValue }
    }

    public static var syncFields: [SyncField<PackingItem>] {
        [
            .date("createdAt", \.createdAt), .date("modifiedAt", \.modifiedAt),
            .string("name", \.name), .string("category", \.category), .int("quantity", \.quantity),
            .bool("isPacked", \.isPacked), .int("sortOrder", \.sortOrder), .optionalUUID("responsibleID", \.responsibleID),
            .optionalUUID("listID", \.listIDValue),
        ]
    }

    public static var parentKeys: [String] { ["listID"] }

    public func link(zone: SyncZone, fields: [String: NSObject], context: ModelContext) {
        guard let raw = fields["listID"] as? String, let listID = UUID(uuidString: raw), list?.id != listID else { return }
        var descriptor = FetchDescriptor<PackingList>(predicate: #Predicate { $0.id == listID })
        descriptor.fetchLimit = 1
        if let found = try? context.fetch(descriptor).first {
            list = found
        } else {
            let stub = PackingList(syncID: listID)
            stub.modifiedAt = StableID.seededAt
            context.insert(stub)
            stub.link(zone: zone, fields: [:], context: context)
            list = stub
        }
    }
}

extension Attachment: SyncMappable {
    public convenience init(syncID: UUID) {
        self.init(title: "", fileName: "", kind: .other, data: nil)
        self.id = syncID
    }

    public static var syncFields: [SyncField<Attachment>] {
        [
            .date("createdAt", \.createdAt), .date("modifiedAt", \.modifiedAt),
            .string("kind", \.kindRaw), .string("title", \.title), .string("fileName", \.fileName), .asset("file", \.data),
            .optionalUUID("linkedTransportID", \.linkedTransportID), .optionalUUID("linkedLodgingID", \.linkedLodgingID),
        ]
    }

    public func link(zone: SyncZone, fields: [String: NSObject], context: ModelContext) {
        if case .trip(let id) = zone, trip?.id != id { trip = fetchOrStubTrip(id, in: context) }
    }
}

extension Note: SyncMappable {
    public convenience init(syncID: UUID) {
        self.init(body: "")
        self.id = syncID
    }

    public static var syncFields: [SyncField<Note>] {
        [.date("createdAt", \.createdAt), .date("modifiedAt", \.modifiedAt), .string("body", \.body), .string("author", \.author)]
    }

    public func link(zone: SyncZone, fields: [String: NSObject], context: ModelContext) {
        if case .trip(let id) = zone, trip?.id != id { trip = fetchOrStubTrip(id, in: context) }
    }
}

extension Reminder: SyncMappable {
    public convenience init(syncID: UUID) {
        self.init(kind: .custom, fireAt: .now, message: "")
        self.id = syncID
    }

    public static var syncFields: [SyncField<Reminder>] {
        [
            .date("createdAt", \.createdAt), .date("modifiedAt", \.modifiedAt),
            .string("kind", \.kindRaw), .date("fireAt", \.fireAt), .string("message", \.message), .bool("isDone", \.isDone),
            .bool("isTimeSensitive", \.isTimeSensitive), .optionalUUID("travelerID", \.travelerID),
            .codable("assigneeIDs", \.assigneeIDs, default: []), .optionalUUID("relatedRecordID", \.relatedRecordID),
            .bool("isAutomatic", \.isAutomatic), .optionalString("ruleKey", \.ruleKey),
        ]
    }

    public func link(zone: SyncZone, fields: [String: NSObject], context: ModelContext) {
        if case .trip(let id) = zone, trip?.id != id { trip = fetchOrStubTrip(id, in: context) }
    }
}

extension Traveler: SyncMappable {
    public convenience init(syncID: UUID) {
        self.init(name: "")
        self.id = syncID
    }

    public static var syncFields: [SyncField<Traveler>] {
        [
            .date("createdAt", \.createdAt), .date("modifiedAt", \.modifiedAt),
            .string("name", \.name), .string("color", \.colorRaw), .optionalDate("birthDate", \.birthDate),
            .bool("birthYearKnown", \.birthYearKnown), .string("defaultHomeAirport", \.defaultHomeAirport),
            .string("seatPreference", \.seatPreference), .string("mealPreference", \.mealPreference), .string("notes", \.notes),
            .codable("napWindows", \.napWindows, default: []), .optionalInt("bedtimeMinutes", \.bedtimeMinutes),
            .bool("isCarNapper", \.isCarNapper), .codable("needs", \.needsRaw, default: []), .string("carSeatType", \.carSeatType),
            .int("driveBreakEveryMinutes", \.driveBreakEveryMinutes), .int("sortOrder", \.sortOrder),
        ]
    }

    public func link(zone: SyncZone, fields: [String: NSObject], context: ModelContext) {}
}

extension PackingTemplate: SyncMappable {
    public convenience init(syncID: UUID) {
        self.init(name: "")
        self.id = syncID
    }

    public static var syncFields: [SyncField<PackingTemplate>] {
        [
            .date("createdAt", \.createdAt), .date("modifiedAt", \.modifiedAt),
            .string("name", \.name), .string("symbolName", \.symbolName), .codable("items", \.items, default: []),
            .optionalString("builtInID", \.builtInID), .int("sortOrder", \.sortOrder),
        ]
    }

    public func link(zone: SyncZone, fields: [String: NSObject], context: ModelContext) {}
}

extension HouseholdSettings: SyncMappable {
    public convenience init(syncID: UUID) {
        self.init()
        self.id = syncID
    }

    public static var syncFields: [SyncField<HouseholdSettings>] {
        [
            .date("createdAt", \.createdAt), .date("modifiedAt", \.modifiedAt),
            .string("homeAddress", \.homeAddress), .optionalDouble("homeLatitude", \.homeLatitude),
            .optionalDouble("homeLongitude", \.homeLongitude), .codable("homeAirports", \.homeAirports, default: []),
            .string("emergencyContactName", \.emergencyContactName), .string("emergencyContactPhone", \.emergencyContactPhone),
            .bool("hasCompletedOnboarding", \.hasCompletedOnboarding),
        ]
    }

    public func link(zone: SyncZone, fields: [String: NSObject], context: ModelContext) {}
}

extension TrustedTravelerProgram: SyncMappable {
    public convenience init(syncID: UUID) {
        self.init(travelerID: UUID(), program: .other)
        self.id = syncID
    }

    public static var syncFields: [SyncField<TrustedTravelerProgram>] {
        [
            .date("createdAt", \.createdAt), .date("modifiedAt", \.modifiedAt),
            .codable("travelerID", \.travelerID, default: UUID()), .string("program", \.programRaw),
            .string("memberNumber", \.memberNumber, encrypted: true),
            .optionalDate("issuedOn", \.issuedOn), .optionalDate("expiresOn", \.expiresOn),
            .string("renewalStatus", \.renewalStatusRaw), .optionalDate("statusChangedAt", \.statusChangedAt),
            .optionalDate("renewalSubmittedOn", \.renewalSubmittedOn), .optionalDate("interviewAt", \.interviewAt),
            .string("interviewTimeZoneID", \.interviewTimeZoneID), .string("interviewLocation", \.interviewLocation),
            .string("notes", \.notes),
        ]
    }

    public func link(zone: SyncZone, fields: [String: NSObject], context: ModelContext) {}
}

extension LoyaltyAccount: SyncMappable {
    public convenience init(syncID: UUID) {
        self.init(travelerID: UUID())
        self.id = syncID
    }

    public static var syncFields: [SyncField<LoyaltyAccount>] {
        [
            .date("createdAt", \.createdAt), .date("modifiedAt", \.modifiedAt),
            .codable("travelerID", \.travelerID, default: UUID()), .string("kind", \.kindRaw),
            .string("provider", \.provider), .string("programName", \.programName), .string("iataCode", \.iataCode),
            .string("memberNumber", \.memberNumber, encrypted: true), .string("statusTier", \.statusTier),
            .optionalDate("statusExpiresOn", \.statusExpiresOn), .optionalInt("pointsBalance", \.pointsBalance),
            .optionalDate("balanceUpdatedAt", \.balanceUpdatedAt), .optionalDate("companionPassExpiresOn", \.companionPassExpiresOn),
            .string("websiteURL", \.websiteURL), .string("notes", \.notes),
        ]
    }

    public func link(zone: SyncZone, fields: [String: NSObject], context: ModelContext) {}
}

extension PassportInfo: SyncMappable {
    public convenience init(syncID: UUID) {
        self.init(travelerID: UUID())
        self.id = syncID
    }

    public static var syncFields: [SyncField<PassportInfo>] {
        [
            .date("createdAt", \.createdAt), .date("modifiedAt", \.modifiedAt),
            .codable("travelerID", \.travelerID, default: UUID()), .string("issuingCountry", \.issuingCountry),
            .string("number", \.number, encrypted: true), .optionalDate("issuedOn", \.issuedOn), .optionalDate("expiresOn", \.expiresOn),
        ]
    }

    public func link(zone: SyncZone, fields: [String: NSObject], context: ModelContext) {}
}

extension RedressNumber: SyncMappable {
    public convenience init(syncID: UUID) {
        self.init(travelerID: UUID())
        self.id = syncID
    }

    public static var syncFields: [SyncField<RedressNumber>] {
        [
            .date("createdAt", \.createdAt), .date("modifiedAt", \.modifiedAt),
            .codable("travelerID", \.travelerID, default: UUID()), .string("number", \.number, encrypted: true),
        ]
    }

    public func link(zone: SyncZone, fields: [String: NSObject], context: ModelContext) {}
}

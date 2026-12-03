import Foundation
import SwiftData

/// A point on the map with a display name (an airport, a hotel address, a trailhead…).
public struct PlaceRef: Hashable, Codable, Sendable {
    public var name: String
    public var address: String?
    public var latitude: Double?
    public var longitude: Double?

    public init(name: String = "", address: String? = nil, latitude: Double? = nil, longitude: Double? = nil) {
        self.name = name
        self.address = address
        self.latitude = latitude
        self.longitude = longitude
    }

    public var hasCoordinate: Bool { latitude != nil && longitude != nil }
}

/// Records that belong to a trip. The repository bumps the parent's `modifiedAt` on every change
/// so "sort by date modified" reflects edits to hotels, stops, etc. (spec §3).
public protocol TripChild: AnyObject {
    var modifiedAt: Date { get set }
    var parentTrip: Trip? { get }
}

@Model
public final class Trip {
    public var id: UUID = UUID()
    public var createdAt: Date = Date.now
    public var modifiedAt: Date = Date.now

    public var title: String = ""
    public var destinationName: String = ""
    public var destinationLatitude: Double?
    public var destinationLongitude: Double?
    @Attribute(.externalStorage) public var coverImageData: Data?
    /// Small JPEG for list rows, so the list never loads full images.
    public var coverThumbnailData: Data?

    /// Floating dates (see `LocalDate`). Ideas often have none.
    public var startDate: Date?
    public var endDate: Date?
    public var datesAreTentative: Bool = false
    /// Free text, e.g. "Presidents Day weekend 2027".
    public var targetWindow: String = ""
    /// The trip's home time zone: used for untimed itinerary items, nap blocks and Today mode.
    public var timeZoneID: String = TimeZone.current.identifier

    public var sourceRaw: String = TripSource.manual.rawValue
    public var sourceAttachmentID: UUID?

    // Event-anchored trips (spec §6.16).
    public var eventID: UUID?
    public var eventYear: Int?
    public var arriveDaysBefore: Int = 1
    public var leaveDaysAfter: Int = 1

    public var statusRaw: String = TripStatus.planning.rawValue
    public var travelerIDs: [UUID] = []
    /// CloudKit share participant (user record name) → traveler ID, so "Me" resolves per device.
    public var participantTravelerMap: [String: UUID] = [:]
    public var tags: [String] = []
    /// Saved brainstorm result that spawned this trip (spec §7), encoded.
    public var aiBriefData: Data?
    public var showNapBlocks: Bool = true
    /// Denormalized for list rows (plane or car icon) so the list doesn't fault in legs.
    public var primaryTransportKindRaw: String?

    @Relationship(deleteRule: .cascade, inverse: \Transport.trip) public var transports: [Transport] = []
    @Relationship(deleteRule: .cascade, inverse: \Lodging.trip) public var lodgings: [Lodging] = []
    @Relationship(deleteRule: .cascade, inverse: \Place.trip) public var places: [Place] = []
    @Relationship(deleteRule: .cascade, inverse: \ItineraryItem.trip) public var itineraryItems: [ItineraryItem] = []
    @Relationship(deleteRule: .cascade, inverse: \PackingList.trip) public var packingLists: [PackingList] = []
    @Relationship(deleteRule: .cascade, inverse: \Attachment.trip) public var attachments: [Attachment] = []
    @Relationship(deleteRule: .cascade, inverse: \Note.trip) public var notes: [Note] = []
    @Relationship(deleteRule: .cascade, inverse: \Reminder.trip) public var reminders: [Reminder] = []

    public init(title: String, destinationName: String = "", status: TripStatus = .planning) {
        self.title = title
        self.destinationName = destinationName
        self.statusRaw = status.rawValue
    }

    public var status: TripStatus {
        get { TripStatus(rawValue: statusRaw) ?? .planning }
        set { statusRaw = newValue.rawValue }
    }

    public var source: TripSource {
        get { TripSource(rawValue: sourceRaw) ?? .manual }
        set { sourceRaw = newValue.rawValue }
    }

    public var start: LocalDate? {
        get { startDate.map(LocalDate.init(floating:)) }
        set { startDate = newValue?.floatingDate }
    }

    public var end: LocalDate? {
        get { endDate.map(LocalDate.init(floating:)) }
        set { endDate = newValue?.floatingDate }
    }

    public var timeZone: TimeZone { .resolved(timeZoneID) }

    public var primaryTransportKind: TransportKind? {
        primaryTransportKindRaw.flatMap(TransportKind.init(rawValue:))
    }

    public var isIdea: Bool { startDate == nil || status == .idea }

    /// Number of trip days (inclusive), when dated.
    public var dayCount: Int? {
        guard let start, let end else { return nil }
        return max(1, start.days(until: end) + 1)
    }

    public var nights: Int? {
        guard let start, let end else { return nil }
        return max(0, start.days(until: end))
    }

    public func isInProgress(today: LocalDate) -> Bool {
        guard let start, let end, status != .cancelled else { return false }
        return start <= today && today <= end
    }

    public var orderedTransports: [Transport] { transports.sorted { $0.order < $1.order } }
}

@Model
public final class Transport: TripChild {
    public var id: UUID = UUID()
    public var createdAt: Date = Date.now
    public var modifiedAt: Date = Date.now
    public var trip: Trip?

    public var kindRaw: String = TransportKind.flight.rawValue
    /// Leg sequence within the trip.
    public var order: Int = 0
    public var departPlace: PlaceRef = PlaceRef()
    public var arrivePlace: PlaceRef = PlaceRef()
    public var departAt: Date?
    public var arriveAt: Date?
    /// IANA identifiers; times always display in the local time of that place.
    public var departTimeZoneID: String = TimeZone.current.identifier
    public var arriveTimeZoneID: String = TimeZone.current.identifier

    // Flight
    public var airline: String = ""
    public var flightNumber: String = ""
    public var confirmationCode: String = ""
    public var seats: String = ""
    public var departAirport: String = ""
    public var arriveAirport: String = ""
    public var departTerminal: String = ""
    public var arriveTerminal: String = ""
    public var connections: [FlightConnection] = []
    public var lapInfantTravelerIDs: [UUID] = []
    public var carSeatOnboardTravelerIDs: [UUID] = []
    public var strollerGateCheck: Bool = false

    // Drive (spec §6.3)
    public var computedDurationSeconds: Double?
    public var computedDistanceMeters: Double?
    public var computedAt: Date?
    public var manualDurationSeconds: Double?
    /// The endpoints/waypoints the computed values belong to; a mismatch means "recompute".
    public var computedRouteKey: String?
    public var routeNotes: String = ""
    /// Flight booking checklist (spec §6.11), keyed "<travelerID>:ktn" / ":ff" / ":seat".
    public var bookingChecklist: [String: Bool] = [:]

    public var cost: Decimal?
    public var currencyCode: String = Locale.current.currency?.identifier ?? "USD"
    public var notes: String = ""

    // Who's doing what (spec §6.22). Empty = everyone on the trip.
    public var assigneeIDs: [UUID] = []
    /// Driver for a drive leg; who books it otherwise.
    public var responsibleID: UUID?

    // Booking provenance for email dedupe (spec §6.19).
    public var sourceEmailID: String?
    public var reservationNumber: String?

    public init(kind: TransportKind, order: Int = 0) {
        self.kindRaw = kind.rawValue
        self.order = order
    }

    public var kind: TransportKind {
        get { TransportKind(rawValue: kindRaw) ?? .other }
        set { kindRaw = newValue.rawValue }
    }

    public var parentTrip: Trip? { trip }
    public var departTimeZone: TimeZone { .resolved(departTimeZoneID) }
    public var arriveTimeZone: TimeZone { .resolved(arriveTimeZoneID) }

    /// Manual override wins over the MapKit estimate.
    public var effectiveDriveDuration: TimeInterval? { manualDurationSeconds ?? computedDurationSeconds }

    /// Arrival instant, derived from drive duration when no arrival time was entered.
    public var effectiveArriveAt: Date? {
        if let arriveAt { return arriveAt }
        if kind == .drive, let departAt, let duration = effectiveDriveDuration { return departAt.addingTimeInterval(duration) }
        return nil
    }

    public var displayTitle: String {
        switch kind {
        case .flight:
            let number = [airline, flightNumber].filter { !$0.isEmpty }.joined(separator: " ")
            let route = [departAirport, arriveAirport].filter { !$0.isEmpty }.joined(separator: " → ")
            return [number, route].filter { !$0.isEmpty }.joined(separator: " · ")
        default:
            let route = [departPlace.name, arrivePlace.name].filter { !$0.isEmpty }.joined(separator: " → ")
            return route
        }
    }
}

public struct FlightConnection: Hashable, Codable, Sendable {
    public var airport: String
    public var terminal: String
    public var layoverMinutes: Int?

    public init(airport: String = "", terminal: String = "", layoverMinutes: Int? = nil) {
        self.airport = airport
        self.terminal = terminal
        self.layoverMinutes = layoverMinutes
    }
}

/// Family amenities checklist for a stay (spec §3).
public struct FamilyAmenities: Hashable, Codable, Sendable {
    public var crib: AmenityState = .unknown
    public var highChair: AmenityState = .unknown
    public var separateBedroom: AmenityState = .unknown
    public var kitchen: AmenityState = .unknown
    public var washer: AmenityState = .unknown
    public var bathtub: AmenityState = .unknown
    public var poolFence: AmenityState = .unknown
    public var stairGates: AmenityState = .unknown
    public var blackoutCurtains: AmenityState = .unknown

    public init() {}

    public static var allKeyPaths: [(label: String, keyPath: WritableKeyPath<FamilyAmenities, AmenityState> & Sendable)] {
        [
        ("Crib / pack-and-play", \.crib),
        ("High chair", \.highChair),
        ("Separate bedroom for naps", \.separateBedroom),
        ("Kitchen", \.kitchen),
        ("Washer", \.washer),
        ("Bathtub", \.bathtub),
        ("Pool fence / gated pool", \.poolFence),
        ("Stair gates", \.stairGates),
        ("Blackout curtains", \.blackoutCurtains),
        ]
    }
}

public struct Room: Hashable, Codable, Sendable, Identifiable {
    public var id: UUID = UUID()
    public var name: String
    public var occupantIDs: [UUID]

    public init(name: String, occupantIDs: [UUID] = []) {
        self.name = name
        self.occupantIDs = occupantIDs
    }
}

@Model
public final class Lodging: TripChild {
    public var id: UUID = UUID()
    public var createdAt: Date = Date.now
    public var modifiedAt: Date = Date.now
    public var trip: Trip?

    public var kindRaw: String = LodgingKind.hotel.rawValue
    public var name: String = ""
    public var address: String = ""
    public var latitude: Double?
    public var longitude: Double?
    public var checkIn: Date?
    public var checkOut: Date?
    public var timeZoneID: String = TimeZone.current.identifier
    public var confirmationCode: String = ""
    public var urlString: String = ""
    public var hostContact: String = ""
    public var phone: String = ""
    public var cost: Decimal?
    public var currencyCode: String = Locale.current.currency?.identifier ?? "USD"
    public var freeCancellationUntil: Date?
    public var amenities: FamilyAmenities = FamilyAmenities()
    public var rooms: [Room] = []
    public var notes: String = ""

    public var assigneeIDs: [UUID] = []
    public var responsibleID: UUID?
    public var sourceEmailID: String?
    public var reservationNumber: String?

    public init(name: String, kind: LodgingKind = .hotel) {
        self.name = name
        self.kindRaw = kind.rawValue
    }

    public var kind: LodgingKind {
        get { LodgingKind(rawValue: kindRaw) ?? .other }
        set { kindRaw = newValue.rawValue }
    }

    public var parentTrip: Trip? { trip }
    public var timeZone: TimeZone { .resolved(timeZoneID) }
    public var url: URL? { URL(string: urlString) }
}

@Model
public final class Place: TripChild {
    public var id: UUID = UUID()
    public var createdAt: Date = Date.now
    public var modifiedAt: Date = Date.now
    public var trip: Trip?

    public var name: String = ""
    public var address: String = ""
    public var latitude: Double?
    public var longitude: Double?
    public var categoryRaw: String = PlaceCategory.sight.rawValue
    public var urlString: String = ""
    public var phone: String = ""
    public var notes: String = ""
    /// MapKit Place ID, so "Open in Maps" shows the live place card.
    public var mapItemIdentifier: String?

    public var statusRaw: String = PlaceStatus.option.rawValue
    public var foundViaRaw: String = PlaceFoundVia.manual.rawValue

    // What it was found near (spec §3): a transport leg, lodging, airport or another place.
    public var anchorTransportID: UUID?
    public var anchorLodgingID: UUID?
    public var anchorPlaceID: UUID?
    public var anchorAirport: String?
    public var routeMile: Double?
    public var etaAtPlace: Date?
    public var detourMinutes: Double?
    public var distanceFromAnchorMeters: Double?

    public var isKidFriendlyRaw: String = TriState.unknown.rawValue
    public var ageRange: String = ""

    /// Trip day (0 = first day). Relative so the plan moves with the trip dates.
    public var dayIndex: Int?
    /// Optional planned visit time, local wall-clock minutes after midnight.
    public var startMinutes: Int?
    public var endMinutes: Int?
    public var timeZoneID: String?
    public var orderInDay: Int = 0
    public var isMustDo: Bool = false

    public var assigneeIDs: [UUID] = []
    public var responsibleID: UUID?

    public init(name: String, category: PlaceCategory = .sight, status: PlaceStatus = .option) {
        self.name = name
        self.categoryRaw = category.rawValue
        self.statusRaw = status.rawValue
    }

    public var category: PlaceCategory {
        get { PlaceCategory(rawValue: categoryRaw) ?? .other }
        set { categoryRaw = newValue.rawValue }
    }

    public var status: PlaceStatus {
        get { PlaceStatus(rawValue: statusRaw) ?? .option }
        set { statusRaw = newValue.rawValue }
    }

    public var foundVia: PlaceFoundVia {
        get { PlaceFoundVia(rawValue: foundViaRaw) ?? .manual }
        set { foundViaRaw = newValue.rawValue }
    }

    public var isKidFriendly: TriState {
        get { TriState(rawValue: isKidFriendlyRaw) ?? .unknown }
        set { isKidFriendlyRaw = newValue.rawValue }
    }

    public var parentTrip: Trip? { trip }
    public var hasCoordinate: Bool { latitude != nil && longitude != nil }
}

@Model
public final class ItineraryItem: TripChild {
    public var id: UUID = UUID()
    public var createdAt: Date = Date.now
    public var modifiedAt: Date = Date.now
    public var trip: Trip?

    public var title: String = ""
    public var notes: String = ""
    /// Trip day (0 = first day); relative so duplicates and date changes keep the plan.
    public var dayIndex: Int = 0
    /// Local wall-clock minutes after midnight; nil = anytime that day.
    public var startMinutes: Int?
    public var endMinutes: Int?
    /// nil = the trip's time zone.
    public var timeZoneID: String?
    public var orderInDay: Int = 0

    public var linkedPlaceID: UUID?
    public var linkedTransportID: UUID?
    public var linkedLodgingID: UUID?

    public var assigneeIDs: [UUID] = []
    public var responsibleID: UUID?
    /// Set on the parallel entries created by "Split group" so they can be shown side by side.
    public var splitGroupID: UUID?

    public init(title: String, dayIndex: Int, startMinutes: Int? = nil, endMinutes: Int? = nil) {
        self.title = title
        self.dayIndex = dayIndex
        self.startMinutes = startMinutes
        self.endMinutes = endMinutes
    }

    public var parentTrip: Trip? { trip }
}

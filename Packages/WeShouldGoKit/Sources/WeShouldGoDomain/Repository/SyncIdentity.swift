import Foundation

/// Where a record lives in CloudKit (spec §4 zone layout). Trip zones never contain ID numbers.
public enum SyncZone: Hashable, Sendable, Codable {
    case trip(UUID)
    case household
    case travelIDs

    public static let prefix = "wsg."

    public var zoneName: String {
        switch self {
        case .trip(let id): "\(Self.prefix)trip.\(id.uuidString)"
        case .household: "\(Self.prefix)household"
        case .travelIDs: "\(Self.prefix)travel-ids"
        }
    }

    public init?(zoneName: String) {
        if zoneName == "\(Self.prefix)household" {
            self = .household
        } else if zoneName == "\(Self.prefix)travel-ids" {
            self = .travelIDs
        } else if zoneName.hasPrefix("\(Self.prefix)trip."), let id = UUID(uuidString: String(zoneName.dropFirst("\(Self.prefix)trip.".count))) {
            self = .trip(id)
        } else {
            return nil
        }
    }
}

/// A model the sync layer can identify. Record name = model UUID, one record type per model.
public protocol SyncIdentifiable: AnyObject {
    var id: UUID { get }
    static var syncRecordType: String { get }
    /// nil while the record isn't attached anywhere yet (e.g. a child without a trip).
    var syncZone: SyncZone? { get }
}

public struct RecordChange: Hashable, Sendable {
    public var recordType: String
    public var id: UUID
    public var zone: SyncZone
    public var isDeletion: Bool

    public init(recordType: String, id: UUID, zone: SyncZone, isDeletion: Bool) {
        self.recordType = recordType
        self.id = id
        self.zone = zone
        self.isDeletion = isDeletion
    }
}

extension Trip: SyncIdentifiable {
    public static let syncRecordType = "Trip"
    public var syncZone: SyncZone? { .trip(id) }
}

extension Transport: SyncIdentifiable {
    public static let syncRecordType = "Transport"
    public var syncZone: SyncZone? { trip.map { .trip($0.id) } }
}

extension Lodging: SyncIdentifiable {
    public static let syncRecordType = "Lodging"
    public var syncZone: SyncZone? { trip.map { .trip($0.id) } }
}

extension Place: SyncIdentifiable {
    public static let syncRecordType = "Place"
    public var syncZone: SyncZone? { trip.map { .trip($0.id) } }
}

extension ItineraryItem: SyncIdentifiable {
    public static let syncRecordType = "ItineraryItem"
    public var syncZone: SyncZone? { trip.map { .trip($0.id) } }
}

extension PackingList: SyncIdentifiable {
    public static let syncRecordType = "PackingList"
    public var syncZone: SyncZone? { trip.map { .trip($0.id) } }
}

extension PackingItem: SyncIdentifiable {
    public static let syncRecordType = "PackingItem"
    public var syncZone: SyncZone? { list?.trip.map { .trip($0.id) } }
}

extension Attachment: SyncIdentifiable {
    public static let syncRecordType = "Attachment"
    public var syncZone: SyncZone? { trip.map { .trip($0.id) } }
}

extension Note: SyncIdentifiable {
    public static let syncRecordType = "Note"
    public var syncZone: SyncZone? { trip.map { .trip($0.id) } }
}

extension Reminder: SyncIdentifiable {
    public static let syncRecordType = "Reminder"
    /// In the trip's zone when it has one; ID-related kinds go to travel-ids; the rest to household (spec §3).
    public var syncZone: SyncZone? {
        if let trip { return .trip(trip.id) }
        switch kind {
        case .trustedTravelerRenewal, .passportRenewal, .loyaltyExpiry: return .travelIDs
        default: return .household
        }
    }
}

extension Traveler: SyncIdentifiable {
    public static let syncRecordType = "Traveler"
    public var syncZone: SyncZone? { .household }
}

extension PackingTemplate: SyncIdentifiable {
    public static let syncRecordType = "PackingTemplate"
    public var syncZone: SyncZone? { .household }
}

extension HouseholdSettings: SyncIdentifiable {
    public static let syncRecordType = "HouseholdSettings"
    public var syncZone: SyncZone? { .household }
}

extension TrustedTravelerProgram: SyncIdentifiable {
    public static let syncRecordType = "TrustedTravelerProgram"
    public var syncZone: SyncZone? { .travelIDs }
}

extension LoyaltyAccount: SyncIdentifiable {
    public static let syncRecordType = "LoyaltyAccount"
    public var syncZone: SyncZone? { .travelIDs }
}

extension PassportInfo: SyncIdentifiable {
    public static let syncRecordType = "PassportInfo"
    public var syncZone: SyncZone? { .travelIDs }
}

extension RedressNumber: SyncIdentifiable {
    public static let syncRecordType = "RedressNumber"
    public var syncZone: SyncZone? { .travelIDs }
}

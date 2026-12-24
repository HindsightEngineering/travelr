import CloudKit
import Foundation
import SwiftData
import WeShouldGoDomain

/// Type-erased access to one synced model type.
public struct SyncType: Sendable {
    public let recordType: String
    /// Apply order for a batch: parents before children.
    public let order: Int
    let fetch: @MainActor (UUID, ModelContext) -> (any SyncMappable)?
    let make: @MainActor (UUID, ModelContext) -> any SyncMappable
    let fetchAll: @MainActor (ModelContext) -> [any SyncMappable]
}

@MainActor
public enum SyncRegistry {
    private static func one<M: PersistentModel>(_ descriptor: FetchDescriptor<M>, _ context: ModelContext) -> M? {
        var descriptor = descriptor
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    private static func entry<M: SyncMappable>(_ type: M.Type, order: Int, fetch: @escaping @MainActor (UUID, ModelContext) -> M?) -> SyncType {
        SyncType(recordType: M.syncRecordType, order: order, fetch: { id, context in fetch(id, context) }, make: { id, context in
            let model = M(syncID: id)
            context.insert(model)
            return model
        }, fetchAll: { context in (try? context.fetch(FetchDescriptor<M>())) ?? [] })
    }

    public static let all: [SyncType] = [
        entry(Trip.self, order: 0) { id, c in one(FetchDescriptor<Trip>(predicate: #Predicate { $0.id == id }), c) },
        entry(Traveler.self, order: 0) { id, c in one(FetchDescriptor<Traveler>(predicate: #Predicate { $0.id == id }), c) },
        entry(PackingTemplate.self, order: 0) { id, c in one(FetchDescriptor<PackingTemplate>(predicate: #Predicate { $0.id == id }), c) },
        entry(HouseholdSettings.self, order: 0) { id, c in one(FetchDescriptor<HouseholdSettings>(predicate: #Predicate { $0.id == id }), c) },
        entry(TrustedTravelerProgram.self, order: 0) { id, c in one(FetchDescriptor<TrustedTravelerProgram>(predicate: #Predicate { $0.id == id }), c) },
        entry(LoyaltyAccount.self, order: 0) { id, c in one(FetchDescriptor<LoyaltyAccount>(predicate: #Predicate { $0.id == id }), c) },
        entry(PassportInfo.self, order: 0) { id, c in one(FetchDescriptor<PassportInfo>(predicate: #Predicate { $0.id == id }), c) },
        entry(RedressNumber.self, order: 0) { id, c in one(FetchDescriptor<RedressNumber>(predicate: #Predicate { $0.id == id }), c) },
        entry(Transport.self, order: 1) { id, c in one(FetchDescriptor<Transport>(predicate: #Predicate { $0.id == id }), c) },
        entry(Lodging.self, order: 1) { id, c in one(FetchDescriptor<Lodging>(predicate: #Predicate { $0.id == id }), c) },
        entry(Place.self, order: 1) { id, c in one(FetchDescriptor<Place>(predicate: #Predicate { $0.id == id }), c) },
        entry(ItineraryItem.self, order: 1) { id, c in one(FetchDescriptor<ItineraryItem>(predicate: #Predicate { $0.id == id }), c) },
        entry(PackingList.self, order: 1) { id, c in one(FetchDescriptor<PackingList>(predicate: #Predicate { $0.id == id }), c) },
        entry(Attachment.self, order: 1) { id, c in one(FetchDescriptor<Attachment>(predicate: #Predicate { $0.id == id }), c) },
        entry(Note.self, order: 1) { id, c in one(FetchDescriptor<Note>(predicate: #Predicate { $0.id == id }), c) },
        entry(Reminder.self, order: 1) { id, c in one(FetchDescriptor<Reminder>(predicate: #Predicate { $0.id == id }), c) },
        entry(PackingItem.self, order: 2) { id, c in one(FetchDescriptor<PackingItem>(predicate: #Predicate { $0.id == id }), c) },
    ]

    public static func type(named recordType: String) -> SyncType? {
        all.first { $0.recordType == recordType }
    }
}

/// Model ⇄ CKRecord, plus field-level conflict merge (spec §4 "Conflicts").
public enum RecordMapper {
    public static func recordID(_ id: UUID, zone: SyncZone, ownerName: String = CKCurrentUserDefaultName) -> CKRecord.ID {
        CKRecord.ID(recordName: id.uuidString, zoneID: CKRecordZone.ID(zoneName: zone.zoneName, ownerName: ownerName))
    }

    /// Builds the record to send: the last server copy (for its change tag) with local values on top.
    public static func record(for model: any SyncMappable, recordID: CKRecord.ID, base: CKRecord?) -> CKRecord {
        func build<M: SyncMappable>(_ model: M) -> CKRecord {
            let record = base?.copy() as? CKRecord ?? CKRecord(recordType: M.syncRecordType, recordID: recordID)
            for field in M.syncFields {
                record.setValue(field.read(model), for: field)
            }
            return record
        }
        return build(model)
    }

    /// Writes record values onto the model. `excluding` keys are left alone (local changes that win).
    public static func apply(_ record: CKRecord, to model: any SyncMappable, excluding: Set<String> = []) {
        func write<M: SyncMappable>(_ model: M) {
            for field in M.syncFields where !excluding.contains(field.key) {
                field.write(model, record.value(for: field))
            }
        }
        write(model)
    }

    /// All synced values on a record, by key (used for parent linking).
    public static func values(of record: CKRecord, type model: any SyncMappable) -> [String: NSObject] {
        func read<M: SyncMappable>(_ model: M) -> [String: NSObject] {
            var values: [String: NSObject] = [:]
            for field in M.syncFields {
                if let value = record.value(for: field) { values[field.key] = value }
            }
            return values
        }
        return read(model)
    }

    /// Keys whose local value differs from the last known server copy — what this device changed.
    public static func changedKeys(of model: any SyncMappable, since cached: CKRecord?) -> Set<String> {
        func diff<M: SyncMappable>(_ model: M) -> Set<String> {
            guard let cached else { return Set(M.syncFields.map(\.key)) }
            return Set(M.syncFields.filter { field in
                !equal(field.read(model), cached.value(for: field))
            }.map(\.key))
        }
        return diff(model)
    }

    /// Field-by-field merge, last writer wins on `modifiedAt`. Server values are applied except
    /// for fields this device changed more recently. Returns true if a local change won (re-send).
    @discardableResult
    public static func merge(server: CKRecord, into model: any SyncMappable, cached: CKRecord?) -> Bool {
        func run<M: SyncMappable>(_ model: M) -> Bool {
            let localChanges = changedKeys(of: model, since: cached).subtracting(["modifiedAt", "createdAt"])
            let localModified = (M.syncFields.first { $0.key == "modifiedAt" }?.read(model) as? Date) ?? .distantPast
            let serverModified = (server["modifiedAt"] as? Date) ?? .distantPast
            let keep = localModified >= serverModified ? localChanges : []
            apply(server, to: model, excluding: keep.union(["modifiedAt"]))
            if let modifiedField = M.syncFields.first(where: { $0.key == "modifiedAt" }) {
                modifiedField.write(model, max(localModified, serverModified) as NSDate)
            }
            return !keep.isEmpty
        }
        return run(model)
    }

    static func equal(_ a: NSObject?, _ b: NSObject?) -> Bool {
        switch (a, b) {
        case (nil, nil): true
        case let (a?, b?): a.isEqual(b)
        default: false
        }
    }

    // MARK: Record cache archiving

    /// Full archive (system fields + values) of the last server copy.
    public static func archive(_ record: CKRecord) -> Data? {
        try? NSKeyedArchiver.archivedData(withRootObject: record, requiringSecureCoding: true)
    }

    public static func unarchive(_ data: Data?) -> CKRecord? {
        guard let data else { return nil }
        return try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKRecord.self, from: data)
    }
}

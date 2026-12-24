import CloudKit
import Foundation
import Observation
import SwiftData
import WeShouldGoDomain

/// Production sync (DECISIONS.md D1, stack A): SwiftData is the source of truth; two CKSyncEngines
/// (private and shared database) move records. Zones: `wsg.trip.<uuid>` per trip, `wsg.household`,
/// `wsg.travel-ids`. Anything outside the `wsg.` prefix (spike, Core Data) is ignored.
@MainActor
@Observable
public final class CloudSyncService: SyncService {
    public private(set) var status = SyncStatus(state: .idle)
    /// Bumped whenever share/zone info changes so views can re-read it.
    public private(set) var zoneRevision = 0
    public private(set) var currentUserRecordName: String?

    @ObservationIgnored let ckContainer: CKContainer
    @ObservationIgnored let repository: Repository
    @ObservationIgnored private var privateEngine: CKSyncEngine?
    @ObservationIgnored private var sharedEngine: CKSyncEngine?
    @ObservationIgnored private let meta: SyncMetaStore
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private var isApplyingRemote = false

    private var context: ModelContext { repository.context }

    public init(containerIdentifier: String, repository: Repository) {
        self.ckContainer = CKContainer(identifier: containerIdentifier)
        self.repository = repository
        self.folder = URL.applicationSupportDirectory.appending(path: "Sync", directoryHint: .isDirectory)
        self.meta = SyncMetaStore(folder: folder)
    }

    // MARK: SyncService

    public func start() {
        guard privateEngine == nil else { return }
        privateEngine = CKSyncEngine(CKSyncEngine.Configuration(
            database: ckContainer.privateCloudDatabase, stateSerialization: loadState("private"), delegate: self
        ))
        sharedEngine = CKSyncEngine(CKSyncEngine.Configuration(
            database: ckContainer.sharedCloudDatabase, stateSerialization: loadState("shared"), delegate: self
        ))
        for zone in [SyncZone.household, .travelIDs] { ensureZone(zone.zoneName) }
        Task {
            currentUserRecordName = try? await ckContainer.userRecordID().recordName
        }
    }

    /// Enqueue local edits. Remote applies (`isLocalEdit == false`) are never echoed back.
    public func recordsChanged(_ summary: SaveSummary) {
        guard summary.isLocalEdit, !isApplyingRemote else { return }
        for change in summary.recordChanges {
            let zoneName = change.zone.zoneName
            let info = meta.zone(zoneName)
            // Read-only participants can't write; local edits are blocked in the UI anyway.
            if info?.permission == .readOnly { continue }
            guard let engine = engine(forZone: zoneName) else { continue }
            let recordID = RecordMapper.recordID(change.id, zone: change.zone, ownerName: info?.ownerName ?? CKCurrentUserDefaultName)

            if change.isDeletion {
                if change.recordType == Trip.syncRecordType {
                    // Deleting a trip deletes its zone (for the owner) — everyone loses it.
                    if info?.isOwnedByMe ?? true {
                        engine.state.add(pendingDatabaseChanges: [.deleteZone(recordID.zoneID)])
                    }
                    meta.removeZone(zoneName)
                } else {
                    engine.state.add(pendingRecordZoneChanges: [.deleteRecord(recordID)])
                    meta.removeCache(recordID)
                }
            } else {
                if info?.isOwnedByMe ?? true { ensureZone(zoneName) }
                meta.setPendingType(change.recordType, for: recordID)
                engine.state.add(pendingRecordZoneChanges: [.saveRecord(recordID)])
            }
        }
    }

    public func syncNow() async {
        start()
        status.state = .syncing
        do {
            for engine in [privateEngine, sharedEngine].compactMap({ $0 }) {
                try await engine.fetchChanges()
                try await engine.sendChanges()
            }
            status = SyncStatus(state: .idle, lastSync: .now)
        } catch {
            status = SyncStatus(state: .error(error.localizedDescription), lastSync: status.lastSync)
        }
    }

    // MARK: Zones & engines

    public func zoneInfo(for trip: Trip) -> ZoneInfo? {
        _ = zoneRevision
        return meta.zone(SyncZone.trip(trip.id).zoneName)
    }

    public func zoneInfo(named name: String) -> ZoneInfo? {
        _ = zoneRevision
        return meta.zone(name)
    }

    private func engine(forZone zoneName: String) -> CKSyncEngine? {
        start()
        if let info = meta.zone(zoneName), !info.isOwnedByMe { return sharedEngine }
        return privateEngine
    }

    private func ensureZone(_ zoneName: String) {
        guard !meta.isZoneCreated(zoneName) else { return }
        privateEngine?.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneName: zoneName))])
        meta.markZoneCreated(zoneName)
        if meta.zone(zoneName) == nil {
            meta.setZone(ZoneInfo(zoneName: zoneName, ownerName: CKCurrentUserDefaultName, isShared: false, permission: .owner, participantNames: []))
        }
    }

    /// Queues every record in a zone this person owns. Unchanged records are a no-op on the server.
    private func enqueueAllLocalRecords() {
        guard let engine = privateEngine else { return }
        var zones = Set<String>()
        for type in SyncRegistry.all {
            for model in type.fetchAll(context) {
                guard let zone = model.syncZone else { continue }
                let info = meta.zone(zone.zoneName)
                guard info?.isOwnedByMe ?? true else { continue }
                if zones.insert(zone.zoneName).inserted {
                    ensureZone(zone.zoneName)
                    engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneName: zone.zoneName))])
                }
                let recordID = RecordMapper.recordID(model.id, zone: zone)
                meta.setPendingType(type.recordType, for: recordID)
                engine.state.add(pendingRecordZoneChanges: [.saveRecord(recordID)])
            }
        }
    }

    // MARK: State persistence

    private func stateURL(_ name: String) -> URL { folder.appending(path: "\(name).syncstate") }

    private func loadState(_ name: String) -> CKSyncEngine.State.Serialization? {
        guard let data = try? Data(contentsOf: stateURL(name)) else { return nil }
        return try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: data)
    }

    private func saveState(_ state: CKSyncEngine.State.Serialization, for engine: CKSyncEngine) {
        let name = engine === sharedEngine ? "shared" : "private"
        try? JSONEncoder().encode(state).write(to: stateURL(name), options: .atomic)
    }

    // MARK: Sharing

    private func shareRecordID(_ zoneName: String) -> CKRecord.ID {
        let owner = meta.zone(zoneName)?.ownerName ?? CKCurrentUserDefaultName
        return CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: CKRecordZone.ID(zoneName: zoneName, ownerName: owner))
    }

    private func database(forZone zoneName: String) -> CKDatabase {
        (meta.zone(zoneName)?.isOwnedByMe ?? true) ? ckContainer.privateCloudDatabase : ckContainer.sharedCloudDatabase
    }

    public func existingShare(zoneName: String) async -> CKShare? {
        try? await database(forZone: zoneName).record(for: shareRecordID(zoneName)) as? CKShare
    }

    /// Zone-wide share for a trip (or the household / travel-ids zone). Creates it if needed.
    public func share(zoneName: String, title: String) async throws -> CKShare {
        start()
        if let existing = await existingShare(zoneName: zoneName) { return existing }
        try await privateEngine?.sendChanges()
        let share = CKShare(recordZoneID: CKRecordZone.ID(zoneName: zoneName, ownerName: CKCurrentUserDefaultName))
        share[CKShare.SystemFieldKey.title] = title
        share.publicPermission = .none
        let result = try await ckContainer.privateCloudDatabase.modifyRecords(saving: [share], deleting: [])
        if let saved = result.saveResults[share.recordID] { _ = try saved.get() }
        updateZone(zoneName) { $0.isShared = true }
        return share
    }

    public var container: CKContainer { ckContainer }

    /// Owner: removes every participant.
    public func stopSharing(zoneName: String) async {
        _ = try? await ckContainer.privateCloudDatabase.modifyRecords(saving: [], deleting: [shareRecordID(zoneName)])
        updateZone(zoneName) {
            $0.isShared = false
            $0.participantNames = []
        }
    }

    /// Participant: leaves the share and removes the local copy.
    public func leave(zoneName: String) async {
        _ = try? await ckContainer.sharedCloudDatabase.modifyRecords(saving: [], deleting: [shareRecordID(zoneName)])
        removeLocalZone(zoneName)
        _ = try? repository.save(isLocalEdit: false)
    }

    public func accept(_ metadata: CKShare.Metadata) async {
        start()
        do {
            _ = try await ckContainer.accept(metadata)
            let zoneID = metadata.share.recordID.zoneID
            let permission: ZoneInfo.Permission = metadata.participantPermission == .readOnly ? .readOnly : .readWrite
            meta.setZone(ZoneInfo(zoneName: zoneID.zoneName, ownerName: zoneID.ownerName, isShared: true,
                                  permission: permission, participantNames: participantNames(metadata.share)))
            zoneRevision += 1
            try await sharedEngine?.fetchChanges()
        } catch {
            status = SyncStatus(state: .error(error.localizedDescription), lastSync: status.lastSync)
        }
    }

    /// Refreshes participants and my permission for a zone.
    public func refreshShare(zoneName: String) async {
        let share = await existingShare(zoneName: zoneName)
        updateZone(zoneName) { info in
            info.isShared = share != nil
            info.participantNames = share.map(participantNames) ?? []
            if !info.isOwnedByMe, let permission = share?.currentUserParticipant?.permission {
                info.permission = permission == .readWrite ? .readWrite : .readOnly
            }
        }
    }

    private func participantNames(_ share: CKShare) -> [String] {
        share.participants.compactMap { participant in
            guard participant.role != .owner || share.currentUserParticipant != participant else { return nil }
            guard let components = participant.userIdentity.nameComponents else { return nil }
            return PersonNameComponentsFormatter.localizedString(from: components, style: .default)
        }
    }

    private func updateZone(_ zoneName: String, _ change: (inout ZoneInfo) -> Void) {
        var info = meta.zone(zoneName) ?? ZoneInfo(zoneName: zoneName, ownerName: CKCurrentUserDefaultName, isShared: false, permission: .owner, participantNames: [])
        change(&info)
        meta.setZone(info)
        zoneRevision += 1
    }

    // MARK: Applying remote changes

    private func removeLocalZone(_ zoneName: String) {
        if case .trip(let id) = SyncZone(zoneName: zoneName) {
            let descriptor = FetchDescriptor<Trip>(predicate: #Predicate { $0.id == id })
            for trip in (try? context.fetch(descriptor)) ?? [] { context.delete(trip) }
        }
        meta.removeZone(zoneName)
        zoneRevision += 1
    }

    private func apply(modifications: [CKRecord], deletions: [(CKRecord.ID, String)], fromShared: Bool, engine: CKSyncEngine) {
        isApplyingRemote = true
        defer { isApplyingRemote = false }

        let ordered = modifications.sorted {
            (SyncRegistry.type(named: $0.recordType)?.order ?? 9) < (SyncRegistry.type(named: $1.recordType)?.order ?? 9)
        }
        for record in ordered {
            let zoneID = record.recordID.zoneID
            guard let zone = SyncZone(zoneName: zoneID.zoneName) else { continue }
            if meta.zone(zoneID.zoneName) == nil || fromShared {
                let existing = meta.zone(zoneID.zoneName)
                meta.setZone(ZoneInfo(
                    zoneName: zoneID.zoneName, ownerName: zoneID.ownerName,
                    isShared: existing?.isShared ?? fromShared,
                    permission: existing?.permission ?? (fromShared ? .readWrite : .owner),
                    participantNames: existing?.participantNames ?? []
                ))
            }
            if let share = record as? CKShare {
                updateZone(zoneID.zoneName) { info in
                    info.isShared = true
                    info.participantNames = participantNames(share)
                    if fromShared, let permission = share.currentUserParticipant?.permission {
                        info.permission = permission == .readWrite ? .readWrite : .readOnly
                    }
                }
                continue
            }
            guard let type = SyncRegistry.type(named: record.recordType), let id = UUID(uuidString: record.recordID.recordName) else { continue }
            if let model = type.fetch(id, context) {
                if RecordMapper.merge(server: record, into: model, cached: meta.cachedRecord(record.recordID)) {
                    engine.state.add(pendingRecordZoneChanges: [.saveRecord(record.recordID)])
                    meta.setPendingType(record.recordType, for: record.recordID)
                }
                model.link(zone: zone, fields: RecordMapper.values(of: record, type: model), context: context)
            } else {
                let model = type.make(id, context)
                RecordMapper.apply(record, to: model)
                model.link(zone: zone, fields: RecordMapper.values(of: record, type: model), context: context)
            }
            meta.cache(record)
        }

        for (recordID, recordType) in deletions {
            guard SyncZone(zoneName: recordID.zoneID.zoneName) != nil,
                  let type = SyncRegistry.type(named: recordType), let id = UUID(uuidString: recordID.recordName),
                  let model = type.fetch(id, context) else { continue }
            context.delete(model)
            meta.removeCache(recordID)
        }

        do {
            try repository.save(isLocalEdit: false)
            status.lastSync = .now
        } catch {
            status = SyncStatus(state: .error(error.localizedDescription), lastSync: status.lastSync)
        }
    }

    private func modelForSend(_ recordID: CKRecord.ID) -> (any SyncMappable)? {
        guard let id = UUID(uuidString: recordID.recordName) else { return nil }
        if let typeName = meta.pendingType(recordID), let type = SyncRegistry.type(named: typeName) {
            return type.fetch(id, context)
        }
        for type in SyncRegistry.all {
            if let model = type.fetch(id, context) { return model }
        }
        return nil
    }

    fileprivate func recordToSend(_ recordID: CKRecord.ID) -> CKRecord? {
        guard let model = modelForSend(recordID) else { return nil }
        return RecordMapper.record(for: model, recordID: recordID, base: meta.cachedRecord(recordID))
    }

    // MARK: Engine events

    fileprivate func handle(_ event: CKSyncEngine.Event, from engine: CKSyncEngine) {
        let fromShared = engine === sharedEngine
        switch event {
        case .stateUpdate(let update):
            saveState(update.stateSerialization, for: engine)

        case .accountChange(let change):
            switch change.changeType {
            case .signOut:
                status = SyncStatus(state: .error(String(localized: "Signed out of iCloud — changes stay on this device.")))
            case .signIn:
                // The engine starts empty for a newly signed-in account, so queue what's already
                // here (trips made before signing in, or before iCloud was available).
                enqueueAllLocalRecords()
                status = SyncStatus(state: .idle, lastSync: status.lastSync)
            case .switchAccounts:
                // Different iCloud account: forget sync bookkeeping; local data stays on this device.
                meta.reset()
                try? FileManager.default.removeItem(at: stateURL("private"))
                try? FileManager.default.removeItem(at: stateURL("shared"))
                privateEngine = nil
                sharedEngine = nil
                start()
            default:
                status = SyncStatus(state: .idle, lastSync: status.lastSync)
            }

        case .fetchedDatabaseChanges(let changes):
            for deletion in changes.deletions where deletion.zoneID.zoneName.hasPrefix(SyncZone.prefix) {
                // Owner deleted the trip or stopped sharing, or I left on another device.
                removeLocalZone(deletion.zoneID.zoneName)
            }
            if !changes.deletions.isEmpty {
                isApplyingRemote = true
                _ = try? repository.save(isLocalEdit: false)
                isApplyingRemote = false
            }

        case .fetchedRecordZoneChanges(let changes):
            apply(modifications: changes.modifications.map(\.record),
                  deletions: changes.deletions.map { ($0.recordID, $0.recordType) },
                  fromShared: fromShared, engine: engine)

        case .sentRecordZoneChanges(let sent):
            for record in sent.savedRecords {
                meta.cache(record)
            }
            for failure in sent.failedRecordSaves {
                let recordID = failure.record.recordID
                switch failure.error.code {
                case .serverRecordChanged:
                    if let server = failure.error.serverRecord, let model = modelForSend(recordID) {
                        isApplyingRemote = true
                        let localWon = RecordMapper.merge(server: server, into: model, cached: meta.cachedRecord(recordID))
                        meta.cache(server)
                        _ = try? repository.save(isLocalEdit: false)
                        isApplyingRemote = false
                        if localWon { engine.state.add(pendingRecordZoneChanges: [.saveRecord(recordID)]) }
                    }
                case .zoneNotFound where engine === privateEngine:
                    engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: recordID.zoneID))])
                    meta.removeCache(recordID)
                    engine.state.add(pendingRecordZoneChanges: [.saveRecord(recordID)])
                case .unknownItem:
                    meta.removeCache(recordID)
                    engine.state.add(pendingRecordZoneChanges: [.saveRecord(recordID)])
                case .networkFailure, .networkUnavailable, .zoneBusy, .serviceUnavailable, .notAuthenticated,
                     .operationCancelled, .requestRateLimited:
                    break
                default:
                    status = SyncStatus(state: .error(failure.error.localizedDescription), lastSync: status.lastSync)
                }
            }
            if sent.failedRecordSaves.isEmpty, !sent.savedRecords.isEmpty {
                status = SyncStatus(state: .idle, lastSync: .now)
            }

        case .sentDatabaseChanges(let sent):
            for failure in sent.failedZoneSaves {
                status = SyncStatus(state: .error(failure.error.localizedDescription), lastSync: status.lastSync)
            }

        default:
            break
        }
    }

    fileprivate func nextBatch(_ context: CKSyncEngine.SendChangesContext, from engine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
        let scope = context.options.scope
        let pending = engine.state.pendingRecordZoneChanges.filter { scope.contains($0) }
        guard !pending.isEmpty else { return nil }
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: pending) { recordID in
            if let record = await self.recordToSend(recordID) { return record }
            // Deleted since it was queued. Drop it, or the engine keeps asking for it.
            engine.state.remove(pendingRecordZoneChanges: [.saveRecord(recordID)])
            return nil
        }
    }
}

extension CloudSyncService: CKSyncEngineDelegate {
    nonisolated public func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        await handle(event, from: syncEngine)
    }

    nonisolated public func nextRecordZoneChangeBatch(_ context: CKSyncEngine.SendChangesContext, syncEngine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
        await nextBatch(context, from: syncEngine)
    }
}

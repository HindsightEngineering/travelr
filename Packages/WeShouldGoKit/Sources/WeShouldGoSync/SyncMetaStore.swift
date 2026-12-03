import CloudKit
import Foundation

/// What this device knows about a zone (owner, sharing, my permission).
public struct ZoneInfo: Codable, Hashable, Sendable {
    public enum Permission: String, Codable, Sendable { case owner, readWrite, readOnly }

    public var zoneName: String
    /// `CKCurrentUserDefaultName` for my zones, the owner's record name for zones shared with me.
    public var ownerName: String
    public var isShared: Bool
    public var permission: Permission
    public var participantNames: [String]

    public var isOwnedByMe: Bool { ownerName == CKCurrentUserDefaultName }
}

/// Local sync bookkeeping (device-only): last server copy of each record (for change tags and
/// field-level merge), record types of pending sends, and zone info. Stored as one JSON file.
@MainActor
final class SyncMetaStore {
    private struct File: Codable {
        var records: [String: Data] = [:]
        var pendingTypes: [String: String] = [:]
        var zones: [String: ZoneInfo] = [:]
        var createdZones: Set<String> = []
    }

    private var file = File()
    private let url: URL
    private var saveTask: Task<Void, Never>?

    init(folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        url = folder.appending(path: "sync-meta.json")
        if let data = try? Data(contentsOf: url), let decoded = try? JSONDecoder().decode(File.self, from: data) {
            file = decoded
        }
    }

    static func key(_ id: CKRecord.ID) -> String { "\(id.zoneID.zoneName)/\(id.recordName)" }

    func cachedRecord(_ id: CKRecord.ID) -> CKRecord? {
        RecordMapper.unarchive(file.records[Self.key(id)])
    }

    func cache(_ record: CKRecord) {
        file.records[Self.key(record.recordID)] = RecordMapper.archive(record)
        scheduleSave()
    }

    func removeCache(_ id: CKRecord.ID) {
        file.records[Self.key(id)] = nil
        file.pendingTypes[Self.key(id)] = nil
        scheduleSave()
    }

    func removeZone(_ zoneName: String) {
        file.records = file.records.filter { !$0.key.hasPrefix("\(zoneName)/") }
        file.pendingTypes = file.pendingTypes.filter { !$0.key.hasPrefix("\(zoneName)/") }
        file.zones[zoneName] = nil
        file.createdZones.remove(zoneName)
        scheduleSave()
    }

    func setPendingType(_ type: String, for id: CKRecord.ID) {
        file.pendingTypes[Self.key(id)] = type
        scheduleSave()
    }

    func pendingType(_ id: CKRecord.ID) -> String? {
        file.pendingTypes[Self.key(id)]
    }

    var zones: [String: ZoneInfo] { file.zones }

    func zone(_ name: String) -> ZoneInfo? { file.zones[name] }

    func setZone(_ info: ZoneInfo) {
        guard file.zones[info.zoneName] != info else { return }
        file.zones[info.zoneName] = info
        scheduleSave()
    }

    func isZoneCreated(_ name: String) -> Bool { file.createdZones.contains(name) }

    func markZoneCreated(_ name: String) {
        file.createdZones.insert(name)
        scheduleSave()
    }

    func reset() {
        file = File()
        try? FileManager.default.removeItem(at: url)
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    func flush() {
        guard let data = try? JSONEncoder().encode(file) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

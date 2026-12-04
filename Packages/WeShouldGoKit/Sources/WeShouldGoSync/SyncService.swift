import Foundation
import WeShouldGoDomain

/// What Settings shows about iCloud sync (spec §5.5).
public struct SyncStatus: Sendable, Equatable {
    public enum State: Sendable, Equatable {
        case localOnly
        case idle
        case syncing
        case error(String)
    }

    public var state: State
    public var lastSync: Date?

    public init(state: State, lastSync: Date? = nil) {
        self.state = state
        self.lastSync = lastSync
    }
}

/// The app talks to sync only through this protocol, so the Phase 0 stack choice stays swappable.
@MainActor
public protocol SyncService: AnyObject {
    var status: SyncStatus { get }
    func start()
    /// Called by the repository observer after every local save.
    func recordsChanged(_ summary: SaveSummary)
    func syncNow() async
}

/// Phase 1: no sync, everything stays on device. Replaced in Phase 2.
@MainActor
public final class LocalOnlySyncService: SyncService {
    public private(set) var status = SyncStatus(state: .localOnly)

    public init() {}

    public func start() {}
    public func recordsChanged(_ summary: SaveSummary) {}
    public func syncNow() async {}
}

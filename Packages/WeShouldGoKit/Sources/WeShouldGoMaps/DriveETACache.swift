import Foundation

/// Cache key for a drive estimate between two coordinates (rounded so tiny moves still hit).
public struct DriveRouteKey: Hashable, Codable, Sendable {
    public var fromLatitude: Double
    public var fromLongitude: Double
    public var toLatitude: Double
    public var toLongitude: Double

    /// Rounds to ~100 m.
    public init(fromLatitude: Double, fromLongitude: Double, toLatitude: Double, toLongitude: Double) {
        func round(_ value: Double) -> Double { (value * 1000).rounded() / 1000 }
        self.fromLatitude = round(fromLatitude)
        self.fromLongitude = round(fromLongitude)
        self.toLatitude = round(toLatitude)
        self.toLongitude = round(toLongitude)
    }
}

public struct DriveEstimate: Codable, Sendable, Equatable {
    public var durationSeconds: Double
    public var distanceMeters: Double
    public var computedAt: Date

    public init(durationSeconds: Double, distanceMeters: Double, computedAt: Date = .now) {
        self.durationSeconds = durationSeconds
        self.distanceMeters = distanceMeters
        self.computedAt = computedAt
    }
}

/// In-memory ETA cache so MapKit isn't asked twice for the same route (spec §6.3 rate limits).
public actor DriveETACache {
    private var entries: [DriveRouteKey: DriveEstimate] = [:]
    private let maxAge: TimeInterval

    public init(maxAge: TimeInterval = 7 * 24 * 3600) {
        self.maxAge = maxAge
    }

    public func estimate(for key: DriveRouteKey, now: Date = .now) -> DriveEstimate? {
        guard let entry = entries[key], now.timeIntervalSince(entry.computedAt) < maxAge else { return nil }
        return entry
    }

    public func store(_ estimate: DriveEstimate, for key: DriveRouteKey) {
        entries[key] = estimate
    }
}

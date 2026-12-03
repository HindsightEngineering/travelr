import Foundation
import SwiftData
import WeShouldGoDomain
import WeShouldGoMaps

/// Keeps drive legs' computed time/distance current (spec §6.3).
/// Debounced after local edits, skips sync saves, and only calls MapKit when a leg's
/// endpoints or planned stops actually changed.
@MainActor
final class DriveTimeCoordinator: RepositoryObserver {
    private unowned let app: AppModel
    private let cache = DriveETACache()
    private var pendingTripIDs = Set<UUID>()
    private var debounceTask: Task<Void, Never>?
    private(set) var isComputing = false

    init(app: AppModel) {
        self.app = app
    }

    func repositoryDidSave(_ summary: SaveSummary) {
        guard summary.isLocalEdit, !summary.changedTripIDs.isEmpty else { return }
        pendingTripIDs.formUnion(summary.changedTripIDs)
        debounceTask?.cancel()
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            await self?.flush()
        }
    }

    private func flush() async {
        let ids = pendingTripIDs
        pendingTripIDs.removeAll()
        for id in ids {
            if let trip = app.trip(id: id) { await recompute(trip, force: false) }
        }
    }

    /// Recomputes drive legs for a trip. `force` ignores the cached route key ("Recalculate" button).
    func recompute(_ trip: Trip, force: Bool) async {
        isComputing = true
        defer { isComputing = false }
        let home = app.repository.householdSettings()
        var changed = false
        let legs = trip.orderedTransports
        for (index, leg) in legs.enumerated() where leg.kind == .drive {
            guard let points = Self.routePoints(for: leg, index: index, legs: legs, trip: trip, home: home) else { continue }
            let key = DriveTimeService.routeKey(points)
            guard force || leg.computedRouteKey != key || leg.computedDurationSeconds == nil else { continue }
            do {
                let estimate = try await DriveTimeService.estimate(through: points, cache: cache)
                leg.computedDurationSeconds = estimate.durationSeconds
                leg.computedDistanceMeters = estimate.distanceMeters
                leg.computedAt = .now
                leg.computedRouteKey = key
                changed = true
            } catch {
                // Offline or no route: keep the last estimate; the manual override still works.
                continue
            }
        }
        if changed { app.repository.trySave() }
    }

    /// Origin → planned stops anchored to the leg (by route order) → destination.
    /// The first leg starts from home when its origin has no coordinate.
    static func routePoints(for leg: Transport, index: Int, legs: [Transport], trip: Trip, home: HouseholdSettings) -> [WeShouldGoMaps.Coordinate]? {
        func coordinate(_ place: PlaceRef) -> WeShouldGoMaps.Coordinate? {
            guard let lat = place.latitude, let lon = place.longitude else { return nil }
            return WeShouldGoMaps.Coordinate(latitude: lat, longitude: lon)
        }
        var origin = coordinate(leg.departPlace)
        if origin == nil, index > 0 { origin = coordinate(legs[index - 1].arrivePlace) }
        if origin == nil, index == 0, let lat = home.homeLatitude, let lon = home.homeLongitude {
            origin = WeShouldGoMaps.Coordinate(latitude: lat, longitude: lon)
        }
        guard let origin, let destination = coordinate(leg.arrivePlace) else { return nil }

        // "Make it a stop" adds the place as a waypoint; options never change drive time.
        let stops = trip.places
            .filter { $0.anchorTransportID == leg.id && $0.status == .planned }
            .sorted { ($0.routeMile ?? 0, $0.orderInDay) < ($1.routeMile ?? 0, $1.orderInDay) }
            .compactMap { place -> WeShouldGoMaps.Coordinate? in
                guard let lat = place.latitude, let lon = place.longitude else { return nil }
                return WeShouldGoMaps.Coordinate(latitude: lat, longitude: lon)
            }
        return [origin] + stops + [destination]
    }
}

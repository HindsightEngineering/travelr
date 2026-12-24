import Foundation
import WeShouldGoDomain
#if os(iOS)
import ActivityKit

/// Drive-day Live Activity (spec §6.9). Flights use Wallet's own Live Activity instead.
///
/// ⚠️ Mirrored in `WeShouldGoWidgets/SharedSnapshot.swift` — keep in sync.
nonisolated struct DriveActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var nextStop: String
        var eta: Date
        var nextOption: String?
    }

    var legTitle: String
    var tripTitle: String
}

@MainActor
enum DriveLiveActivity {
    static func state(for leg: Transport) -> DriveActivityAttributes.ContentState? {
        guard let depart = leg.departAt, let arrive = leg.effectiveArriveAt ?? leg.departAt?.addingTimeInterval(leg.effectiveDriveDuration ?? 3600) else { return nil }
        let stops = (leg.trip?.places ?? [])
            .filter { $0.anchorTransportID == leg.id && $0.status == .planned && ($0.etaAtPlace ?? .distantPast) > .now }
            .sorted { ($0.etaAtPlace ?? .distantFuture) < ($1.etaAtPlace ?? .distantFuture) }
        let options = (leg.trip?.places ?? [])
            .filter { $0.anchorTransportID == leg.id && $0.status == .option && ($0.etaAtPlace ?? .distantPast) > .now }
            .sorted { ($0.etaAtPlace ?? .distantFuture) < ($1.etaAtPlace ?? .distantFuture) }
        let next = stops.first
        _ = depart
        return DriveActivityAttributes.ContentState(
            nextStop: next?.name ?? (leg.arrivePlace.name.isEmpty ? String(localized: "Destination") : leg.arrivePlace.name),
            eta: next?.etaAtPlace ?? arrive,
            nextOption: options.first.map { "\($0.name)" }
        )
    }

    static func start(for leg: Transport) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled, let state = state(for: leg) else { return }
        let attributes = DriveActivityAttributes(legTitle: leg.displayTitle, tripTitle: leg.trip?.title ?? "")
        _ = try? Activity.request(attributes: attributes, content: .init(state: state, staleDate: state.eta.addingTimeInterval(3600)))
    }

    static func isRunning(for leg: Transport) -> Bool {
        Activity<DriveActivityAttributes>.activities.contains { $0.attributes.legTitle == leg.displayTitle }
    }

    /// Starts automatically when the app is open around a drive leg's departure.
    static func autoStartIfDue(trips: [Trip], now: Date = .now) {
        let active = trips.filter { $0.status == .planning || $0.status == .booked }
        for leg in active.flatMap(\.transports) where leg.kind == .drive {
            guard let depart = leg.departAt, abs(depart.timeIntervalSince(now)) < 30 * 60, !isRunning(for: leg) else { continue }
            start(for: leg)
        }
    }

    /// Clears drives that arrived a while ago, so they don't sit on the Lock Screen.
    static func endFinished(now: Date = .now) async {
        for activity in Activity<DriveActivityAttributes>.activities {
            guard let stale = activity.content.staleDate, stale < now else { continue }
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}
#endif

import Foundation

/// Small precomputed snapshot that widgets, Live Activities and (Phase 4) the Watch read instead
/// of the store (spec §6.9). Never contains Travel ID numbers, comfort data, email content or
/// personal calendar events.
///
/// ⚠️ The widget extension decodes this with a mirrored copy (`WeShouldGoWidgets/SharedSnapshot.swift`).
/// Keep field names in sync and bump `version` on breaking changes.
public struct WidgetSnapshot: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public struct TripSummary: Codable, Equatable, Sendable {
        public var id: UUID
        public var title: String
        public var destination: String
        /// Floating dates (midnight UTC).
        public var startDate: Date
        public var endDate: Date
        public var isInProgress: Bool
        public var coverThumbnail: Data?
    }

    public struct Entry: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var title: String
        public var symbol: String
        public var start: Date?
        public var end: Date?
        public var timeZoneID: String
    }

    public struct PackingItem: Codable, Equatable, Sendable, Identifiable {
        public var id: UUID
        public var name: String
        public var isPacked: Bool
    }

    public struct Packing: Codable, Equatable, Sendable {
        public var tripTitle: String
        public var listName: String
        public var packed: Int
        public var total: Int
        public var items: [PackingItem]
    }

    public struct Stats: Codable, Equatable, Sendable {
        public var year: Int
        public var flightSeconds: Double
        public var driveSeconds: Double
    }

    public var version: Int
    public var generatedAt: Date
    public var nextTrip: TripSummary?
    public var todayTripTitle: String?
    /// The next 14 days of entries for active and upcoming trips (for "me").
    public var upcomingEntries: [Entry]
    public var packing: Packing?
    public var stats: Stats?

    /// Which widget kinds need reloading when going from `old` to `self`.
    public func changedKinds(from old: WidgetSnapshot?) -> Set<String> {
        guard let old else { return Self.allKinds }
        var kinds = Set<String>()
        if old.nextTrip != nextTrip { kinds.insert("Countdown") }
        if old.upcomingEntries != upcomingEntries || old.todayTripTitle != todayTripTitle { kinds.insert("TodayPlan") }
        if old.packing != packing { kinds.insert("Packing") }
        if old.stats != stats { kinds.insert("TravelStats") }
        return kinds
    }

    public static let allKinds: Set<String> = ["Countdown", "TodayPlan", "Packing", "TravelStats"]
}

public enum WidgetSnapshotBuilder {
    public static func make(
        trips: [Trip], me: UUID?, airports: [String: AirportInfo], now: Date = .now, symbol: (TimelineEntryKind) -> String
    ) -> WidgetSnapshot {
        let today = LocalDate.today(now: now)
        let active = trips
            .filter { $0.status != .cancelled && $0.status != .completed && $0.status != .idea }
            .filter { ($0.end ?? $0.start).map { $0 >= today } ?? false }
            .sorted { ($0.startDate ?? .distantFuture) < ($1.startDate ?? .distantFuture) }
        let filter: PeopleFilter = me.map(PeopleFilter.traveler) ?? .everyone

        let next = active.first.flatMap { trip -> WidgetSnapshot.TripSummary? in
            guard let start = trip.start, let end = trip.end ?? trip.start else { return nil }
            return WidgetSnapshot.TripSummary(
                id: trip.id, title: trip.title, destination: trip.destinationName,
                startDate: start.floatingDate, endDate: end.floatingDate,
                isInProgress: trip.isInProgress(today: today), coverThumbnail: trip.coverThumbnailData
            )
        }

        let horizon = now.addingTimeInterval(14 * 24 * 3600)
        let entries = active.flatMap { $0.allTimelineEntries() }
            .filter { filter.includes($0) }
            .compactMap { entry -> WidgetSnapshot.Entry? in
                guard let start = entry.start, (entry.end ?? start) >= now, start <= horizon else { return nil }
                return WidgetSnapshot.Entry(id: entry.id, title: entry.title, symbol: symbol(entry.kind),
                                            start: start, end: entry.end, timeZoneID: entry.timeZoneID)
            }
            .sorted { ($0.start ?? .distantFuture) < ($1.start ?? .distantFuture) }
            .prefix(40)

        // Packing for the soonest trip: my list if I have one, else the family list.
        let packing = active.first.flatMap { trip -> WidgetSnapshot.Packing? in
            let lists = trip.packingLists
            guard let list = lists.first(where: { $0.travelerID != nil && $0.travelerID == me }) ?? lists.first(where: { $0.travelerID == nil }) ?? lists.first else { return nil }
            let items = list.sortedItems
            let shown = (items.filter { !$0.isPacked } + items.filter(\.isPacked)).prefix(8)
            return WidgetSnapshot.Packing(
                tripTitle: trip.title, listName: list.name, packed: list.packedCount, total: items.count,
                items: shown.map { WidgetSnapshot.PackingItem(id: $0.id, name: $0.name, isPacked: $0.isPacked) }
            )
        }

        let year = Calendar.current.component(.year, from: now)
        let yearStats = TravelStatsCalculator.year(year, trips: trips, airports: airports, traveler: me, today: today)

        return WidgetSnapshot(
            version: WidgetSnapshot.currentVersion, generatedAt: now, nextTrip: next,
            todayTripTitle: active.first(where: { $0.isInProgress(today: today) })?.title,
            upcomingEntries: Array(entries), packing: packing,
            stats: WidgetSnapshot.Stats(year: year, flightSeconds: yearStats.total.flightSeconds, driveSeconds: yearStats.total.driveSeconds)
        )
    }
}

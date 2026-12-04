import Foundation

/// Whose plan to show (spec §6.22).
public enum PeopleFilter: Hashable, Sendable {
    case everyone
    case traveler(UUID)

    public func includes(_ entry: TimelineEntry) -> Bool {
        switch self {
        case .everyone: true
        case .traveler(let id): entry.includes(id)
        }
    }
}

public enum TimelineOverlayKind: String, Sendable {
    case nap, bedtime
}

/// A shaded band (nap or bedtime) drawn behind the timeline, never an entry itself.
public struct TimelineOverlay: Hashable, Sendable, Identifiable {
    public var kind: TimelineOverlayKind
    public var travelerID: UUID
    public var travelerName: String
    public var interval: DateInterval
    public var timeZoneID: String

    public var id: String { "\(kind.rawValue)-\(travelerID)-\(interval.start.timeIntervalSince1970)" }
}

public struct TimelineDay: Hashable, Sendable, Identifiable {
    public var key: TimelineDayKey
    /// Untimed entries first (in their manual order), then timed entries by start instant.
    public var entries: [TimelineEntry]
    public var overlays: [TimelineOverlay]

    public var id: TimelineDayKey { key }

    public var date: LocalDate? {
        if case .date(let date) = key { return date }
        return nil
    }
}

/// The one function that turns a trip's records into a day-by-day plan.
public enum TimelineBuilder {
    /// - Parameters:
    ///   - entries: every entry for the trip (see `Trip.allTimelineEntries()`).
    ///   - filter: whose plan to show.
    ///   - tripRange: when set, every day in the range appears, even with no entries.
    ///   - children: kids on the trip; their nap/bedtime windows become overlays on dated days.
    ///   - overlayTimeZoneID: wall-clock zone for nap windows (the trip's time zone).
    public static func build(
        entries: [TimelineEntry],
        filter: PeopleFilter = .everyone,
        tripRange: ClosedRange<LocalDate>? = nil,
        children: [TravelerInfo] = [],
        overlayTimeZoneID: String = TimeZone.current.identifier
    ) -> [TimelineDay] {
        var byDay: [TimelineDayKey: [TimelineEntry]] = [:]
        for entry in entries where filter.includes(entry) {
            guard let key = entry.dayKey else { continue }
            byDay[key, default: []].append(entry)
        }
        if let tripRange {
            var day = tripRange.lowerBound
            while day <= tripRange.upperBound {
                byDay[.date(day), default: []] += []
                day = day.adding(days: 1)
            }
        }

        let overlayZone = TimeZone.resolved(overlayTimeZoneID)
        let shownChildren = children.filter { child in
            switch filter {
            case .everyone: true
            case .traveler(let id): child.id == id
            }
        }

        return byDay.keys.sorted().map { key in
            let dayEntries = (byDay[key] ?? []).sorted(by: entryOrder)
            var overlays: [TimelineOverlay] = []
            if case .date(let date) = key {
                overlays = shownChildren.flatMap { overlaysFor($0, on: date, timeZone: overlayZone, zoneID: overlayTimeZoneID) }
            }
            return TimelineDay(key: key, entries: dayEntries, overlays: overlays)
        }
    }

    static func overlaysFor(_ child: TravelerInfo, on date: LocalDate, timeZone: TimeZone, zoneID: String) -> [TimelineOverlay] {
        guard child.isChild(on: date) else { return [] }
        var overlays = child.napWindows.map { window in
            TimelineOverlay(
                kind: .nap, travelerID: child.id, travelerName: child.name,
                interval: window.interval(on: date, in: timeZone), timeZoneID: zoneID
            )
        }
        if let bedtime = child.bedtimeMinutes {
            // Bedtime shades from bedtime to the end of the day.
            let window = TimeWindow(startMinutes: bedtime, endMinutes: 24 * 60 - 1)
            overlays.append(TimelineOverlay(
                kind: .bedtime, travelerID: child.id, travelerName: child.name,
                interval: window.interval(on: date, in: timeZone), timeZoneID: zoneID
            ))
        }
        return overlays
    }

    /// Untimed first (manual order), then by start instant, then a stable tiebreak.
    static func entryOrder(_ a: TimelineEntry, _ b: TimelineEntry) -> Bool {
        switch (a.start, b.start) {
        case (nil, nil):
            return (a.orderInDay, a.title, a.id) < (b.orderInDay, b.title, b.id)
        case (nil, _):
            return true
        case (_, nil):
            return false
        case let (aStart?, bStart?):
            if aStart != bStart { return aStart < bStart }
            return (a.orderInDay, a.id) < (b.orderInDay, b.id)
        }
    }

    /// The next entry that hasn't finished yet, for "Next up" cards, widgets and the Watch.
    public static func nextUp(in entries: [TimelineEntry], after now: Date, filter: PeopleFilter = .everyone) -> TimelineEntry? {
        entries
            .filter { filter.includes($0) }
            .compactMap { entry -> (TimelineEntry, Date)? in
                guard let start = entry.start else { return nil }
                let end = entry.end ?? start
                return end >= now ? (entry, start) : nil
            }
            .min { $0.1 < $1.1 }?
            .0
    }
}

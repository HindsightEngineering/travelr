import Foundation

public enum TimelineEntryKind: String, Codable, CaseIterable, Sendable {
    case flight, drive, train, ferry, otherTransport, checkIn, checkOut, stop, activity

    public init(_ transport: TransportKind) {
        switch transport {
        case .flight: self = .flight
        case .drive: self = .drive
        case .train: self = .train
        case .ferry: self = .ferry
        case .other: self = .otherTransport
        }
    }

    public var isTransport: Bool {
        switch self {
        case .flight, .drive, .train, .ferry, .otherTransport: true
        default: false
        }
    }

    /// Check-in/out are moments, not spans: they never create overlap warnings.
    public var isPointInTime: Bool { self == .checkIn || self == .checkOut }
}

/// The day an entry belongs to. Relative days are used only when the trip has no dates yet.
public enum TimelineDayKey: Hashable, Comparable, Sendable {
    case date(LocalDate)
    case relative(Int)

    public static func < (lhs: TimelineDayKey, rhs: TimelineDayKey) -> Bool {
        switch (lhs, rhs) {
        case let (.date(a), .date(b)): a < b
        case let (.relative(a), .relative(b)): a < b
        case (.date, .relative): true
        case (.relative, .date): false
        }
    }
}

/// One row on the merged day-by-day timeline. Built from transports, stays, planned places and
/// itinerary items; consumed by the Plan view, widgets, PDF export, Siri and the Watch.
public struct TimelineEntry: Identifiable, Hashable, Sendable {
    public var id: String
    /// The model record this came from.
    public var sourceID: UUID
    public var kind: TimelineEntryKind
    public var title: String
    public var subtitle: String?
    /// nil = anytime that day.
    public var start: Date?
    public var end: Date?
    /// Display time zone of the start.
    public var timeZoneID: String
    /// Display time zone of the end, when different (flights).
    public var endTimeZoneID: String?
    /// Required for untimed entries; derived from `start` otherwise.
    public var day: TimelineDayKey?
    /// Empty = everyone on the trip.
    public var assigneeIDs: [UUID]
    public var responsibleID: UUID?
    public var isMustDo: Bool
    /// Order among untimed entries of the same day.
    public var orderInDay: Int
    public var splitGroupID: UUID?

    public init(
        id: String, sourceID: UUID, kind: TimelineEntryKind, title: String, subtitle: String? = nil,
        start: Date? = nil, end: Date? = nil, timeZoneID: String, endTimeZoneID: String? = nil,
        day: TimelineDayKey? = nil, assigneeIDs: [UUID] = [], responsibleID: UUID? = nil,
        isMustDo: Bool = false, orderInDay: Int = 0, splitGroupID: UUID? = nil
    ) {
        self.id = id
        self.sourceID = sourceID
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.start = start
        self.end = end
        self.timeZoneID = timeZoneID
        self.endTimeZoneID = endTimeZoneID
        self.day = day
        self.assigneeIDs = assigneeIDs
        self.responsibleID = responsibleID
        self.isMustDo = isMustDo
        self.orderInDay = orderInDay
        self.splitGroupID = splitGroupID
    }

    public var timeZone: TimeZone { .resolved(timeZoneID) }

    /// The day this entry is listed under: its start's local date, else its explicit day.
    public var dayKey: TimelineDayKey? {
        if let start { return .date(LocalDate(start, in: timeZone)) }
        return day
    }

    public var interval: DateInterval? {
        guard let start else { return nil }
        return DateInterval(start: start, end: max(start, end ?? start))
    }

    /// Whether `travelerID` takes part, resolving "empty = everyone".
    public func includes(_ travelerID: UUID) -> Bool {
        assigneeIDs.isEmpty || assigneeIDs.contains(travelerID)
    }

    public func resolvedAssignees(tripTravelerIDs: [UUID]) -> [UUID] {
        assigneeIDs.isEmpty ? tripTravelerIDs : assigneeIDs
    }
}

/// Anything that contributes entries to a trip's timeline.
public protocol TimelineEntrySource {
    func timelineEntries(in context: TimelineContext) -> [TimelineEntry]
}

/// What relative-day records need to resolve real dates.
public struct TimelineContext: Sendable {
    public var tripStart: LocalDate?
    public var tripTimeZoneID: String

    public init(tripStart: LocalDate?, tripTimeZoneID: String) {
        self.tripStart = tripStart
        self.tripTimeZoneID = tripTimeZoneID
    }

    /// A trip day plus optional wall-clock minutes → (instant?, day key).
    func resolve(dayIndex: Int, minutes: Int?, timeZoneID: String?) -> (Date?, TimelineDayKey, String) {
        let zoneID = timeZoneID ?? tripTimeZoneID
        guard let tripStart else { return (nil, .relative(dayIndex), zoneID) }
        let day = tripStart.adding(days: dayIndex)
        let instant = minutes.map { day.date(atMinutes: $0, in: .resolved(zoneID)) }
        return (instant, .date(day), zoneID)
    }
}

// MARK: - Model conformances

extension Transport: TimelineEntrySource {
    public func timelineEntries(in context: TimelineContext) -> [TimelineEntry] {
        guard let departAt else { return [] }
        let subtitle: String? = switch kind {
        case .flight: confirmationCode.isEmpty ? nil : "Confirmation \(confirmationCode)"
        case .drive: routeNotes.isEmpty ? nil : routeNotes
        default: nil
        }
        return [TimelineEntry(
            id: "transport-\(id)", sourceID: id, kind: TimelineEntryKind(kind),
            title: displayTitle.isEmpty ? kind.rawValue.capitalized : displayTitle, subtitle: subtitle,
            start: departAt, end: effectiveArriveAt, timeZoneID: departTimeZoneID,
            endTimeZoneID: arriveTimeZoneID == departTimeZoneID ? nil : arriveTimeZoneID,
            assigneeIDs: assigneeIDs, responsibleID: responsibleID, orderInDay: order
        )]
    }
}

extension Lodging: TimelineEntrySource {
    public func timelineEntries(in context: TimelineContext) -> [TimelineEntry] {
        var entries: [TimelineEntry] = []
        if let checkIn {
            entries.append(TimelineEntry(
                id: "lodging-in-\(id)", sourceID: id, kind: .checkIn, title: "Check in · \(name)",
                subtitle: address.isEmpty ? nil : address, start: checkIn, timeZoneID: timeZoneID,
                assigneeIDs: assigneeIDs, responsibleID: responsibleID
            ))
        }
        if let checkOut {
            entries.append(TimelineEntry(
                id: "lodging-out-\(id)", sourceID: id, kind: .checkOut, title: "Check out · \(name)",
                start: checkOut, timeZoneID: timeZoneID, assigneeIDs: assigneeIDs, responsibleID: responsibleID
            ))
        }
        return entries
    }
}

extension Place: TimelineEntrySource {
    /// Only planned stops on a specific day are on the timeline; options never are.
    public func timelineEntries(in context: TimelineContext) -> [TimelineEntry] {
        guard status == .planned || status == .visited, let dayIndex else { return [] }
        let (start, day, zoneID) = context.resolve(dayIndex: dayIndex, minutes: startMinutes, timeZoneID: timeZoneID)
        let end = endMinutes.flatMap { minutes in
            context.resolve(dayIndex: dayIndex, minutes: minutes, timeZoneID: timeZoneID).0
        }
        return [TimelineEntry(
            id: "place-\(id)", sourceID: id, kind: .stop, title: name,
            subtitle: address.isEmpty ? nil : address, start: start, end: end, timeZoneID: zoneID,
            day: day, assigneeIDs: assigneeIDs, responsibleID: responsibleID,
            isMustDo: isMustDo, orderInDay: orderInDay
        )]
    }
}

extension ItineraryItem: TimelineEntrySource {
    public func timelineEntries(in context: TimelineContext) -> [TimelineEntry] {
        let (start, day, zoneID) = context.resolve(dayIndex: dayIndex, minutes: startMinutes, timeZoneID: timeZoneID)
        let end = endMinutes.flatMap { minutes in
            context.resolve(dayIndex: dayIndex, minutes: minutes, timeZoneID: timeZoneID).0
        }
        return [TimelineEntry(
            id: "item-\(id)", sourceID: id, kind: .activity, title: title,
            subtitle: notes.isEmpty ? nil : notes, start: start, end: end, timeZoneID: zoneID, day: day,
            assigneeIDs: assigneeIDs, responsibleID: responsibleID, orderInDay: orderInDay,
            splitGroupID: splitGroupID
        )]
    }
}

extension Trip {
    public var timelineContext: TimelineContext {
        TimelineContext(tripStart: start, tripTimeZoneID: timeZoneID)
    }

    /// Every timeline entry for this trip, unfiltered and unsorted.
    public func allTimelineEntries() -> [TimelineEntry] {
        let context = timelineContext
        let sources: [any TimelineEntrySource] = transports + lodgings + places + itineraryItems
        return sources.flatMap { $0.timelineEntries(in: context) }
    }
}

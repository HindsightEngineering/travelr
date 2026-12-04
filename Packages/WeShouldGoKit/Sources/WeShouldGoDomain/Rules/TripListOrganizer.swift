import Foundation

public enum TripSort: String, CaseIterable, Codable, Sendable {
    case tripDate, dateAdded, dateModified
}

public enum TripListSection: String, CaseIterable, Sendable {
    case upcoming, ideas, past
}

/// Lightweight row data for the trip list (no relationships).
public struct TripListItem: Identifiable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var status: TripStatus
    public var start: LocalDate?
    public var end: LocalDate?
    public var createdAt: Date
    public var modifiedAt: Date

    public init(id: UUID, title: String, status: TripStatus, start: LocalDate?, end: LocalDate?, createdAt: Date, modifiedAt: Date) {
        self.id = id
        self.title = title
        self.status = status
        self.start = start
        self.end = end
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
    }

    public init(_ trip: Trip) {
        self.init(
            id: trip.id, title: trip.title, status: trip.status, start: trip.start, end: trip.end,
            createdAt: trip.createdAt, modifiedAt: trip.modifiedAt
        )
    }

    /// Upcoming = dated and not over (in-progress counts); Past = over, completed or cancelled;
    /// Ideas = no dates yet.
    public func section(today: LocalDate) -> TripListSection {
        if status == .completed || status == .cancelled { return .past }
        guard let start else { return .ideas }
        return (end ?? start) < today ? .past : .upcoming
    }
}

public struct TripListGroup: Identifiable, Hashable, Sendable {
    /// nil when the list is flat (sorted by added/modified).
    public var section: TripListSection?
    public var items: [TripListItem]
    public var id: String { section?.rawValue ?? "all" }
}

public enum TripListOrganizer {
    public static func organize(_ items: [TripListItem], sort: TripSort, ascending: Bool, today: LocalDate) -> [TripListGroup] {
        switch sort {
        case .tripDate:
            let grouped = Dictionary(grouping: items) { $0.section(today: today) }
            return TripListSection.allCases.compactMap { section in
                guard let members = grouped[section], !members.isEmpty else { return nil }
                return TripListGroup(section: section, items: sortedForSection(members, section: section, ascending: ascending))
            }
        case .dateAdded:
            return [TripListGroup(section: nil, items: items.sorted { ordered($0.createdAt, $1.createdAt, ascending, $0, $1) })]
        case .dateModified:
            return [TripListGroup(section: nil, items: items.sorted { ordered($0.modifiedAt, $1.modifiedAt, ascending, $0, $1) })]
        }
    }

    private static func sortedForSection(_ items: [TripListItem], section: TripListSection, ascending: Bool) -> [TripListItem] {
        switch section {
        case .ideas:
            // Undated: newest idea first regardless of direction.
            return items.sorted { ordered($0.createdAt, $1.createdAt, false, $0, $1) }
        case .upcoming:
            return items.sorted { ordered($0.start ?? .init(year: 9999, month: 1, day: 1), $1.start ?? .init(year: 9999, month: 1, day: 1), ascending, $0, $1) }
        case .past:
            // Most recent trip first in the default direction.
            return items.sorted { ordered($0.end ?? $0.start ?? .init(year: 1, month: 1, day: 1), $1.end ?? $1.start ?? .init(year: 1, month: 1, day: 1), !ascending, $0, $1) }
        }
    }

    private static func ordered<T: Comparable>(_ a: T, _ b: T, _ ascending: Bool, _ lhs: TripListItem, _ rhs: TripListItem) -> Bool {
        if a != b { return ascending ? a < b : a > b }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}

/// "in 23 days", "Day 3 of 7" … formatted by the app.
public enum TripCountdown: Hashable, Sendable {
    case none
    case inDays(Int)
    case tomorrow
    case today
    case inProgress(day: Int, of: Int)
    case ended

    public init(start: LocalDate?, end: LocalDate?, today: LocalDate) {
        guard let start else { self = .none; return }
        let end = end ?? start
        let until = today.days(until: start)
        if today > end {
            self = .ended
        } else if until > 1 {
            self = .inDays(until)
        } else if until == 1 {
            self = .tomorrow
        } else if until == 0, start == end {
            self = .today
        } else {
            self = .inProgress(day: start.days(until: today) + 1, of: start.days(until: end) + 1)
        }
    }
}

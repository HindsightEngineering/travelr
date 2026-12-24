import Foundation

/// Who's-doing-what warnings (spec §6.22). Shown as badges, never blockers.
public struct AssignmentWarning: Hashable, Sendable, Identifiable {
    public enum Kind: Hashable, Sendable {
        /// The traveler is in two overlapping entries.
        case overlap(travelerID: UUID, otherEntryID: String)
        /// A child is in an entry with no adult.
        case childWithoutAdult(childID: UUID)
        /// The entry overlaps a child's nap.
        case napOverlap(childID: UUID)
        /// Positive hint: a drive during a car-napper's nap.
        case napDuringDrive(childID: UUID)
        /// A drive leg with no driver.
        case noDriver
    }

    public var entryID: String
    public var kind: Kind
    public var message: String

    public var id: String { "\(entryID)-\(kind)" }

    public var isPositive: Bool {
        if case .napDuringDrive = kind { return true }
        return false
    }
}

public enum AssignmentChecker {
    public static func warnings(
        entries: [TimelineEntry],
        travelers: [TravelerInfo],
        tripTravelerIDs: [UUID],
        napTimeZoneID: String
    ) -> [AssignmentWarning] {
        let byID = Dictionary(travelers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var warnings: [AssignmentWarning] = []

        for entry in entries {
            let people = entry.resolvedAssignees(tripTravelerIDs: tripTravelerIDs).compactMap { byID[$0] }
            let day = entry.dayKey.flatMap { key -> LocalDate? in
                if case .date(let date) = key { return date }
                return nil
            }

            if entry.kind == .drive, entry.responsibleID == nil {
                warnings.append(AssignmentWarning(entryID: entry.id, kind: .noDriver, message: "No driver assigned"))
            }

            if let day {
                let children = people.filter { $0.isChild(on: day) }
                if !children.isEmpty, !people.contains(where: { !$0.isChild(on: day) }) {
                    for child in children {
                        warnings.append(AssignmentWarning(
                            entryID: entry.id, kind: .childWithoutAdult(childID: child.id),
                            message: "\(child.name) has no adult with them"
                        ))
                    }
                }

                if let interval = entry.interval, interval.duration > 0 {
                    let zone = TimeZone.resolved(napTimeZoneID)
                    for child in children {
                        let overlapsNap = child.napWindows.contains { window in
                            window.interval(on: day, in: zone).intersects(interval)
                        }
                        guard overlapsNap else { continue }
                        if entry.kind == .drive, child.isCarNapper {
                            warnings.append(AssignmentWarning(
                                entryID: entry.id, kind: .napDuringDrive(childID: child.id),
                                message: "During \(child.name)'s nap — good time to drive"
                            ))
                        } else {
                            warnings.append(AssignmentWarning(
                                entryID: entry.id, kind: .napOverlap(childID: child.id),
                                message: "Overlaps \(child.name)'s nap"
                            ))
                        }
                    }
                }
            }
        }

        warnings += overlapWarnings(entries: entries, travelers: travelers, tripTravelerIDs: tripTravelerIDs)
        return warnings
    }

    /// A traveler can't be in two places at once. Point-in-time entries (check-in/out) are exempt.
    static func overlapWarnings(entries: [TimelineEntry], travelers: [TravelerInfo], tripTravelerIDs: [UUID]) -> [AssignmentWarning] {
        let spans = entries.filter { !$0.kind.isPointInTime && ($0.interval?.duration ?? 0) > 0 }
        var warnings: [AssignmentWarning] = []
        for traveler in travelers where tripTravelerIDs.contains(traveler.id) {
            let mine = spans
                .filter { $0.resolvedAssignees(tripTravelerIDs: tripTravelerIDs).contains(traveler.id) }
                .sorted { ($0.start ?? .distantPast) < ($1.start ?? .distantPast) }
            for (index, entry) in mine.enumerated() {
                guard let interval = entry.interval else { continue }
                for other in mine[(index + 1)...] {
                    guard let otherInterval = other.interval else { continue }
                    if otherInterval.start >= interval.end { break }
                    let message = "\(traveler.name) is also in “\(other.title)”"
                    warnings.append(AssignmentWarning(
                        entryID: entry.id, kind: .overlap(travelerID: traveler.id, otherEntryID: other.id), message: message
                    ))
                    warnings.append(AssignmentWarning(
                        entryID: other.id, kind: .overlap(travelerID: traveler.id, otherEntryID: entry.id),
                        message: "\(traveler.name) is also in “\(entry.title)”"
                    ))
                }
            }
        }
        return warnings
    }
}

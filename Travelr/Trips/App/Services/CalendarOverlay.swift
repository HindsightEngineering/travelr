import EventKit
import Foundation
import SwiftUI
import WeShouldGoDomain

/// A personal calendar event shown in the trip calendar (spec §6.23).
/// In-memory only: never stored, synced, shared, sent to AI, or put in PDFs, widgets or the Watch.
struct PersonalEvent: Identifiable, Hashable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var isAllDay: Bool
    var calendarTitle: String
    var color: Color
}

@MainActor
@Observable
final class CalendarOverlay {
    static let calendarIDsKey = "device.overlayCalendarIDs"
    /// Stored when every calendar is switched off (an empty choice means all of them).
    static let noCalendars = "none"
    static let tripsKey = "device.overlayTripIDs"

    @ObservationIgnored let store = EKEventStore()
    private(set) var authorization = EKEventStore.authorizationStatus(for: .event)

    var hasAccess: Bool { authorization == .fullAccess }

    func requestAccess() async {
        _ = try? await store.requestFullAccessToEvents()
        authorization = EKEventStore.authorizationStatus(for: .event)
    }

    var calendars: [EKCalendar] { hasAccess ? store.calendars(for: .event) : [] }

    /// Calendars chosen in Settings (device-local); all calendars when none are chosen.
    var chosenCalendarIDs: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: Self.calendarIDsKey) ?? [])
    }

    func setChosen(_ ids: Set<String>) {
        UserDefaults.standard.set(Array(ids), forKey: Self.calendarIDsKey)
    }

    /// Per-trip "Show my calendar" toggle (device-local).
    func isEnabled(for tripID: UUID) -> Bool {
        (UserDefaults.standard.stringArray(forKey: Self.tripsKey) ?? []).contains(tripID.uuidString)
    }

    func setEnabled(_ enabled: Bool, for tripID: UUID) {
        var ids = Set(UserDefaults.standard.stringArray(forKey: Self.tripsKey) ?? [])
        if enabled { ids.insert(tripID.uuidString) } else { ids.remove(tripID.uuidString) }
        UserDefaults.standard.set(Array(ids), forKey: Self.tripsKey)
    }

    /// Events in the range from the chosen calendars, skipping ones this app exported (spec §6.6).
    func events(from start: Date, to end: Date, excluding exportedIDs: Set<String> = []) -> [PersonalEvent] {
        guard hasAccess, end > start else { return [] }
        let chosen = chosenCalendarIDs
        let calendars = chosen.isEmpty ? nil : store.calendars(for: .event).filter { chosen.contains($0.calendarIdentifier) }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: calendars)
        return store.events(matching: predicate)
            .filter { !exportedIDs.contains($0.eventIdentifier ?? "") }
            .map { event in
                PersonalEvent(
                    id: event.eventIdentifier ?? UUID().uuidString, title: event.title ?? String(localized: "Busy"),
                    start: event.startDate, end: event.endDate, isAllDay: event.isAllDay,
                    calendarTitle: event.calendar.title, color: Color(cgColor: event.calendar.cgColor)
                )
            }
    }

    /// Days in a range that have at least one personal event (busy-day strip).
    func busyDays(from start: LocalDate, to end: LocalDate, in zone: TimeZone = .current) -> Set<LocalDate> {
        let events = events(from: start.date(atMinutes: 0, in: zone), to: end.adding(days: 1).date(atMinutes: 0, in: zone))
        var days = Set<LocalDate>()
        for event in events {
            var day = LocalDate(event.start, in: zone)
            let last = LocalDate(event.end.addingTimeInterval(-1), in: zone)
            while day <= last {
                days.insert(day)
                day = day.adding(days: 1)
            }
        }
        return days
    }
}

/// Conflict hints (spec §6.23). Informational and dismissible.
struct CalendarConflict: Identifiable, Hashable {
    var id: String
    var message: String
}

enum CalendarConflicts {
    static func hints(personal: [PersonalEvent], entries: [TimelineEntry], tripZone: TimeZone) -> [CalendarConflict] {
        var hints: [CalendarConflict] = []
        let spans = entries.compactMap { entry -> (TimelineEntry, DateInterval)? in
            guard let interval = entry.interval, interval.duration > 0 else { return nil }
            return (entry, interval)
        }
        for event in personal where !event.isAllDay {
            let interval = DateInterval(start: event.start, end: max(event.start, event.end))
            let when = Fmt.dateTime(event.start, in: .current)
            if let clash = spans.first(where: { $0.1.intersects(interval) }) {
                hints.append(CalendarConflict(id: "\(event.id)-overlap", message: String(localized: "“\(event.title)” (\(when)) overlaps \(clash.0.title).")))
            } else {
                hints.append(CalendarConflict(id: "\(event.id)-away", message: String(localized: "“\(event.title)” \(when) — you'll be away.")))
            }
        }
        return hints
    }
}

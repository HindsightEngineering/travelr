import Foundation
import SwiftUI
import WeShouldGoDomain

/// Display formatting. Times always show in the local time of the place (spec §3, §8.8).
enum Fmt {
    static func time(_ date: Date, in timeZone: TimeZone) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = timeZone
        return date.formatted(style)
    }

    /// "9:00 AM home" when the place's clock differs from the device's, else nil.
    static func homeTime(_ date: Date, placeZone: TimeZone) -> String? {
        guard placeZone.secondsFromGMT(for: date) != TimeZone.current.secondsFromGMT(for: date) else { return nil }
        return String(localized: "\(time(date, in: .current)) home")
    }

    static func dateTime(_ date: Date, in timeZone: TimeZone) -> String {
        var style = Date.FormatStyle(date: .abbreviated, time: .shortened)
        style.timeZone = timeZone
        return date.formatted(style)
    }

    static func day(_ date: LocalDate, includeYear: Bool = false) -> String {
        var style = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day()
        if includeYear { style = style.year() }
        style.timeZone = .gmt
        return date.floatingDate.formatted(style)
    }

    static func shortDate(_ date: LocalDate) -> String {
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted)
        style.timeZone = .gmt
        return date.floatingDate.formatted(style)
    }

    static func dateRange(start: LocalDate?, end: LocalDate?) -> String? {
        guard let start else { return nil }
        let end = end ?? start
        let formatter = DateIntervalFormatter()
        formatter.timeZone = .gmt
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: start.floatingDate, to: end.floatingDate)
    }

    /// Wall-clock minutes after midnight → "12:30 PM".
    static func clock(_ minutes: Int) -> String {
        time(LocalDate(year: 2000, month: 1, day: 1).date(atMinutes: minutes, in: .gmt), in: .gmt)
    }

    static func window(_ window: TimeWindow) -> String {
        "\(clock(window.startMinutes))–\(clock(window.endMinutes))"
    }

    static func duration(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
    }

    static func distance(_ meters: Double) -> String {
        Measurement(value: meters, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road))
    }

    static func countdown(_ countdown: TripCountdown) -> String? {
        switch countdown {
        case .none: nil
        case .inDays(let days): String(localized: "in \(days) days")
        case .tomorrow: String(localized: "Tomorrow")
        case .today: String(localized: "Today")
        case .inProgress(let day, let total): String(localized: "Day \(day) of \(total)")
        case .ended: nil
        }
    }

    static func dayHeader(_ key: TimelineDayKey, tripStart: LocalDate?) -> String {
        switch key {
        case .date(let date):
            if let tripStart {
                let index = tripStart.days(until: date) + 1
                return String(localized: "\(day(date)) · Day \(index)")
            }
            return day(date)
        case .relative(let index):
            return String(localized: "Day \(index + 1)")
        }
    }
}

/// Keeps the wall-clock reading when an event's time zone changes
/// (10:00 stays 10:00 when you fix "PDT" to "HST").
enum WallClock {
    static func reinterpret(_ date: Date, from old: TimeZone, to new: TimeZone) -> Date {
        let components = Calendar.gregorian(old).dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return Calendar.gregorian(new).date(from: components) ?? date
    }

    /// Minutes after midnight ↔ a Date for an hour-and-minute `DatePicker` shown in UTC.
    static func date(fromMinutes minutes: Int) -> Date {
        LocalDate(year: 2000, month: 1, day: 1).date(atMinutes: minutes, in: .gmt)
    }

    static func minutes(from date: Date) -> Int {
        let components = Calendar.gregorian(.gmt).dateComponents([.hour, .minute], from: date)
        return (components.hour ?? 0) * 60 + (components.minute ?? 0)
    }
}

extension Calendar {
    static func gregorian(_ timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }
}

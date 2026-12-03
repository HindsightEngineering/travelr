import Foundation

/// A calendar day with no time zone attached ("Feb 14, 2027" wherever you are).
///
/// Persisted as a *floating* `Date`: midnight UTC of that day. Trip start/end dates use this so a
/// trip that starts Feb 14 starts Feb 14 for every participant, whatever their device time zone.
public struct LocalDate: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    public var year: Int
    public var month: Int
    public var day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// The calendar day `date` falls on in `timeZone`.
    public init(_ date: Date, in timeZone: TimeZone) {
        let components = Calendar.gregorian(in: timeZone).dateComponents([.year, .month, .day], from: date)
        self.init(year: components.year ?? 1970, month: components.month ?? 1, day: components.day ?? 1)
    }

    /// Reads a floating date (midnight UTC).
    public init(floating date: Date) {
        self.init(date, in: .gmt)
    }

    public static func today(in timeZone: TimeZone = .current, now: Date = .now) -> LocalDate {
        LocalDate(now, in: timeZone)
    }

    /// Midnight UTC of this day, for storage and sorting.
    public var floatingDate: Date {
        Calendar.gregorian(in: .gmt).date(from: DateComponents(year: year, month: month, day: day)) ?? .distantPast
    }

    public func adding(days: Int) -> LocalDate {
        let calendar = Calendar.gregorian(in: .gmt)
        let shifted = calendar.date(byAdding: .day, value: days, to: floatingDate) ?? floatingDate
        return LocalDate(floating: shifted)
    }

    /// Whole days from `self` to `other` (positive when `other` is later).
    public func days(until other: LocalDate) -> Int {
        Calendar.gregorian(in: .gmt).dateComponents([.day], from: floatingDate, to: other.floatingDate).day ?? 0
    }

    /// The instant at `minutes` past local midnight of this day in `timeZone`.
    /// DST gaps resolve the way `Calendar` does (forward to the next valid time).
    public func date(atMinutes minutes: Int, in timeZone: TimeZone) -> Date {
        let components = DateComponents(year: year, month: month, day: day, hour: minutes / 60, minute: minutes % 60)
        return Calendar.gregorian(in: timeZone).date(from: components) ?? floatingDate
    }

    public static func < (lhs: LocalDate, rhs: LocalDate) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    public var description: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }
}

extension Calendar {
    static func gregorian(in timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }
}

extension TimeZone {
    /// Resolves an IANA identifier, falling back to the device time zone.
    public static func resolved(_ identifier: String?) -> TimeZone {
        identifier.flatMap(TimeZone.init(identifier:)) ?? .current
    }
}

/// A wall-clock window in minutes after local midnight, e.g. a nap 12:30–14:30 = 750...870.
public struct TimeWindow: Hashable, Codable, Sendable {
    public var startMinutes: Int
    public var endMinutes: Int

    public init(startMinutes: Int, endMinutes: Int) {
        self.startMinutes = startMinutes
        self.endMinutes = endMinutes
    }

    public init(start: (hour: Int, minute: Int), end: (hour: Int, minute: Int)) {
        self.init(startMinutes: start.hour * 60 + start.minute, endMinutes: end.hour * 60 + end.minute)
    }

    /// The window's instants on `day` in `timeZone`. Windows that cross midnight end the next day.
    public func interval(on day: LocalDate, in timeZone: TimeZone) -> DateInterval {
        let start = day.date(atMinutes: startMinutes, in: timeZone)
        let endDay = endMinutes <= startMinutes ? day.adding(days: 1) : day
        let end = endDay.date(atMinutes: endMinutes, in: timeZone)
        return DateInterval(start: start, end: max(start, end))
    }
}

import Foundation

/// A trip flattened for sharing outside the app: the printable PDF and the text summary both render
/// this, so they always agree. Never contains Travel ID numbers.
public struct TripDocument: Sendable, Equatable {
    public struct Line: Sendable, Equatable {
        /// "9:05 AM", or empty for anytime.
        public var time: String
        public var title: String
        public var detail: String
    }

    public struct Section: Sendable, Equatable {
        public var heading: String
        public var lines: [Line]
    }

    public var title: String
    /// Destination · dates · who's going.
    public var subtitle: String
    public var sections: [Section]

    /// Plain text for Messages or email.
    public var text: String {
        var out = [title]
        if !subtitle.isEmpty { out.append(subtitle) }
        for section in sections {
            out.append("")
            out.append(section.heading.uppercased())
            for line in section.lines {
                var row = line.time.isEmpty ? "• \(line.title)" : "• \(line.time)  \(line.title)"
                if !line.detail.isEmpty { row += " (\(line.detail))" }
                out.append(row)
            }
        }
        return out.joined(separator: "\n")
    }
}

public enum TripExport {
    /// - Parameter includesCodes: confirmation codes let anyone holding them change a booking, so the
    ///   text summary (which gets pasted into group chats) leaves them out.
    public static func document(for trip: Trip, travelers: [TravelerInfo], includesCodes: Bool) -> TripDocument {
        let people = travelers.filter { trip.travelerIDs.contains($0.id) && !$0.name.isEmpty }
        let subtitle = [trip.destinationName, dates(trip), people.map(\.name).joined(separator: ", ")]
            .filter { !$0.isEmpty }.joined(separator: " · ")

        let names = Dictionary(people.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let legs = Dictionary(trip.transports.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let range: ClosedRange<LocalDate>? = trip.start.map { $0...max($0, trip.end ?? $0) }
        var sections = TimelineBuilder.build(entries: trip.allTimelineEntries(), tripRange: range).map { day in
            TripDocument.Section(heading: heading(day.key, start: trip.start), lines: day.entries.map { entry in
                var details: [String] = []
                if let end = entry.end, let start = entry.start, end > start {
                    details.append("until \(time(end, entry.endTimeZoneID ?? entry.timeZoneID))")
                }
                if let leg = legs[entry.sourceID] {
                    if includesCodes, !leg.confirmationCode.isEmpty { details.append("Confirmation \(leg.confirmationCode)") }
                    if leg.kind == .flight, !leg.seats.isEmpty { details.append("Seats \(leg.seats)") }
                    if !leg.routeNotes.isEmpty { details.append(leg.routeNotes) }
                } else if let subtitle = entry.subtitle {
                    details.append(subtitle)
                }
                let who = entry.assigneeIDs.compactMap { names[$0] }
                if !who.isEmpty, who.count < people.count { details.append(who.joined(separator: ", ")) }
                return TripDocument.Line(time: entry.start.map { time($0, entry.timeZoneID) } ?? "", title: entry.title,
                                         detail: details.joined(separator: " · "))
            })
        }
        if sections.contains(where: { !$0.lines.isEmpty }) {
            // Empty days still print, so there's room to write on them.
            sections = sections.map { $0.lines.isEmpty ? .init(heading: $0.heading, lines: [.init(time: "", title: "Free day", detail: "")]) : $0 }
        } else {
            sections = []
        }

        let stays = trip.lodgings.sorted { ($0.checkIn ?? .distantFuture) < ($1.checkIn ?? .distantFuture) }
        if !stays.isEmpty {
            sections.append(.init(heading: "Where we're staying", lines: stays.map { stay in
                let code = includesCodes && !stay.confirmationCode.isEmpty ? "Confirmation \(stay.confirmationCode)" : ""
                return .init(time: "", title: stay.name.isEmpty ? "Unnamed stay" : stay.name,
                             detail: [stay.address, stay.phone, code].filter { !$0.isEmpty }.joined(separator: " · "))
            }))
        }
        let options = trip.places.filter { $0.status == .option && !$0.name.isEmpty }.sorted { $0.name < $1.name }
        if !options.isEmpty {
            sections.append(.init(heading: "Saved options", lines: options.map { .init(time: "", title: $0.name, detail: $0.address) }))
        }
        let notes = trip.notes.sorted { $0.createdAt < $1.createdAt }
            .flatMap { $0.body.split(whereSeparator: \.isNewline) }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " •-*\t")) }.filter { !$0.isEmpty }
        if !notes.isEmpty {
            sections.append(.init(heading: "Notes", lines: notes.map { .init(time: "", title: $0, detail: "") }))
        }
        return TripDocument(title: trip.title, subtitle: subtitle, sections: sections)
    }

    // MARK: Calendar file

    /// An iCalendar file: one all-day event for the trip, one timed event per scheduled entry.
    /// Times are written in UTC, so they're right in every time zone. nil for undated trips.
    /// Re-importing updates events instead of duplicating them, because their IDs are stable.
    public static func calendarFile(for trip: Trip, now: Date = .now) -> String? {
        guard let start = trip.start else { return nil }
        let end = max(start, trip.end ?? start)
        var lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Travelr//Trip Planner//EN", "CALSCALE:GREGORIAN"]
        func event(id: String, title: String, location: String, notes: String, times: [String]) {
            lines += ["BEGIN:VEVENT", "UID:\(id)@travelr", "DTSTAMP:\(utc(now))"] + times + ["SUMMARY:\(escaped(title))"]
            if !location.isEmpty { lines.append("LOCATION:\(escaped(location))") }
            if !notes.isEmpty { lines.append("DESCRIPTION:\(escaped(notes))") }
            lines.append("END:VEVENT")
        }
        func day(_ date: LocalDate) -> String { String(format: "%04d%02d%02d", date.year, date.month, date.day) }

        // All-day end dates are exclusive.
        event(id: "trip-\(trip.id)", title: trip.title, location: trip.destinationName, notes: "",
              times: ["DTSTART;VALUE=DATE:\(day(start))", "DTEND;VALUE=DATE:\(day(end.adding(days: 1)))", "TRANSP:TRANSPARENT"])
        for entry in TimelineBuilder.build(entries: trip.allTimelineEntries()).flatMap(\.entries) {
            guard let begins = entry.start else { continue }
            let ends = max(entry.end ?? begins, begins.addingTimeInterval(30 * 60))
            let isPlace = entry.kind == .stop || entry.kind == .checkIn
            event(id: entry.id, title: entry.title, location: isPlace ? entry.subtitle ?? "" : "",
                  notes: isPlace ? "" : entry.subtitle ?? "", times: ["DTSTART:\(utc(begins))", "DTEND:\(utc(ends))"])
        }
        lines.append("END:VCALENDAR")
        return lines.map(folded).joined(separator: "\r\n") + "\r\n"
    }

    // MARK: Formatting

    private static func utc(_ date: Date) -> String {
        let c = Calendar.gregorian(in: .gmt).dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(format: "%04d%02d%02dT%02d%02d%02dZ", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }

    private static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: ",", with: "\\,")
            .replacingOccurrences(of: "\r\n", with: "\\n")
            .replacingOccurrences(of: "\n", with: "\\n")
    }

    /// RFC 5545: at most 75 bytes a line; continuations start with a space.
    private static func folded(_ line: String) -> String {
        var out = "", width = 0
        for character in line {
            let size = String(character).utf8.count
            if width + size > 74 {
                out += "\r\n "
                width = 1
            }
            out.append(character)
            width += size
        }
        return out
    }

    private static func time(_ date: Date, _ zoneID: String) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = .resolved(zoneID)
        return date.formatted(style)
    }

    private static func heading(_ key: TimelineDayKey, start: LocalDate?) -> String {
        switch key {
        case .relative(let index): return "Day \(index + 1)"
        case .date(let date):
            var style = Date.FormatStyle.dateTime.weekday(.wide).month(.wide).day()
            style.timeZone = .gmt
            let text = date.floatingDate.formatted(style)
            guard let start, date >= start else { return text }
            return "Day \(start.days(until: date) + 1) · \(text)"
        }
    }

    private static func dates(_ trip: Trip) -> String {
        guard let start = trip.start else { return trip.targetWindow }
        let end = max(start, trip.end ?? start)
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted)
        style.timeZone = .gmt
        let first = start.floatingDate.formatted(style)
        return end == start ? first : "\(first) – \(end.floatingDate.formatted(style))"
    }
}

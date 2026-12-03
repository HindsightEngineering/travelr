import Foundation
import FoundationModels
import WeShouldGoDomain

public enum TravelMode: String, Sendable, CaseIterable, Codable {
    case drive, fly
}

/// What a plain-language trip description says. Only fields the person actually stated are set;
/// everything else is left nil so the app can show it as a *suggestion*.
public struct TripDescription: Sendable, Equatable {
    public var title: String?
    public var destination: String?
    public var start: LocalDate?
    public var end: LocalDate?
    public var nights: Int?
    /// e.g. "Presidents Day weekend", "March"
    public var targetWindow: String?
    public var travelerNames: [String] = []
    public var mode: TravelMode?
    public var tags: [String] = []
    /// IATA codes mentioned as departure airports ("from SAN").
    public var departureAirports: [String] = []

    public init() {}
}

/// Turns "Drive to Big Bear the weekend of Feb 13 with June, 2 nights, snow" into a TripDescription.
/// On-device Foundation Models when available; deterministic rules otherwise, and to fill gaps.
public enum TripDescriptionParser {
    public static func parse(_ text: String, today: LocalDate, travelerNames: [String], airportCodes: Set<String>) async -> TripDescription {
        var rules = heuristic(text, today: today, travelerNames: travelerNames, airportCodes: airportCodes)
        guard AIAvailability.isOnDeviceModelAvailable, let model = await modelParse(text, today: today, travelerNames: travelerNames) else {
            return rules
        }
        // The model is better at titles and destinations; rules are exact for dates and codes.
        rules.title = model.title ?? rules.title
        rules.destination = model.destination ?? rules.destination
        if rules.start == nil, let start = model.startDate.flatMap(parseISO) { rules.start = start }
        if rules.end == nil, let end = model.endDate.flatMap(parseISO) { rules.end = end }
        rules.nights = rules.nights ?? model.nights
        rules.mode = rules.mode ?? model.travelMode.flatMap(TravelMode.init(rawValue:))
        let known = Set(travelerNames.map { $0.lowercased() })
        rules.travelerNames = Array(Set(rules.travelerNames + model.travelerNames.filter { known.contains($0.lowercased()) })).sorted()
        rules.tags = Array(Set(rules.tags + model.tags.map { $0.lowercased() })).sorted()
        if let start = rules.start, rules.end == nil, let nights = rules.nights { rules.end = start.adding(days: nights) }
        return rules
    }

    // MARK: On-device model

    @Generable
    struct GeneratedTrip {
        @Guide(description: "A short, friendly trip name, e.g. 'Big Bear snow weekend'")
        var title: String?
        @Guide(description: "The main destination place name only, e.g. 'Big Bear Lake, CA'. Omit if not stated.")
        var destination: String?
        @Guide(description: "Start date as yyyy-MM-dd only if stated or clearly implied")
        var startDate: String?
        @Guide(description: "End date as yyyy-MM-dd only if stated or clearly implied")
        var endDate: String?
        var nights: Int?
        @Guide(description: "'drive' or 'fly' only if stated")
        var travelMode: String?
        @Guide(description: "Names of people mentioned who are going")
        var travelerNames: [String]
        @Guide(description: "Trip type words like snow, beach, hiking, camping, international")
        var tags: [String]
    }

    static func modelParse(_ text: String, today: LocalDate, travelerNames: [String]) async -> GeneratedTrip? {
        let session = LanguageModelSession(instructions: """
            Extract trip details from the user's description. Today is \(today). Family members: \(travelerNames.joined(separator: ", ")).
            Only fill a field if the description states or clearly implies it. Never invent dates or places.
            """)
        return try? await session.respond(to: text, generating: GeneratedTrip.self).content
    }

    // MARK: Rules

    static let numberWords = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10, "a": 1]

    static let tagKeywords: [(String, [String])] = [
        ("snow", ["snow", "ski", "skiing", "snowboard", "sled"]),
        ("beach", ["beach", "ocean", "surf", "snorkel"]),
        ("hiking", ["hike", "hiking", "trail", "trek"]),
        ("camping", ["camp", "camping", "campsite", "rv"]),
        ("theme park", ["disney", "disneyland", "legoland", "theme park", "universal"]),
        ("international", ["international", "abroad", "passport"]),
        ("desert", ["desert", "joshua tree", "death valley"]),
    ]

    public static func heuristic(_ text: String, today: LocalDate, travelerNames: [String], airportCodes: Set<String>) -> TripDescription {
        var result = TripDescription()
        let lower = text.lowercased()

        // Travel mode
        if lower.range(of: #"\b(drive|driving|road ?trip|car)\b"#, options: .regularExpression) != nil {
            result.mode = .drive
        } else if lower.range(of: #"\b(fly|flying|flight|flights|plane|nonstop|direct flight)\b"#, options: .regularExpression) != nil {
            result.mode = .fly
        }

        // Departure airports: "from SAN", "out of LAX or SNA"
        let codes = text.matches(of: #/\b([A-Z]{3})\b/#).map { String($0.1) }.filter { airportCodes.contains($0) }
        if !codes.isEmpty, lower.contains("from") || lower.contains("out of") {
            result.departureAirports = Array(NSOrderedSet(array: codes).array.compactMap { $0 as? String })
            if result.mode == nil { result.mode = .fly }
        }

        // Nights / days
        if let match = lower.firstMatch(of: #/(\d+|one|two|three|four|five|six|seven|eight|nine|ten|a)[ -]+nights?/#) {
            result.nights = Int(match.1) ?? numberWords[String(match.1)]
        } else if let match = lower.firstMatch(of: #/(\d+|two|three|four|five|six|seven|eight|nine|ten)[ -]+days?/#),
                  let days = Int(match.1) ?? numberWords[String(match.1)] {
            result.nights = max(0, days - 1)
        } else if lower.contains("week") && !lower.contains("weekend") && lower.contains("a week") {
            result.nights = 7
        }

        // Explicit dates (NSDataDetector understands "Feb 13", "March 3–5", "next Friday")
        // Month names are matched in English (descriptions are parsed in English for now).
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) {
            // A bare month ("in April") is a window, not a date: require a day number or relative word.
            let matches = detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).filter { match in
                guard let range = Range(match.range, in: text) else { return false }
                let phrase = text[range].lowercased()
                // "April, 5 nights" — the number belongs to the duration, not the date.
                let after = text[range.upperBound...].lowercased().trimmingCharacters(in: .whitespaces)
                if after.hasPrefix("night") || after.hasPrefix("day") || after.hasPrefix("-night") { return false }
                return phrase.contains(where: \.isNumber) || ["today", "tomorrow", "next", "this"].contains { phrase.contains($0) }
            }
            let dates = matches.compactMap(\.date).map { LocalDate($0, in: .current) }
            if let first = dates.first {
                result.start = first
                if dates.count > 1, let last = dates.last, last > first { result.end = last }
                if let duration = matches.first?.duration, duration > 86_400 {
                    result.end = LocalDate(first.date(atMinutes: 0, in: .current).addingTimeInterval(duration), in: .current)
                }
            }
        }

        // Weekends: "this weekend", "next weekend", "the weekend of Feb 13"
        if lower.contains("weekend") {
            let anchor = result.start ?? (lower.contains("next weekend") ? today.adding(days: 7) : today)
            let friday = nextFriday(onOrAfter: anchor, calendar: calendar)
            if result.start == nil || lower.contains("weekend of") {
                result.start = friday
                result.end = friday.adding(days: result.nights ?? 2)
            }
            if let match = lower.firstMatch(of: #/([a-z]+ day) weekend/#) {
                result.targetWindow = "\(match.1.capitalized) weekend"
            }
        }

        // A month on its own ("in March") becomes a target window, not firm dates.
        if result.start == nil {
            let months = calendar.monthSymbols.map { $0.lowercased() }
            if let index = months.firstIndex(where: { lower.contains($0) }) {
                let year = index + 1 >= today.month ? today.year : today.year + 1
                result.targetWindow = "\(calendar.monthSymbols[index]) \(year)"
            }
        }
        if let start = result.start, result.end == nil, let nights = result.nights {
            result.end = start.adding(days: nights)
        }

        // People
        result.travelerNames = travelerNames.filter { name in
            !name.isEmpty && lower.range(of: "\\b\(NSRegularExpression.escapedPattern(for: name.lowercased()))\\b", options: .regularExpression) != nil
        }

        // Tags
        result.tags = tagKeywords.filter { _, words in words.contains { lower.contains($0) } }.map(\.0)

        // Destination: capitalized words after to / in / at / visit
        if let match = text.firstMatch(of: #/(?:\bto|\bin|\bat|\bvisit|\bvisiting|\bsee)\s+((?:[A-Z][\w'’.-]*)(?:\s+(?:[A-Z][\w'’.-]*|de|del|la|of))*(?:,\s*[A-Z]{2})?)/#) {
            let candidate = String(match.1).trimmingCharacters(in: .whitespaces)
            let months = Set(calendar.monthSymbols + calendar.shortMonthSymbols)
            let firstWord = String(candidate.split(separator: " ").first ?? "")
            if !months.contains(firstWord), !travelerNames.contains(firstWord), !airportCodes.contains(candidate) {
                result.destination = candidate
            }
        }
        return result
    }

    public static func nextFriday(onOrAfter day: LocalDate, calendar: Calendar) -> LocalDate {
        var utc = calendar
        utc.timeZone = .gmt
        let weekday = utc.component(.weekday, from: day.floatingDate) // 1 = Sunday … 6 = Friday
        let offset = (6 - weekday + 7) % 7
        return day.adding(days: offset)
    }

    static func parseISO(_ string: String) -> LocalDate? {
        let parts = string.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return LocalDate(year: parts[0], month: parts[1], day: parts[2])
    }
}

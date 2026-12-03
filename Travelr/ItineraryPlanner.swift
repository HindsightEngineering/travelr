import Foundation
import FoundationModels

// MARK: - Result

/// A day-by-day plan for one destination, before it becomes a trip.
nonisolated struct TripItinerary: Sendable {
    nonisolated struct Stop: Sendable, Identifiable {
        let id = UUID()
        /// Minutes after midnight, local time; nil = anytime that day.
        var minutes: Int?
        var title: String
        /// A specific named place ("Mama's Fish House"); empty for general
        /// activities ("Beach time"). Named places go on the trip's map.
        var placeName: String
        /// food · beach · hike · sight · kidActivity · playground · other
        var category: String
        var note: String
    }

    nonisolated struct Day: Sendable, Identifiable {
        /// 0 = arrival day.
        var index: Int
        var title: String
        var stops: [Stop]
        var id: Int { index }
    }

    /// Neighborhood or town to base in.
    var stayArea: String
    var stayReason: String
    var days: [Day]
    var tips: [String]
    var sources: [String] = []
    /// Set when the planner fell back or planned fewer days than asked.
    var notice: String?
}

/// What the itinerary is for.
nonisolated struct ItineraryRequest: Sendable {
    var destination: Destination
    /// The person's own words, if the trip started from a description.
    var notes: String
    var start: Date?
    var nights: Int
    /// "2 adults, kids aged 2 and 5" — from the Family tab.
    var travelers: String
    var homeName: String?
    /// Any child under 4, so the plan leaves a midday nap window.
    var hasNappers: Bool

    var dayCount: Int { max(1, nights + 1) }
}

// MARK: - Planner

/// Turns a chosen destination into a day-by-day itinerary with the same
/// engines as the trip planner: Apple on-device, Private Cloud Compute, or
/// Claude with web search.
nonisolated enum ItineraryPlanner {

    /// The on-device model has a small context window, so it plans at most a
    /// week with fewer stops a day; the cloud engines plan up to two weeks.
    static let onDeviceDayLimit = 7
    static let cloudDayLimit = 14

    static func plan(_ request: ItineraryRequest, engine: PlannerEngine) async throws -> TripItinerary {
        switch engine {
        case .claude:
            let days = min(request.dayCount, cloudDayLimit)
            var result = try await ClaudeTripPlanner.itinerary(
                prompt: prompt(for: request, days: days, stopsPerDay: 5), apiKey: try TripPlanner.claudeKey())
            result.notice = shortNotice(request, planned: days, base: result.notice)
            return result

        case .appleCloud:
            do {
                let days = min(request.dayCount, cloudDayLimit)
                var result = try await withApple(request, days: days, stopsPerDay: 5, cloud: true)
                result.notice = shortNotice(request, planned: days, base: nil)
                return result
            } catch {
                var result = try await onDevice(request)
                result.notice = [
                    "Private Cloud Compute wasn't available, so this was planned on device.",
                    result.notice,
                ].compactMap { $0 }.joined(separator: " ")
                return result
            }

        case .onDevice:
            return try await onDevice(request)
        }
    }

    private static func onDevice(_ request: ItineraryRequest) async throws -> TripItinerary {
        let days = min(request.dayCount, onDeviceDayLimit)
        do {
            var result = try await withApple(request, days: days, stopsPerDay: 4, cloud: false)
            result.notice = shortNotice(request, planned: days, base: nil)
            return result
        } catch let error as PlannerError {
            throw error
        } catch {
            // Most often the context window: try a shorter, lighter plan.
            let fewer = min(days, 4)
            var result = try await withApple(request, days: fewer, stopsPerDay: 3, cloud: false)
            result.notice = shortNotice(request, planned: fewer, base: nil)
            return result
        }
    }

    private static func shortNotice(_ request: ItineraryRequest, planned: Int, base: String?) -> String? {
        guard planned < request.dayCount else { return base }
        let line = "Planned the first \(planned) of \(request.dayCount) days; the rest are open for you to fill."
        return [base, line].compactMap { $0 }.joined(separator: " ")
    }

    // MARK: Prompt

    static func prompt(for request: ItineraryRequest, days: Int, stopsPerDay: Int) -> String {
        let d = request.destination
        var lines = ["Plan a day-by-day trip itinerary."]
        lines.append("Destination: \(d.region.isEmpty ? d.name : "\(d.name), \(d.region)")")
        if !d.summary.isEmpty { lines.append("About it: \(d.summary)") }
        let notes = request.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !notes.isEmpty { lines.append("What the traveler asked for: \(notes)") }
        if let start = request.start {
            let formatted = start.formatted(.dateTime.weekday(.wide).month(.wide).day().year())
            lines.append("Dates: \(request.nights) nights starting \(formatted). Day 1 is arrival day; Day \(request.dayCount) is departure day.")
        } else {
            lines.append("Length: \(request.nights) nights. Day 1 is arrival day; Day \(request.dayCount) is departure day.")
        }
        if !request.travelers.isEmpty { lines.append("Who's going: \(request.travelers)") }
        if request.hasNappers { lines.append("A young child naps midday: keep early afternoon free near the stay.") }
        if let home = request.homeName, !home.isEmpty { lines.append("They travel from \(home).") }
        lines.append("""
            Plan Day 1 through Day \(days), at most \(stopsPerDay) stops a day, with realistic start \
            times. Keep the arrival and departure days light, keep travel between stops short, and \
            leave downtime. Use real, specific places when you know them.
            """)
        return lines.joined(separator: "\n")
    }

    /// "09:30", "9:30 AM", "2pm", "14:00" → minutes after midnight.
    static func minutes(from text: String) -> Int? {
        let lower = text.lowercased().replacingOccurrences(of: " ", with: "")
        guard let match = lower.firstMatch(of: #/^(\d{1,2})(?::(\d{2}))?(am|pm)?$/#),
              var hour = Int(match.1) else { return nil }
        let minute = match.2.flatMap { Int($0) } ?? 0
        if let meridiem = match.3 {
            guard (1...12).contains(hour) else { return nil }
            if meridiem == "pm" && hour != 12 { hour += 12 }
            if meridiem == "am" && hour == 12 { hour = 0 }
        }
        guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        return hour * 60 + minute
    }

    static let categories = ["food", "beach", "hike", "sight", "kidActivity", "playground", "other"]

    // MARK: Apple models

    @Generable
    struct StopDraft {
        @Guide(description: "Start time, 24-hour HH:mm, e.g. 09:30.")
        var time: String
        @Guide(description: "What to do, short, e.g. \"Snorkel at Ka'anapali\" or \"Pool and nap\".")
        var title: String
        @Guide(description: "The specific named place, if there is one, e.g. \"Black Rock\". Empty for general activities.")
        var placeName: String
        @Guide(description: "Kind of stop.", .anyOf(ItineraryPlanner.categories))
        var category: String
        @Guide(description: "One short practical note: tip, booking, or why. Empty if none.")
        var note: String
    }

    @Generable
    struct DayDraft {
        @Guide(description: "A short theme for the day, e.g. \"Arrive and settle in\".")
        var title: String
        @Guide(description: "The day's stops in time order.", .maximumCount(5))
        var stops: [StopDraft]
    }

    @Generable
    struct ItineraryDraft {
        @Guide(description: "The neighborhood or town to stay in, e.g. \"Kīhei\".")
        var stayArea: String
        @Guide(description: "One sentence on why that's the place to stay for this trip.")
        var stayReason: String
        @Guide(description: "One entry per day, Day 1 first.", .maximumCount(14))
        var days: [DayDraft]
        @Guide(description: "Up to four short tips: what to book ahead, what to bring.", .maximumCount(4))
        var tips: [String]
    }

    private static let instructions = """
        You plan relaxed, realistic trip itineraries for a family. Use what's \
        well known about the destination and season. Prefer a few good stops \
        over a packed schedule, group stops that are near each other, and put \
        meals at sensible times. Never invent places you're unsure exist; use a \
        general activity instead, with an empty place name.
        """

    private static func withApple(_ request: ItineraryRequest, days: Int, stopsPerDay: Int,
                                  cloud: Bool) async throws -> TripItinerary {
        let session = try TripPlanner.makeSession(cloud: cloud, instructions: instructions)
        let response = try await session.respond(
            to: prompt(for: request, days: days, stopsPerDay: stopsPerDay),
            generating: ItineraryDraft.self)
        let draft = response.content
        let plan = TripItinerary(
            stayArea: draft.stayArea,
            stayReason: draft.stayReason,
            days: draft.days.prefix(days).enumerated().map { index, day in
                TripItinerary.Day(index: index, title: day.title,
                                  stops: day.stops.prefix(stopsPerDay).map(stop(from:)))
            },
            tips: Array(draft.tips.prefix(4)))
        guard !plan.days.isEmpty else { throw PlannerError.noPlan }
        return plan
    }

    static func stop(from d: StopDraft) -> TripItinerary.Stop {
        TripItinerary.Stop(minutes: minutes(from: d.time), title: d.title,
                           placeName: d.placeName.trimmingCharacters(in: .whitespacesAndNewlines),
                           category: categories.contains(d.category) ? d.category : "other",
                           note: d.note)
    }
}

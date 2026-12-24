import Foundation

/// Plans a trip with Claude, which can search the web for current details
/// (seasons, permits, booking windows, event dates).
///
/// Raw HTTP to the Messages API — there's no official Anthropic Swift SDK.
///
/// The plan comes back through a strict `save_trip_plan` tool rather than a
/// JSON response format: web search answers carry citations, and a strict
/// tool keeps the plan's shape guaranteed alongside them. Claude Opus 5.6
/// doesn't allow *forcing* a tool call, so the prompt asks for it and the
/// code nudges once if it's skipped.
nonisolated enum ClaudeTripPlanner {

    static let keychainAccount = "anthropic-api-key"

    private static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    private static let model = "claude-opus-5-6"
    static let toolName = "save_trip_plan"

    static func plan(prompt: String, apiKey: String) async throws -> TripPlan {
        let (input, sources) = try await run(prompt: prompt, system: systemPrompt,
                                             tool: planTool, toolName: toolName, apiKey: apiKey)
        var plan = try decodePlan(input)
        if plan.sources.isEmpty { plan.sources = Array(sources.prefix(8)) }
        return plan
    }

    /// Several destinations for a described trip, best match first.
    static func options(prompt: String, apiKey: String) async throws -> [TripPlan] {
        let (input, sources) = try await run(prompt: prompt, system: optionsSystemPrompt,
                                             tool: optionsTool, toolName: optionsToolName,
                                             apiKey: apiKey, maxSearches: 8)
        var plans = TripPlanner.dedupe(try decodeOptions(input))
        guard !plans.isEmpty else { throw PlannerError.noPlan }
        // If Claude didn't attribute pages to an option, it at least gets
        // the pages read for this request.
        for index in plans.indices where plans[index].sources.isEmpty {
            plans[index].sources = Array(sources.prefix(4))
        }
        return plans
    }

    // MARK: - Itinerary

    static let itineraryToolName = "save_itinerary"

    /// A day-by-day plan for a chosen destination.
    static func itinerary(prompt: String, apiKey: String) async throws -> TripItinerary {
        let (input, sources) = try await run(prompt: prompt, system: itinerarySystemPrompt,
                                             tool: itineraryTool, toolName: itineraryToolName,
                                             apiKey: apiKey, maxSearches: 5)
        var plan = try decodeItinerary(input)
        if plan.sources.isEmpty { plan.sources = Array(sources.prefix(6)) }
        guard !plan.days.isEmpty else { throw PlannerError.noPlan }
        return plan
    }

    private static let itinerarySystemPrompt = """
        You plan relaxed, realistic trip itineraries for a family. Prefer a few \
        good stops over a packed schedule, group stops that are near each other, \
        put meals at sensible times, and keep arrival and departure days light.

        Use web search to check what decides the plan: seasonal openings and \
        closures, opening days, reservations or permits that must be booked \
        ahead, and events on those dates. A few focused searches are enough.

        Then call \(itineraryToolName) exactly once. Times are 24-hour HH:mm. \
        place_name is a specific real place, or empty for a general activity \
        ("Pool time"). Tips are short and practical. source_urls are pages you \
        relied on.
        """

    private static var itineraryTool: [String: Any] {
        let stop: [String: Any] = [
            "type": "object",
            "additionalProperties": false,
            "required": ["time", "title", "place_name", "category", "note"],
            "properties": [
                "time": ["type": "string", "description": "Start time, 24-hour HH:mm."],
                "title": ["type": "string", "description": "What to do, short."],
                "place_name": ["type": "string", "description": "Specific named place, or empty."],
                "category": ["type": "string", "enum": ItineraryPlanner.categories],
                "note": ["type": "string", "description": "One short practical note, or empty."],
            ] as [String: Any],
        ]
        let day: [String: Any] = [
            "type": "object",
            "additionalProperties": false,
            "required": ["title", "stops"],
            "properties": [
                "title": ["type": "string", "description": "Short theme for the day."],
                "stops": ["type": "array", "items": stop],
            ] as [String: Any],
        ]
        return [
            "name": itineraryToolName,
            "description": "Save the finished itinerary, Day 1 first. Call exactly once, after any research.",
            "strict": true,
            "input_schema": [
                "type": "object",
                "additionalProperties": false,
                "required": ["stay_area", "stay_reason", "days", "tips", "source_urls"],
                "properties": [
                    "stay_area": ["type": "string", "description": "Neighborhood or town to stay in."],
                    "stay_reason": ["type": "string", "description": "One sentence on why."],
                    "days": ["type": "array", "items": day],
                    "tips": ["type": "array", "items": ["type": "string"]],
                    "source_urls": ["type": "array", "items": ["type": "string"]],
                ] as [String: Any],
            ] as [String: Any],
        ]
    }

    private struct ItineraryInput: Decodable {
        struct Stop: Decodable {
            var time: String
            var title: String
            var placeName: String
            var category: String
            var note: String
        }
        struct Day: Decodable {
            var title: String
            var stops: [Stop]
        }
        var stayArea: String
        var stayReason: String
        var days: [Day]
        var tips: [String]
        var sourceUrls: [String]?
    }

    static func decodeItinerary(_ data: Data) throws -> TripItinerary {
        let input = try decoder.decode(ItineraryInput.self, from: data)
        return TripItinerary(
            stayArea: input.stayArea,
            stayReason: input.stayReason,
            days: input.days.prefix(ItineraryPlanner.cloudDayLimit).enumerated().map { index, day in
                TripItinerary.Day(index: index, title: day.title, stops: day.stops.prefix(6).map { stop in
                    TripItinerary.Stop(
                        minutes: ItineraryPlanner.minutes(from: stop.time),
                        title: stop.title,
                        placeName: stop.placeName.trimmingCharacters(in: .whitespacesAndNewlines),
                        category: ItineraryPlanner.categories.contains(stop.category) ? stop.category : "other",
                        note: stop.note)
                })
            },
            tips: Array(input.tips.prefix(4)),
            sources: (input.sourceUrls ?? []).filter { $0.hasPrefix("https://") || $0.hasPrefix("http://") })
    }

    /// One Messages API conversation that ends when Claude calls `toolName`.
    static func run(prompt: String, system: String, tool: [String: Any],
                            toolName: String, apiKey: String,
                            maxSearches: Int = 5) async throws -> (Data, [String]) {
        var messages: [[String: Any]] = [["role": "user", "content": prompt]]
        var sources: [String] = []
        var nudged = false

        // A few rounds at most: web search can pause a long turn
        // ("pause_turn"), and Claude may need one reminder to save.
        for _ in 0..<5 {
            let body = requestBody(system: system, tool: tool, maxSearches: maxSearches)
            let data = try await send(body: body, messages: messages, apiKey: apiKey)
            let response = try parse(data, toolName: toolName)
            // A plan cut off at the length limit isn't valid JSON; say so plainly.
            if response.stopReason == "max_tokens" {
                throw PlannerError.service("Claude's answer was too long to finish. Try a shorter or more specific description.")
            }
            sources += response.sources.filter { !sources.contains($0) }

            if let input = response.planInput {
                return (input, sources)
            }

            switch response.stopReason {
            case "pause_turn":
                // Resend the turn so far; the server resumes where it stopped.
                messages.append(["role": "assistant", "content": response.content])
            case "refusal":
                throw PlannerError.refused
            default:
                guard !nudged else { throw PlannerError.noPlan }
                nudged = true
                messages.append(["role": "assistant", "content": response.content])
                messages.append(["role": "user",
                                 "content": "Please call \(toolName) now with your best answer."])
            }
        }
        throw PlannerError.noPlan
    }

    // MARK: - Request

    private static let optionsToolName = "save_trip_options"

    private static let systemPrompt = """
        You plan trips for a traveler who jots down short notes. Turn the \
        notes into one concrete trip idea, keeping the destination they \
        describe. If the notes are vague ("somewhere warm in February"), \
        choose the single best-fitting destination and say why in the \
        summary.

        Use web search to check the current facts that decide timing and \
        logistics: best and workable months, permits or reservation \
        lotteries and when they open, event dates, seasonal closures, \
        rough cost. Keep searches focused — a few are usually enough.

        When you have what you need, call \(toolName) exactly once. Tips \
        should be short and practical (booking windows, permits, what to \
        bring). Leave latitude and longitude null if you aren't confident.
        """

    private static let optionsSystemPrompt = """
        You suggest trips for a traveler who describes what they want in a \
        few words ("drive to play in the snow with toddlers", "fly to a \
        warm beach with good car-free transit"). Give the number of \
        destinations asked for, each matching the whole description, and \
        make them genuinely different — vary the region or style so the \
        traveler has a real choice. If the description names a specific \
        place, make it the first option and add close alternatives.

        Use web search to check the facts that decide timing and \
        logistics: best months, permits or lotteries and when they open, \
        event dates, seasonal closures, booking lead times. Keep it to \
        about one search per destination.

        When you have what you need, call \(optionsToolName) exactly once, \
        best match first. fit_reason is one sentence on why that \
        destination matches the description. source_urls are the pages you \
        relied on for that destination. Leave latitude and longitude null \
        if you aren't confident, and leave text fields empty rather than \
        guess.
        """

    /// One destination. Shared by the single-plan and options tools.
    private static var tripSchema: [String: Any] {
        let months = Array(1...12)
        let fields: [String: Any] = [
            "name": ["type": "string", "description": "Destination name, e.g. \"Lost Coast Trail\"."],
            "region": ["type": "string", "description": "State or province and country, e.g. \"Northern California\"."],
            "summary": ["type": "string", "description": "One or two sentences describing the trip."],
            "fit_reason": ["type": "string", "description": "Why this matches what the traveler described. Empty for a single plan."],
            "trip_types": ["type": "array",
                           "items": ["type": "string", "enum": TripType.allCases.map(\.rawValue)]],
            "best_months": ["type": "array", "description": "Months with the best conditions, 1 = January.",
                            "items": ["type": "integer", "enum": months]],
            "ok_months": ["type": "array", "description": "Workable but not ideal months. Don't repeat best_months.",
                          "items": ["type": "integer", "enum": months]],
            "kid_friendly": ["type": "boolean"],
            "permit_required": ["type": "boolean", "description": "A permit, reservation lottery, or ticket is required."],
            "budget_tier": ["type": "integer", "enum": [1, 2, 3], "description": "1 cheap, 2 moderate, 3 expensive."],
            "why_now": ["type": "string", "description": "Why the best months are the time to go."],
            "travel_mode": ["type": "string", "enum": ["drive", "nonstop", "connecting"],
                            "description": "How to get there from the traveler's home."],
            "travel_hours": ["type": "number", "description": "Rough one-way travel time from home, in hours."],
            "min_days": ["type": "integer", "description": "Shortest sensible trip, in days."],
            "max_days": ["type": "integer", "description": "Longest sensible trip, in days."],
            "book_ahead_days": ["type": "integer",
                                "description": "Days before the trip the key booking (lodging, permit, flights) should be made; 0 if none."],
            "anchor_booking": ["type": "string", "description": "What to book first, e.g. \"Campsite on recreation.gov\"."],
            "international": ["type": "boolean", "description": "Needs a passport from the traveler's home country."],
            "heads_up": ["type": "string", "description": "A safety or timing caveat worth knowing. Empty if none."],
            "latitude": ["anyOf": [["type": "number"], ["type": "null"]]],
            "longitude": ["anyOf": [["type": "number"], ["type": "null"]]],
            "tips": ["type": "array", "items": ["type": "string"],
                     "description": "Up to four short planning tips."],
            "source_urls": ["type": "array", "items": ["type": "string"],
                            "description": "Web pages relied on for this destination."],
        ]
        return [
            "type": "object",
            "additionalProperties": false,
            "required": fields.keys.sorted(),
            "properties": fields,
        ]
    }

    private static var planTool: [String: Any] {
        ["name": toolName,
         "description": "Save the finished trip plan. Call exactly once, after any research.",
         "strict": true,
         "input_schema": tripSchema]
    }

    private static var optionsTool: [String: Any] {
        ["name": optionsToolName,
         "description": "Save the trip options, best match first. Call exactly once, after any research.",
         "strict": true,
         "input_schema": [
            "type": "object",
            "additionalProperties": false,
            "required": ["options"],
            "properties": ["options": ["type": "array", "items": tripSchema]],
         ] as [String: Any]]
    }

    private static func requestBody(system: String, tool: [String: Any],
                                    maxSearches: Int) -> [String: Any] {
        [
            "model": model,
            "max_tokens": 16000,
            "system": system,
            "output_config": ["effort": "medium"],
            // If Claude declines on safety grounds, the API retries on
            // Anthropic's recommended fallback model instead.
            "fallbacks": "default",
            "tools": [
                ["type": "web_search_20260209", "name": "web_search", "max_uses": maxSearches],
                tool,
            ],
            "tool_choice": ["type": "auto"],
        ]
    }

    private static func send(body: [String: Any], messages: [[String: Any]],
                             apiKey: String) async throws -> Data {
        var body = body
        body["messages"] = messages

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 300      // research with web search can take a minute or two
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: .sortedKeys)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let message = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])
                .flatMap { $0["error"] as? [String: Any] }
                .flatMap { $0["message"] as? String }
            switch status {
            case 401: throw PlannerError.invalidAPIKey
            case 429, 529: throw PlannerError.service("Claude is busy right now. Try again in a minute.")
            default: throw PlannerError.service(message ?? "Claude returned an error (HTTP \(status)).")
            }
        }
        return data
    }

    // MARK: - Response

    struct ParsedResponse {
        var stopReason: String
        /// Raw content blocks, echoed back unchanged when continuing a turn.
        var content: [Any]
        /// The save tool's input, re-encoded as JSON.
        var planInput: Data?
        var sources: [String]
    }

    static func parse(_ data: Data, toolName: String = Self.toolName) throws -> ParsedResponse {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = json["content"] as? [Any] else {
            throw PlannerError.service("Claude's response couldn't be read.")
        }
        var planInput: Data?
        var sources: [String] = []
        for case let block as [String: Any] in content {
            switch block["type"] as? String {
            case "tool_use" where block["name"] as? String == toolName:
                if let input = block["input"] {
                    planInput = try JSONSerialization.data(withJSONObject: input)
                }
            case "web_search_tool_result":
                // A list on success; a single error object otherwise.
                for case let result as [String: Any] in block["content"] as? [Any] ?? [] {
                    if let url = result["url"] as? String, !sources.contains(url) {
                        sources.append(url)
                    }
                }
            default:
                break
            }
        }
        return ParsedResponse(stopReason: json["stop_reason"] as? String ?? "",
                              content: content, planInput: planInput, sources: sources)
    }

    private struct PlanInput: Decodable {
        var name: String
        var region: String
        var summary: String
        var tripTypes: [String]
        var bestMonths: [Int]
        var okMonths: [Int]
        var kidFriendly: Bool
        var permitRequired: Bool
        var budgetTier: Int
        var whyNow: String
        var latitude: Double?
        var longitude: Double?
        var tips: [String]
        // Newer fields — optional so older saved responses still decode.
        var fitReason: String?
        var travelMode: String?
        var travelHours: Double?
        var minDays: Int?
        var maxDays: Int?
        var bookAheadDays: Int?
        var anchorBooking: String?
        var international: Bool?
        var headsUp: String?
        var sourceUrls: [String]?
    }

    private struct OptionsInput: Decodable {
        var options: [PlanInput]
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    static func decodePlan(_ data: Data) throws -> TripPlan {
        plan(from: try decoder.decode(PlanInput.self, from: data))
    }

    static func decodeOptions(_ data: Data) throws -> [TripPlan] {
        try decoder.decode(OptionsInput.self, from: data).options.map(plan(from:))
    }

    private static func plan(from input: PlanInput) -> TripPlan {
        var coordinate: Coordinate?
        if let lat = input.latitude, let lon = input.longitude,
           (-90...90).contains(lat), (-180...180).contains(lon) {
            coordinate = Coordinate(latitude: lat, longitude: lon)
        }
        let minDays = max(0, input.minDays ?? 0)
        let maxDays = max(minDays, input.maxDays ?? 0)
        let mode = TravelMode(rawValue: input.travelMode ?? "") ?? .unknown
        let destination = Destination(
            id: UUID().uuidString,
            name: input.name,
            region: input.region,
            summary: input.summary,
            tripTypes: input.tripTypes.compactMap(TripType.init(rawValue:)),
            monthFit: Destination.monthFit(prime: input.bestMonths, shoulder: input.okMonths),
            kidFriendly: input.kidFriendly,
            permitRequired: input.permitRequired,
            driveableHint: mode == .drive,
            budgetTier: min(max(input.budgetTier, 1), 3),
            whyNow: input.whyNow,
            coordinate: coordinate,
            travelMode: mode,
            travelHours: max(0, input.travelHours ?? 0),
            minDays: minDays,
            maxDays: maxDays,
            bookAheadDays: max(0, input.bookAheadDays ?? 0),
            anchorBooking: input.anchorBooking ?? "",
            headsUp: input.headsUp ?? "",
            international: input.international ?? false)
        let sources = (input.sourceUrls ?? []).filter {
            $0.hasPrefix("https://") || $0.hasPrefix("http://")
        }
        return TripPlan(destination: destination, tips: Array(input.tips.prefix(4)),
                        sources: Array(sources.prefix(6)), notice: nil,
                        fitReason: input.fitReason ?? "")
    }
}

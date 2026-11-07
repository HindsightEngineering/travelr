import Foundation

/// Plans a trip with Claude, which can search the web for current details
/// (seasons, permits, booking windows, event dates).
///
/// Raw HTTP to the Messages API — there's no official Anthropic Swift SDK.
///
/// The plan comes back through a strict `save_trip_plan` tool rather than a
/// JSON response format: web search answers carry citations, and a strict
/// tool keeps the plan's shape guaranteed alongside them. Claude Opus 5.5
/// doesn't allow *forcing* a tool call, so the prompt asks for it and the
/// code nudges once if it's skipped.
nonisolated enum ClaudeTripPlanner {

    static let keychainAccount = "anthropic-api-key"

    private static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    private static let model = "claude-opus-5-5"
    private static let toolName = "save_trip_plan"

    static func plan(prompt: String, apiKey: String) async throws -> TripPlan {
        var messages: [[String: Any]] = [["role": "user", "content": prompt]]
        var sources: [String] = []
        var nudged = false

        // A few rounds at most: web search can pause a long turn
        // ("pause_turn"), and Claude may need one reminder to save.
        for _ in 0..<4 {
            let data = try await send(messages: messages, apiKey: apiKey)
            let response = try parse(data)
            sources += response.sources.filter { !sources.contains($0) }

            if let input = response.planInput {
                var plan = try decodePlan(input)
                plan.sources = Array(sources.prefix(8))
                return plan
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
                                 "content": "Please call \(toolName) now with your best plan."])
            }
        }
        throw PlannerError.noPlan
    }

    // MARK: - Request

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

    private static var requestBody: [String: Any] {
        let months = Array(1...12)
        let schema: [String: Any] = [
            "type": "object",
            "additionalProperties": false,
            "required": ["name", "region", "summary", "trip_types", "best_months", "ok_months",
                         "kid_friendly", "permit_required", "budget_tier", "why_now",
                         "latitude", "longitude", "tips"],
            "properties": [
                "name": ["type": "string", "description": "Destination name, e.g. \"Lost Coast Trail\"."],
                "region": ["type": "string", "description": "State or province and country, e.g. \"Northern California\"."],
                "summary": ["type": "string", "description": "One or two sentences describing the trip."],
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
                "latitude": ["anyOf": [["type": "number"], ["type": "null"]]],
                "longitude": ["anyOf": [["type": "number"], ["type": "null"]]],
                "tips": ["type": "array", "items": ["type": "string"],
                         "description": "Up to four short planning tips."],
            ],
        ]
        return [
            "model": model,
            "max_tokens": 16000,
            "system": systemPrompt,
            "output_config": ["effort": "medium"],
            // If Claude declines on safety grounds, the API retries on
            // Anthropic's recommended fallback model instead.
            "fallbacks": "default",
            "tools": [
                ["type": "web_search_20260209", "name": "web_search", "max_uses": 5],
                ["name": toolName,
                 "description": "Save the finished trip plan. Call exactly once, after any research.",
                 "strict": true,
                 "input_schema": schema],
            ],
            "tool_choice": ["type": "auto"],
        ]
    }

    private static func send(messages: [[String: Any]], apiKey: String) async throws -> Data {
        var body = requestBody
        body["messages"] = messages

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 300      // research with web search can take a minute or two
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let message = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])
                .flatMap { $0["error"] as? [String: Any] }
                .flatMap { $0["message"] as? String }
            switch status {
            case 401, 403: throw PlannerError.invalidAPIKey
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
        /// The save_trip_plan tool input, re-encoded as JSON.
        var planInput: Data?
        var sources: [String]
    }

    static func parse(_ data: Data) throws -> ParsedResponse {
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
    }

    static func decodePlan(_ data: Data) throws -> TripPlan {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let input = try decoder.decode(PlanInput.self, from: data)

        var coordinate: Coordinate?
        if let lat = input.latitude, let lon = input.longitude,
           (-90...90).contains(lat), (-180...180).contains(lon) {
            coordinate = Coordinate(latitude: lat, longitude: lon)
        }
        let destination = Destination(
            id: UUID().uuidString,
            name: input.name,
            region: input.region,
            summary: input.summary,
            tripTypes: input.tripTypes.compactMap(TripType.init(rawValue:)),
            monthFit: Destination.monthFit(prime: input.bestMonths, shoulder: input.okMonths),
            kidFriendly: input.kidFriendly,
            permitRequired: input.permitRequired,
            driveableHint: false,
            budgetTier: min(max(input.budgetTier, 1), 3),
            whyNow: input.whyNow,
            coordinate: coordinate)
        return TripPlan(destination: destination, tips: Array(input.tips.prefix(4)),
                        sources: [], notice: nil)
    }
}

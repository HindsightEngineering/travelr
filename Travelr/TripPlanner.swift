import Foundation
import FoundationModels

// MARK: - Engine choice

/// Which model turns a few words of notes into a full trip idea.
nonisolated enum PlannerEngine: String, CaseIterable, Identifiable, Sendable {
    case onDevice
    case appleCloud
    case claude

    static let storageKey = "plannerEngine"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .onDevice: "Apple Intelligence (on device)"
        case .appleCloud: "Apple Private Cloud Compute"
        case .claude: "Claude + web search"
        }
    }

    var shortName: String {
        switch self {
        case .onDevice: "Apple Intelligence"
        case .appleCloud: "Private Cloud Compute"
        case .claude: "Claude"
        }
    }

    var detail: String {
        switch self {
        case .onDevice:
            "Private and free, works offline. Uses general knowledge only — it can't look anything up."
        case .appleCloud:
            "A larger Apple model run privately in Apple's cloud. Free with a daily limit, no web search. Needs Apple to enable Private Cloud Compute for this app; otherwise plans fall back to the on-device model."
        case .claude:
            "Claude Opus 5.5 checks current details on the web — seasons, permits, booking windows, event dates — and links its sources. Uses your Anthropic API key; each plan is billed to your account."
        }
    }

    /// What the planner is doing, for the progress label.
    var workingLabel: String {
        self == .claude ? "Researching on the web…" : "Planning…"
    }
}

// MARK: - Result

nonisolated struct TripPlan: Identifiable, Sendable {
    var destination: Destination
    var tips: [String]
    /// Web pages the plan was based on (Claude only).
    var sources: [String]
    /// Set when the planner had to fall back, so the UI can say so.
    var notice: String?
    /// Why this option matches what the traveler described (options only).
    var fitReason: String = ""

    var id: String { destination.id }
}

/// Several destinations for one description, best match first.
nonisolated struct TripOptions: Sendable {
    var plans: [TripPlan]
    var notice: String?
}

nonisolated enum PlannerError: LocalizedError {
    case unavailable(String)
    case missingAPIKey
    case invalidAPIKey
    case refused
    case noPlan
    case service(String)

    var errorDescription: String? {
        switch self {
        case .unavailable(let message): message
        case .missingAPIKey: "Add your Anthropic API key in Settings → Trip Planner to plan with Claude."
        case .invalidAPIKey: "Anthropic rejected the API key. Check it in Settings → Trip Planner."
        case .refused: "Claude declined to plan this trip. Try rewording the notes."
        case .noPlan: "The planner didn't return a trip. Try adding a little more detail to the notes."
        case .service(let message): message
        }
    }
}

// MARK: - Planner

nonisolated enum TripPlanner {

    /// Builds out one idea — used for "Build Out" on a saved idea, where
    /// the destination is already chosen.
    ///
    /// - Parameters:
    ///   - notes: the person's own words, however short.
    ///   - existing: details already saved, when building out an idea
    ///     that exists — the planner keeps them unless the notes disagree.
    static func plan(notes: String, existing: Destination?,
                     engine: PlannerEngine, homeName: String? = nil) async throws -> TripPlan {
        let prompt = prompt(notes: notes, existing: existing, homeName: homeName)
        switch engine {
        case .claude:
            return try await ClaudeTripPlanner.plan(prompt: prompt, apiKey: try claudeKey())

        case .appleCloud:
            do {
                return try await planWithApple(prompt: prompt, cloud: true)
            } catch {
                // No entitlement, no network, or quota spent — the on-device
                // model can still produce a decent plan.
                var plan = try await planWithApple(prompt: prompt, cloud: false)
                plan.notice = "Private Cloud Compute wasn't available, so this was planned on device."
                return plan
            }

        case .onDevice:
            return try await planWithApple(prompt: prompt, cloud: false)
        }
    }

    /// Several destinations that match a description ("drive to play in
    /// the snow with toddlers"), so the person can choose rather than get
    /// one answer.
    ///
    /// - Parameter savedNames: names already in the trip list; the model
    ///   may include one if it fits, so it shows as "already saved".
    static func options(notes: String, engine: PlannerEngine,
                        savedNames: [String] = [], homeName: String? = nil) async throws -> TripOptions {
        switch engine {
        case .claude:
            let prompt = optionsPrompt(notes: notes, count: 5, savedNames: savedNames, homeName: homeName)
            let plans = try await ClaudeTripPlanner.options(prompt: prompt, apiKey: try claudeKey())
            return TripOptions(plans: plans, notice: nil)

        case .appleCloud:
            do {
                let prompt = optionsPrompt(notes: notes, count: 5, savedNames: savedNames, homeName: homeName)
                return TripOptions(plans: try await optionsWithApple(prompt: prompt, cloud: true), notice: nil)
            } catch {
                var result = try await onDeviceOptions(notes: notes, savedNames: savedNames, homeName: homeName)
                result.notice = "Private Cloud Compute wasn't available, so these were planned on device."
                return result
            }

        case .onDevice:
            return try await onDeviceOptions(notes: notes, savedNames: savedNames, homeName: homeName)
        }
    }

    /// The on-device model has a small context window, so it's asked for
    /// three options, and retried smaller if the first try doesn't fit.
    private static func onDeviceOptions(notes: String, savedNames: [String],
                                        homeName: String?) async throws -> TripOptions {
        do {
            let prompt = optionsPrompt(notes: notes, count: 3,
                                       savedNames: Array(savedNames.prefix(40)), homeName: homeName)
            return TripOptions(plans: try await optionsWithApple(prompt: prompt, cloud: false), notice: nil)
        } catch let error as PlannerError {
            throw error
        } catch {
            let prompt = optionsPrompt(notes: notes, count: 2, savedNames: [], homeName: homeName)
            return TripOptions(plans: try await optionsWithApple(prompt: prompt, cloud: false), notice: nil)
        }
    }

    private static func claudeKey() throws -> String {
        guard let key = KeychainStore.string(for: ClaudeTripPlanner.keychainAccount),
              !key.isEmpty else { throw PlannerError.missingAPIKey }
        return key
    }

    // MARK: Prompts

    static func prompt(notes: String, existing: Destination?, homeName: String? = nil) -> String {
        var text = "Trip notes from the traveler:\n\(notes.trimmingCharacters(in: .whitespacesAndNewlines))"
        if let existing {
            var known: [String] = []
            if !existing.name.isEmpty { known.append("Name: \(existing.name)") }
            if !existing.region.isEmpty { known.append("Region: \(existing.region)") }
            if !existing.summary.isEmpty { known.append("Summary: \(existing.summary)") }
            if !existing.tripTypes.isEmpty {
                known.append("Trip types: \(existing.tripTypes.map(\.rawValue).joined(separator: ", "))")
            }
            let best = existing.monthFit.filter { $0.value == .prime }.keys.sorted()
            if !best.isEmpty { known.append("Best months: \(best.map(String.init).joined(separator: ", "))") }
            if !known.isEmpty {
                text += "\n\nAlready saved for this idea (keep these unless the notes clearly say otherwise):\n"
                    + known.joined(separator: "\n")
            }
        }
        if let homeName, !homeName.isEmpty {
            text += "\n\nThe traveler lives in \(homeName). Travel time is one way from there."
        }
        return text
    }

    static func optionsPrompt(notes: String, count: Int, savedNames: [String],
                              homeName: String?) -> String {
        var text = """
            The traveler describes the trip they want:
            \(notes.trimmingCharacters(in: .whitespacesAndNewlines))

            Suggest \(count) different destinations that match, best match first.
            """
        if let homeName, !homeName.isEmpty {
            text += "\n\nThe traveler lives in \(homeName). Travel time is one way from there."
        }
        let saved = savedNames.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if !saved.isEmpty {
            text += "\n\nTrips they've already saved. Include one only if it fits the description well, using its exact name:\n"
                + saved.map { "- \($0)" }.joined(separator: "\n")
        }
        return text
    }

    // MARK: Apple models

    /// One destination, with what the Finder ranks on and the plan needs.
    @Generable
    struct TripOptionDraft {
        @Guide(description: "The destination's name, e.g. \"Big Bear Lake\" or \"Puerto Vallarta & Yelapa\".")
        var name: String

        @Guide(description: "State or province and country, e.g. \"Southern California\" or \"Jalisco, Mexico\".")
        var region: String

        @Guide(description: "One or two sentences describing the trip.")
        var summary: String

        @Guide(description: "One sentence on why this destination matches what the traveler described.")
        var fitReason: String

        @Guide(description: "The kinds of trip this is. Choose one or more.",
               .element(.anyOf(TripType.allCases.map(\.rawValue))))
        var tripTypes: [String]

        @Guide(description: "Months (1 = January … 12 = December) with the best conditions.",
               .element(.range(1...12)))
        var bestMonths: [Int]

        @Guide(description: "Months that are workable but not ideal. Must not repeat any of bestMonths.",
               .element(.range(1...12)))
        var okMonths: [Int]

        @Guide(description: "True if the trip is reasonable with young children.")
        var kidFriendly: Bool

        @Guide(description: "True if a permit, reservation lottery, or ticket is required.")
        var permitRequired: Bool

        @Guide(description: "Cost: 1 = cheap, 2 = moderate, 3 = expensive.", .range(1...3))
        var budgetTier: Int

        @Guide(description: "A short reason the best months are the time to go.")
        var whyNow: String

        @Guide(description: "How to get there from home.", .anyOf(["drive", "nonstop", "connecting"]))
        var travelMode: String

        @Guide(description: "Rough one-way travel time from home, in hours.", .range(0...30))
        var travelHours: Int

        @Guide(description: "Shortest sensible trip length, in days.", .range(1...30))
        var minDays: Int

        @Guide(description: "Longest sensible trip length, in days.", .range(1...30))
        var maxDays: Int

        @Guide(description: "How many days before the trip the key booking (lodging, permit or flights) should be made. 0 if nothing needs booking ahead.",
               .range(0...365))
        var bookAheadDays: Int

        @Guide(description: "What to book first, e.g. \"Campsite on recreation.gov\". Empty if nothing.")
        var anchorBooking: String

        @Guide(description: "True if it needs a passport from the traveler's home country.")
        var international: Bool

        @Guide(description: "A safety or timing caveat worth knowing before choosing. Empty if none.")
        var headsUp: String

        @Guide(description: "Up to four short, practical planning tips: booking windows, permits, what to pack, where to stay.",
               .maximumCount(4))
        var tips: [String]
    }

    @Generable
    struct TripOptionList {
        @Guide(description: "Distinct destinations that match the description, best match first. Vary the region or style so the traveler has a real choice.",
               .maximumCount(5))
        var options: [TripOptionDraft]
    }

    private static let appleInstructions = """
        You turn a traveler's short notes into one concrete trip idea. Keep \
        the destination they describe; if the notes are vague ("somewhere \
        warm in February"), choose the single best-fitting destination. \
        Use well-known seasonality for the best and workable months. Be \
        accurate and brief.
        """

    private static let appleOptionsInstructions = """
        You suggest trips for a traveler who describes what they want in a \
        few words. Give genuinely different destinations that each match \
        the whole description. If the description names a specific place, \
        make it the first option and add close alternatives. Use well-known \
        seasonality and typical travel times. Be accurate and brief; leave \
        a text field empty rather than guess.
        """

    private static func makeSession(cloud: Bool, instructions: String) throws -> LanguageModelSession {
        if cloud {
            let model = PrivateCloudComputeLanguageModel()
            guard model.isAvailable else {
                throw PlannerError.unavailable("Private Cloud Compute isn't available.")
            }
            return LanguageModelSession(model: model, instructions: instructions)
        }
        guard AITripAnalyzer.isAvailable else {
            throw PlannerError.unavailable(
                "Apple Intelligence isn't available on this device. Choose Claude in Settings → Trip Planner, or save the notes and fill in the details yourself.")
        }
        return LanguageModelSession(instructions: instructions)
    }

    private static func planWithApple(prompt: String, cloud: Bool) async throws -> TripPlan {
        let session = try makeSession(cloud: cloud, instructions: appleInstructions)
        let response = try await session.respond(to: prompt, generating: TripOptionDraft.self)
        return plan(from: response.content)
    }

    private static func optionsWithApple(prompt: String, cloud: Bool) async throws -> [TripPlan] {
        let session = try makeSession(cloud: cloud, instructions: appleOptionsInstructions)
        let response = try await session.respond(to: prompt, generating: TripOptionList.self)
        let plans = dedupe(response.content.options.map(plan(from:)))
        guard !plans.isEmpty else { throw PlannerError.noPlan }
        return plans
    }

    static func plan(from d: TripOptionDraft) -> TripPlan {
        let minDays = max(1, min(d.minDays, d.maxDays))
        let destination = Destination(
            id: UUID().uuidString,
            name: d.name,
            region: d.region,
            summary: d.summary,
            tripTypes: d.tripTypes.compactMap(TripType.init(rawValue:)),
            monthFit: Destination.monthFit(prime: d.bestMonths, shoulder: d.okMonths),
            kidFriendly: d.kidFriendly,
            permitRequired: d.permitRequired,
            driveableHint: d.travelMode == "drive",
            budgetTier: min(max(d.budgetTier, 1), 3),
            whyNow: d.whyNow,
            coordinate: nil,
            travelMode: TravelMode(rawValue: d.travelMode) ?? .unknown,
            travelHours: Double(d.travelHours),
            minDays: minDays,
            maxDays: max(d.minDays, d.maxDays),
            bookAheadDays: d.bookAheadDays,
            anchorBooking: d.anchorBooking,
            headsUp: d.headsUp,
            international: d.international)
        return TripPlan(destination: destination, tips: Array(d.tips.prefix(4)),
                        sources: [], notice: nil, fitReason: d.fitReason)
    }

    /// Models sometimes repeat a destination; keep the first of each.
    static func dedupe(_ plans: [TripPlan]) -> [TripPlan] {
        var seen = Set<String>()
        return plans.filter { plan in
            let key = TripIdea.dedupKey(name: plan.destination.name, region: plan.destination.region)
            guard !plan.destination.name.isEmpty, !seen.contains(key) else { return false }
            seen.insert(key)
            return true
        }
    }
}

// MARK: - Applying a plan

extension TripIdea {
    /// Fills this idea in from a plan. A name the person already typed is
    /// kept; everything else comes from the plan.
    func apply(_ plan: TripPlan) async {
        var destination = plan.destination
        if !name.trimmingCharacters(in: .whitespaces).isEmpty {
            destination.name = name
        }
        if destination.coordinate == nil {
            destination.coordinate = await PlaceLookup.coordinate(for: destination)
        }
        update(from: destination)
        planningTips = plan.tips
        sourceLinks = plan.sources
        needsReview = destination.tripTypes.isEmpty || destination.monthFit.isEmpty
    }
}

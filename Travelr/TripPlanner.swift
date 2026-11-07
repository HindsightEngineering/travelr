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

nonisolated struct TripPlan: Sendable {
    var destination: Destination
    var tips: [String]
    /// Web pages the plan was based on (Claude only).
    var sources: [String]
    /// Set when the planner had to fall back, so the UI can say so.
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

    /// - Parameters:
    ///   - notes: the person's own words, however short.
    ///   - existing: details already saved, when building out an idea
    ///     that exists — the planner keeps them unless the notes disagree.
    static func plan(notes: String, existing: Destination?,
                     engine: PlannerEngine) async throws -> TripPlan {
        let prompt = prompt(notes: notes, existing: existing)
        switch engine {
        case .claude:
            guard let key = KeychainStore.string(for: ClaudeTripPlanner.keychainAccount),
                  !key.isEmpty else { throw PlannerError.missingAPIKey }
            return try await ClaudeTripPlanner.plan(prompt: prompt, apiKey: key)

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

    // MARK: Prompt

    static func prompt(notes: String, existing: Destination?) -> String {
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
        return text
    }

    // MARK: Apple models

    @Generable
    struct TripPlanDraft {
        var idea: AITripAnalyzer.TripIdeaAnalysis

        @Guide(description: "Up to four short, practical tips for planning this trip: booking windows, permits, what to pack, where to stay.",
               .maximumCount(4))
        var tips: [String]
    }

    private static let appleInstructions = """
        You turn a traveler's short notes into one concrete trip idea. Keep \
        the destination they describe; if the notes are vague ("somewhere \
        warm in February"), choose the single best-fitting destination. \
        Use well-known seasonality for the best and workable months. Be \
        accurate and brief.
        """

    private static func planWithApple(prompt: String, cloud: Bool) async throws -> TripPlan {
        let session: LanguageModelSession
        if cloud {
            let model = PrivateCloudComputeLanguageModel()
            guard model.isAvailable else {
                throw PlannerError.unavailable("Private Cloud Compute isn't available.")
            }
            session = LanguageModelSession(model: model, instructions: appleInstructions)
        } else {
            guard AITripAnalyzer.isAvailable else {
                throw PlannerError.unavailable(
                    "Apple Intelligence isn't available on this device. Choose Claude in Settings → Trip Planner, or save the notes and fill in the details yourself.")
            }
            session = LanguageModelSession(instructions: appleInstructions)
        }

        let response = try await session.respond(to: prompt, generating: TripPlanDraft.self)
        let idea = AITripAnalyzer.importedIdea(from: response.content.idea)
        return TripPlan(destination: idea.destination, tips: response.content.tips,
                        sources: [], notice: nil)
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

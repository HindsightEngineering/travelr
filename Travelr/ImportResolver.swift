import Foundation
import FoundationModels

/// Fills in spreadsheet cells the row mapper couldn't read — a season
/// written as "spring (dates semi-secret)", a type the synonyms don't know,
/// a missing season — using Apple's on-device model.
///
/// Only the unclear fields are touched; anything that parsed cleanly is
/// kept exactly as typed. Rows the model fills stay flagged for review, and
/// the idea's notes say what was inferred, so a guess never passes as fact.
/// Without Apple Intelligence the rows import as before: flagged, with the
/// year-round fallback.
nonisolated enum ImportResolver {

    /// Each row is a separate on-device request (a few seconds), so a big
    /// sheet with no season column doesn't stall the import; rows past this
    /// stay flagged for review.
    static let maxRows = 40

    @Generable
    struct Resolution {
        @Guide(description: "The kinds of trip this destination is. Empty if nothing supports a type.",
               .element(.anyOf(TripType.allCases.map(\.rawValue))))
        var tripTypes: [String]

        @Guide(description: "Months (1 = January … 12 = December) with the best conditions. Empty if unknown.",
               .element(.range(1...12)))
        var bestMonths: [Int]

        @Guide(description: "Workable but not ideal months. Must not repeat bestMonths. Empty if unknown.",
               .element(.range(1...12)))
        var okMonths: [Int]

        @Guide(description: "How the traveler gets there from home.",
               .anyOf(["unknown", "drive", "nonstop", "connecting"]))
        var travelMode: String

        @Guide(description: "How welcome men in femme or expressive clothing are in the general public setting.",
               .anyOf(["unknown", "celebrated", "welcome", "mixed", "notTypical"]))
        var comfort: String

        @Guide(description: "Cost: 1 cheap, 2 moderate, 3 expensive, 0 unknown.", .range(0...3))
        var budgetTier: Int

        @Guide(description: "Reasonable with young children?", .anyOf(["unknown", "yes", "no"]))
        var kidFriendly: String

        @Guide(description: "Needs a permit, reservation lottery or ticket?", .anyOf(["unknown", "yes", "no"]))
        var permitRequired: String

        @Guide(description: "One short sentence saying what you inferred and from what.")
        var note: String
    }

    private static let instructions = """
        You tidy up rows from a traveler's spreadsheet of trip destinations. \
        Some cells couldn't be read automatically. Work out what each one \
        means — a season written in words, an event's usual month, a type \
        described in the traveler's own terms. When a cell is "(blank)", \
        fill it from well-known facts about the destination if you are \
        confident; otherwise answer unknown, 0, or an empty list. \
        Distance tiers: 1 = short road trip (under about 4 hours), 2 = long \
        road trip (4–10 hours), 3 = nonstop flight, 4 = multi-stop flight. \
        Never invent details the row and common knowledge don't support.
        """

    static func resolve(_ ideas: [ImportedIdea]) async -> [ImportedIdea] {
        guard AITripAnalyzer.isAvailable, ideas.contains(where: { !$0.unclear.isEmpty }) else {
            return ideas
        }
        var resolved = ideas
        var asked = 0
        for index in resolved.indices where !resolved[index].unclear.isEmpty {
            guard asked < maxRows else { break }
            asked += 1
            if let answer = await ask(about: resolved[index]) {
                apply(answer, to: &resolved[index])
            }
        }
        return resolved
    }

    static func prompt(for idea: ImportedIdea) -> String {
        let d = idea.destination
        var lines = ["Destination: \(d.name)"]
        if !d.region.isEmpty { lines.append("Region: \(d.region)") }
        if !d.summary.isEmpty { lines.append("Summary: \(d.summary)") }
        if !d.travelLabel.isEmpty { lines.append("Travel: \(d.travelLabel)") }
        if !d.tripTypes.isEmpty {
            lines.append("Trip types already known: \(d.tripTypes.map(\.rawValue).joined(separator: ", "))")
        }
        lines.append("\nCells to interpret:")
        lines += idea.unclear.sorted { $0.key < $1.key }.map { "- \($0.key): \"\($0.value)\"" }
        if !idea.otherColumns.isEmpty {
            lines.append("\nOther columns in this row:")
            lines += idea.otherColumns.sorted { $0.key < $1.key }.map { "- \($0.key): \"\($0.value)\"" }
        }
        return lines.joined(separator: "\n")
    }

    private static func ask(about idea: ImportedIdea) async -> Resolution? {
        // A fresh session per row keeps the small context window clear.
        let session = LanguageModelSession(instructions: instructions)
        do {
            let response = try await session.respond(
                to: prompt(for: idea),
                generating: Resolution.self,
                // Interpretation, not creativity: the same sheet should
                // import the same way twice.
                options: GenerationOptions(samplingMode: .greedy))
            return response.content
        } catch {
            return nil
        }
    }

    /// Writes the model's answer into only the fields that were unclear.
    static func apply(_ answer: Resolution, to idea: inout ImportedIdea) {
        let keys = Set(idea.unclear.keys)
        var d = idea.destination
        var changed: [String] = []

        if keys.contains("Trip Types") {
            let added = answer.tripTypes.compactMap(TripType.init(rawValue:))
                .filter { !d.tripTypes.contains($0) }
            if !added.isEmpty {
                d.tripTypes += added
                changed.append("trip types")
            }
        }

        if keys.contains("Best Months"), !answer.bestMonths.isEmpty {
            let best = Set(answer.bestMonths)
            d.monthFit = Destination.monthFit(prime: Array(best).sorted(),
                                              shoulder: answer.okMonths.filter { !best.contains($0) })
            changed.append("best months")
        } else if keys.contains("OK Months"), !answer.okMonths.isEmpty {
            for month in answer.okMonths where d.monthFit[month] == nil {
                d.monthFit[month] = .shoulder
            }
            changed.append("workable months")
        }

        if keys.contains("Distance Tier"), let mode = TravelMode(rawValue: answer.travelMode),
           mode != .unknown {
            d.travelMode = mode
            d.driveableHint = mode == .drive
            if d.travelLabel.isEmpty { d.travelLabel = mode.title }
            changed.append("travel")
        }

        if keys.contains("Femme / Comfort"), let rating = ComfortRating(rawValue: answer.comfort),
           answer.comfort != "unknown" {
            d.comfort = rating
            changed.append("comfort rating")
        }

        if keys.contains("Budget"), (1...3).contains(answer.budgetTier) {
            d.budgetTier = answer.budgetTier
            changed.append("budget")
        }
        if keys.contains("Kid Friendly"), answer.kidFriendly != "unknown" {
            d.kidFriendly = answer.kidFriendly == "yes"
            changed.append("kid-friendly")
        }
        if keys.contains("Permit"), answer.permitRequired != "unknown" {
            d.permitRequired = answer.permitRequired == "yes"
            changed.append("permit")
        }

        guard !changed.isEmpty else { return }
        idea.destination = d
        // Still a guess — keep it in the review list.
        idea.needsReview = true
        let from = idea.unclear.sorted { $0.key < $1.key }
            .map { "\($0.key) \"\($0.value)\"" }
            .joined(separator: "; ")
        let note = answer.note.trimmingCharacters(in: .whitespacesAndNewlines)
        idea.importNote = "Filled in on import by on-device AI (\(changed.joined(separator: ", "))) from \(from)."
            + (note.isEmpty ? "" : " \(note)")
    }
}

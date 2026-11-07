import Foundation
import CoreGraphics
import FoundationModels

/// ============================================================
/// AI TRIP ANALYZER — adapted from Coriander's AIRecipeAnalyzer
/// ============================================================
/// Reads a PDF page or photo the way a person does: by LOOKING at it,
/// with the OCR text alongside for exact spellings. One file can hold
/// several ideas (a "10 winter getaways" printout, a screenshot of a
/// list), so the model returns a list.
///
/// Unlike recipes, the season is allowed to come from general knowledge
/// when the page doesn't say — a photo captioned "Kalalau Trail" has no
/// months on it, but the dry season is well known. Everything else is
/// copied from the page, not invented.
///
/// Fully optional: devices without Apple Intelligence get nil back and
/// TripImportManager saves a "needs review" placeholder instead.
nonisolated enum AITripAnalyzer {

    @Generable
    struct TripIdeaAnalysis {
        @Guide(description: "The destination's name, e.g. \"Lost Coast Trail\" or \"Palm Springs\".")
        var name: String

        @Guide(description: "Where it is: state or province and country, e.g. \"Northern California\" or \"Jalisco, Mexico\".")
        var region: String

        @Guide(description: "One or two sentences describing the trip, based on the page.")
        var summary: String

        @Guide(description: "The kinds of trip this is. Choose one or more.",
               .element(.anyOf(TripType.allCases.map(\.rawValue))))
        var tripTypes: [String]

        @Guide(description: "Months (1 = January … 12 = December) with the best conditions for this trip. Use the page if it says; otherwise use well-known seasonality.",
               .element(.range(1...12)))
        var bestMonths: [Int]

        @Guide(description: "Months that are workable but not ideal. Must not repeat any of bestMonths.",
               .element(.range(1...12)))
        var okMonths: [Int]

        @Guide(description: "True if the trip is reasonable with young children.")
        var kidFriendly: Bool

        @Guide(description: "True if the page says a permit, reservation lottery, or ticket is required.")
        var permitRequired: Bool

        @Guide(description: "Cost: 1 = cheap, 2 = moderate, 3 = expensive.", .range(1...3))
        var budgetTier: Int

        @Guide(description: "A short reason the best months are the time to go.")
        var whyNow: String
    }

    @Generable
    struct TripIdeaList {
        @Guide(description: "Each distinct destination described. Empty if the page has no trip ideas.",
               .maximumCount(12))
        var ideas: [TripIdeaAnalysis]
    }

    static var isAvailable: Bool {
        SystemLanguageModel.default.availability == .available
    }

    /// - Returns: nil whenever the model is unavailable or the request
    ///   fails, so the caller keeps its own fallback as the floor.
    static func analyze(image: CGImage?, text: String) async -> [ImportedIdea]? {
        guard isAvailable else { return nil }

        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Nothing to look at AND nothing to read — don't spin up a session.
        guard image != nil || !text.isEmpty else { return nil }

        let session = LanguageModelSession {
            """
            You read travel material — guidebook pages, printouts, \
            screenshots, photos, and spreadsheets — and pull out each trip \
            destination it describes.

            When OCR text is supplied alongside an image, trust the image \
            for structure and the OCR text for exact spellings and numbers.

            Copy names, regions, and details from the page. Do not invent \
            destinations that aren't there. The only thing you may fill in \
            from general knowledge is the best and workable months, when \
            the page doesn't give them.
            """
        }

        do {
            let response = try await session.respond(
                generating: TripIdeaList.self,
                // Greedy: this is extraction, not creative writing — the
                // same file should produce the same ideas twice.
                options: GenerationOptions(samplingMode: .greedy)
            ) {
                "List the trip destinations described here."

                if let image {
                    Attachment(image).label("page")
                }

                if !text.isEmpty {
                    // Capped so a long document doesn't crowd the context
                    // window.
                    """
                    Text recognized from the same file:

                    \(String(text.prefix(3000)))
                    """
                }
            }
            return response.content.ideas.map(Self.importedIdea(from:))
        } catch {
            return nil
        }
    }

    /// Also used by TripPlanner, which asks for the same fields.
    static func importedIdea(from a: TripIdeaAnalysis) -> ImportedIdea {
        let types = a.tripTypes.compactMap(TripType.init(rawValue:))
        let fit = Destination.monthFit(prime: a.bestMonths, shoulder: a.okMonths)
        let destination = Destination(
            id: UUID().uuidString,
            name: a.name,
            region: a.region,
            summary: a.summary,
            tripTypes: types,
            monthFit: fit,
            kidFriendly: a.kidFriendly,
            permitRequired: a.permitRequired,
            driveableHint: false,
            budgetTier: min(max(a.budgetTier, 1), 3),
            whyNow: a.whyNow,
            coordinate: nil)
        // Without a type or a season the recommender can never pick it.
        return ImportedIdea(destination: destination,
                            needsReview: types.isEmpty || fit.isEmpty)
    }
}

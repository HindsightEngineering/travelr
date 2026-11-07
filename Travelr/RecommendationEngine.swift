import Foundation

// MARK: - User Selections

nonisolated struct TripQuery: Sendable {
    var months: Set<Int>              // 1–12; multiple allowed ("spring" = [3,4,5])
    var tripTypes: Set<TripType>
    var kidsComingAlong: Bool = false
    var preferDriveable: Bool = false
    var maxBudgetTier: Int = 3
}

// MARK: - Result

nonisolated struct ScoredDestination: Identifiable, Sendable {
    let destination: Destination
    let score: Int
    let bestMonth: Int
    /// Resolved against the home location at ranking time, so the card
    /// shows the same answer the score was based on.
    let isDriveable: Bool

    var id: String { destination.id }
}

// MARK: - Engine

nonisolated enum RecommendationEngine {

    /// Returns destinations ranked best-first. Deterministic and easy to unit test.
    static func recommend(for query: TripQuery,
                          from pool: [Destination] = SeedData.destinations,
                          home: HomeBase? = nil) -> [ScoredDestination] {

        pool.compactMap { dest -> ScoredDestination? in
            // Hard filters ------------------------------------------------
            guard !query.tripTypes.isDisjoint(with: dest.tripTypes) else { return nil }
            guard dest.budgetTier <= query.maxBudgetTier else { return nil }
            if query.kidsComingAlong && !dest.kidFriendly { return nil }

            // Month fit: take the best fit across the selected months. On a
            // tie the EARLIER month wins — iterating a Set has no stable
            // order, so without this the "best month" could change between
            // launches.
            let (bestMonth, monthScore) = query.months
                .map { ($0, dest.fit(forMonth: $0).rawValue) }
                .max { a, b in a.1 != b.1 ? a.1 < b.1 : a.0 > b.0 } ?? (0, 0)

            guard monthScore > 0 else { return nil }   // out of season entirely

            // Soft scoring -------------------------------------------------
            var score = monthScore

            // Reward matching more than one selected trip type
            let typeMatches = query.tripTypes.intersection(Set(dest.tripTypes)).count
            score += (typeMatches - 1) * 15

            let driveable = dest.isDriveable(from: home)
            if query.preferDriveable && driveable { score += 20 }

            return ScoredDestination(destination: dest, score: score,
                                     bestMonth: bestMonth, isDriveable: driveable)
        }
        // Name breaks score ties so equal matches always list in the same order.
        .sorted {
            $0.score != $1.score
                ? $0.score > $1.score
                : $0.destination.name.localizedStandardCompare($1.destination.name) == .orderedAscending
        }
    }
}

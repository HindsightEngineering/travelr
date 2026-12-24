import Foundation

// MARK: - User Selections

/// Trip length buckets from We Should Go's "How long" filter, in days.
nonisolated enum TripLength: String, CaseIterable, Identifiable, Sendable {
    case any, longWeekend, week, bigTrip

    var id: String { rawValue }

    var title: String {
        switch self {
        case .any: "Any length"
        case .longWeekend: "Long weekend"
        case .week: "A week"
        case .bigTrip: "Big trip"
        }
    }

    var days: ClosedRange<Int>? {
        switch self {
        case .any: nil
        case .longWeekend: 2...4
        case .week: 5...8
        case .bigTrip: 9...30
        }
    }
}

/// We Should Go's "Travel" filter.
nonisolated enum TravelLimit: String, CaseIterable, Identifiable, Sendable {
    case any, driveOnly, driveOrNonstop

    var id: String { rawValue }

    var title: String {
        switch self {
        case .any: "Drive or fly"
        case .driveOnly: "Drive only"
        case .driveOrNonstop: "Drive or nonstop"
        }
    }
}

nonisolated enum ComfortFilter: String, CaseIterable, Identifiable, Sendable {
    case any, welcomeOrBetter, celebratedOnly, hideNotTypical

    var id: String { rawValue }

    var title: String {
        switch self {
        case .any: "Any"
        case .welcomeOrBetter: "Welcome or better"
        case .celebratedOnly: "Celebrated only"
        case .hideNotTypical: "Hide \u{201C}Not typical\u{201D}"
        }
    }

    func allows(_ rating: ComfortRating) -> Bool {
        switch self {
        case .any: true
        case .welcomeOrBetter: rating == .celebrated || rating == .welcome
        case .celebratedOnly: rating == .celebrated
        case .hideNotTypical: rating != .notTypical
        }
    }
}

nonisolated struct TripQuery: Sendable {
    /// 1–12; multiple allowed ("spring" = [3,4,5]). Empty = any time: each
    /// destination is placed in its next peak month.
    var months: Set<Int>
    /// Any of these. Empty = any kind of trip.
    var tripTypes: Set<TripType>
    var kidsComingAlong: Bool = false
    var preferDriveable: Bool = false
    var maxBudgetTier: Int = 3

    // From We Should Go's curated-picks filters.
    /// nil = not specified (every destination suits).
    var party: TravelParty? = nil
    var length: TripLength = .any
    var travelLimit: TravelLimit = .any
    /// Upper limit on the low end of the trip's cost for this party.
    var maxBudgetDollars: Int? = nil
    var comfort: ComfortFilter = .any
    /// Used to hold back trips that need older kids.
    var youngestChildBirth: Date? = nil

    var bringsKids: Bool { kidsComingAlong || party == .family }
}

// MARK: - Result

nonisolated struct ScoredDestination: Identifiable, Sendable {
    let destination: Destination
    let score: Int
    let bestMonth: Int
    /// Resolved against the home location at ranking time, so the card
    /// shows the same answer the score was based on.
    let isDriveable: Bool
    /// Short reasons it ranked where it did ("Peak season", "Fits a week").
    var reasons: [String] = []
    /// First Saturday of `bestMonth` in the coming year — the default start
    /// when adding to the plan.
    var suggestedStart: Date? = nil
    /// When the anchor booking should be made for that start.
    var bookBy: Date? = nil
    var isBookingLate: Bool = false

    var id: String { destination.id }
}

/// A destination that fits everything except the kids' ages.
nonisolated struct WaitingPick: Identifiable, Sendable {
    let destination: Destination
    let neededAge: Int
    var id: String { destination.id }
}

nonisolated struct RankedResults: Sendable {
    var matches: [ScoredDestination]
    var laterWhenKidsOlder: [WaitingPick]
}

// MARK: - Engine

nonisolated enum RecommendationEngine {

    /// Returns destinations ranked best-first. Deterministic and easy to unit test.
    static func recommend(for query: TripQuery,
                          from pool: [Destination] = SeedData.destinations,
                          home: HomeBase? = nil,
                          today: Date = .now) -> [ScoredDestination] {
        rank(for: query, from: pool, home: home, today: today).matches
    }

    static func rank(for query: TripQuery,
                     from pool: [Destination] = SeedData.destinations,
                     home: HomeBase? = nil,
                     today: Date = .now) -> RankedResults {
        var matches: [ScoredDestination] = []
        var waiting: [WaitingPick] = []
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: today)

        for dest in pool {
            // Hard filters ------------------------------------------------
            if !query.tripTypes.isEmpty && query.tripTypes.isDisjoint(with: dest.tripTypes) { continue }
            guard dest.budgetTier <= query.maxBudgetTier else { continue }
            if query.bringsKids && !dest.kidFriendly { continue }
            if let party = query.party, !dest.suits(party) { continue }
            guard query.comfort.allows(dest.comfort) else { continue }

            let driveable = dest.isDriveable(from: home)
            switch query.travelLimit {
            case .any: break
            case .driveOnly:
                let drives = dest.travelMode == .drive || (dest.travelMode == .unknown && driveable)
                if !drives { continue }
            case .driveOrNonstop:
                if dest.travelMode == .connecting { continue }
            }

            if let limit = query.maxBudgetDollars,
               let cost = dest.cost(for: query.party ?? .family),
               cost.lowerBound > limit { continue }

            // Month fit: take the best fit across the selected months. On a
            // tie the EARLIER month wins — iterating a Set has no stable
            // order, so without this the "best month" could change between
            // launches.
            var reasons: [String] = []
            let bestMonth: Int
            var score: Int
            if query.months.isEmpty {
                // Any time: the next peak month from today.
                guard let next = nextMonth(in: dest, fit: .prime, after: today)
                        ?? nextMonth(in: dest, fit: .shoulder, after: today) else { continue }
                bestMonth = next
                score = dest.fit(forMonth: next).rawValue
            } else {
                let (month, monthScore) = query.months
                    .map { ($0, dest.fit(forMonth: $0).rawValue) }
                    .max { a, b in a.1 != b.1 ? a.1 < b.1 : a.0 > b.0 } ?? (0, 0)
                guard monthScore > 0 else { continue }   // out of season entirely
                bestMonth = month
                score = monthScore
            }
            reasons.append(dest.fit(forMonth: bestMonth) == .prime ? "Peak season" : "Shoulder season")

            let start = firstSaturday(ofMonth: bestMonth, onOrAfter: today)

            // Kids old enough on the trip date?
            if query.bringsKids, let born = query.youngestChildBirth, let start {
                let age = FinderSettings.age(born: born, on: start)
                if age < dest.minKidAge {
                    waiting.append(WaitingPick(destination: dest, neededAge: dest.minKidAge))
                    continue
                }
                if dest.minKidAge == 0 && age < 4 { reasons.append("Toddler-friendly") }
            }

            // Soft scoring -------------------------------------------------
            // Reward matching more than one selected trip type
            let matched = TripType.allCases.filter {
                query.tripTypes.contains($0) && dest.tripTypes.contains($0)
            }
            if !matched.isEmpty {
                score += (matched.count - 1) * 15
                reasons += matched.map(\.rawValue)
            }

            if query.preferDriveable && driveable {
                score += 20
                reasons.append("Driveable")
            }

            if let days = query.length.days, dest.maxDays > 0 {
                if dest.maxDays >= days.lowerBound && dest.minDays <= days.upperBound {
                    score += 15
                    reasons.append("Fits a \(query.length.title.lowercased())")
                } else {
                    score -= 25
                }
            }

            if dest.comfort == .celebrated { score += 4 }

            var bookBy: Date?
            var late = false
            if let start, dest.bookAheadDays > 0 {
                bookBy = calendar.date(byAdding: .day, value: -dest.bookAheadDays, to: start)
                late = (bookBy ?? start) < today
            }

            matches.append(ScoredDestination(destination: dest, score: score,
                                             bestMonth: bestMonth, isDriveable: driveable,
                                             reasons: reasons, suggestedStart: start,
                                             bookBy: bookBy, isBookingLate: late))
        }

        // Name breaks score ties so equal matches always list in the same order.
        matches.sort {
            $0.score != $1.score
                ? $0.score > $1.score
                : $0.destination.name.localizedStandardCompare($1.destination.name) == .orderedAscending
        }
        waiting.sort { $0.destination.name.localizedStandardCompare($1.destination.name) == .orderedAscending }
        return RankedResults(matches: matches, laterWhenKidsOlder: waiting)
    }

    // MARK: Dates

    /// The first Saturday of `month` that falls on or after `date`, looking
    /// up to a year ahead.
    static func firstSaturday(ofMonth month: Int, onOrAfter date: Date) -> Date? {
        guard (1...12).contains(month) else { return nil }
        let calendar = Calendar.current
        let year = calendar.component(.year, from: date)
        for candidateYear in [year, year + 1] {
            var parts = DateComponents(year: candidateYear, month: month, day: 1)
            guard let first = calendar.date(from: parts) else { continue }
            let weekday = calendar.component(.weekday, from: first)   // 1 = Sunday
            // Every Saturday counts: on December 24, "December" still means
            // this weekend, not next year.
            for day in stride(from: 1 + (7 - weekday) % 7, through: 31, by: 7) {
                parts.day = day
                guard let saturday = calendar.date(from: parts),
                      calendar.component(.month, from: saturday) == month else { break }
                if saturday >= calendar.startOfDay(for: date) { return saturday }
            }
        }
        return nil
    }

    /// The first Saturday of the destination's next peak (or else workable)
    /// month — a default start date for a new plan.
    static func suggestedStart(for dest: Destination, today: Date = .now) -> Date? {
        guard let month = nextMonth(in: dest, fit: .prime, after: today)
                ?? nextMonth(in: dest, fit: .shoulder, after: today) else { return nil }
        return firstSaturday(ofMonth: month, onOrAfter: today)
    }

    /// The soonest month with the given fit that still has a Saturday left.
    private static func nextMonth(in dest: Destination, fit: MonthFit, after date: Date) -> Int? {
        (1...12).filter { dest.fit(forMonth: $0) == fit }
            .compactMap { month in firstSaturday(ofMonth: month, onOrAfter: date).map { (month, $0) } }
            .min { $0.1 < $1.1 }?.0
    }
}

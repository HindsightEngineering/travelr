import Foundation

// MARK: - Trip Type

nonisolated enum TripType: String, CaseIterable, Identifiable, Codable, Sendable {
    case beach = "Beach"
    case backpacking = "Backpacking"
    case hotSprings = "Hot Springs"
    case snow = "Snow"
    case familyResort = "Family Resort"
    case festival = "Festival"
    case roadTrip = "Road Trip"
    // Added with the We Should Go curated picks ("vibes" there).
    case hiking = "Hiking"
    case lakes = "Swim & Lakes"
    case culture = "Culture & Food"
    case familyVisit = "Family Visit"
    // From the master destination list's 👙 column.
    case clothingOptional = "Clothing-Optional"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .beach: return "beach.umbrella"
        case .backpacking: return "figure.hiking"
        case .hotSprings: return "drop.degreesign"
        case .snow: return "snowflake"
        case .familyResort: return "figure.2.and.child.holdinghands"
        case .festival: return "sparkles"
        case .roadTrip: return "car"
        case .hiking: return "mountain.2"
        case .lakes: return "figure.pool.swim"
        case .culture: return "fork.knife"
        case .familyVisit: return "house"
        case .clothingOptional: return "sun.max"
        }
    }
}

// MARK: - Who's going

/// Who's on the trip. A destination lists the parties it suits; an empty
/// list means "anyone".
nonisolated enum TravelParty: String, CaseIterable, Identifiable, Codable, Sendable {
    case family = "family"
    case couple = "couple"
    case solo = "solo"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .family: "Whole family"
        case .couple: "Adults only (kids covered)"
        case .solo: "Just me"
        }
    }

    var shortTitle: String {
        switch self {
        case .family: "Family"
        case .couple: "Couple"
        case .solo: "Solo"
        }
    }
}

// MARK: - Getting there

nonisolated enum TravelMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case unknown = ""
    case drive = "drive"
    case nonstop = "nonstop"
    case connecting = "connecting"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .unknown: "Not set"
        case .drive: "Drive"
        case .nonstop: "Nonstop flight"
        case .connecting: "Connecting flight"
        }
    }

    var icon: String {
        switch self {
        case .unknown: "questionmark.circle"
        case .drive: "car"
        case .nonstop, .connecting: "airplane"
        }
    }
}

// MARK: - Comfort

/// How welcome expressive / femme / revealing clothing is — the We Should
/// Go "femme rating". Unknown for anything not rated yet.
nonisolated enum ComfortRating: String, CaseIterable, Identifiable, Codable, Sendable {
    case unknown = ""
    case celebrated = "celebrated"
    case welcome = "welcome"
    case mixed = "mixed"
    case notTypical = "notTypical"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .unknown: "Not rated"
        case .celebrated: "Celebrated"
        case .welcome: "Welcome"
        case .mixed: "Mixed"
        case .notTypical: "Not typical"
        }
    }

    /// Lower is more welcoming; unknown sorts after the rated ones.
    var rank: Int {
        switch self {
        case .celebrated: 0
        case .welcome: 1
        case .mixed: 2
        case .notTypical: 3
        case .unknown: 4
        }
    }
}

// MARK: - Season Fit

/// How well a given month suits a destination.
nonisolated enum MonthFit: Int, Codable, Sendable {
    case prime = 100     // peak conditions
    case shoulder = 60   // doable, some tradeoffs
    case off = 0         // wrong season (closed, dangerous, miserable)
}

// MARK: - Location

nonisolated struct Coordinate: Codable, Hashable, Sendable {
    var latitude: Double
    var longitude: Double

    /// Great-circle ("as the crow flies") distance in miles. Real driving
    /// distance is longer, which is why the home settings let the person
    /// pick their own limit rather than hard-coding hours on the road.
    func miles(to other: Coordinate) -> Double {
        let earthRadiusMiles = 3958.8
        let lat1 = latitude * .pi / 180
        let lat2 = other.latitude * .pi / 180
        let dLat = lat2 - lat1
        let dLon = (other.longitude - longitude) * .pi / 180
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return earthRadiusMiles * 2 * atan2(sqrt(a), sqrt(1 - a))
    }
}

/// Where the person lives, and how far they're willing to drive.
nonisolated struct HomeBase: Hashable, Sendable {
    var coordinate: Coordinate
    var maxDriveMiles: Double
}

// MARK: - Destination

nonisolated struct Destination: Identifiable, Codable, Hashable, Sendable {
    /// Stable across launches — seed data uses a slug, imported ideas use
    /// the persisted TripIdea's identifier.
    let id: String
    var name: String
    var region: String
    var summary: String
    var tripTypes: [TripType]

    /// Month number (1–12) -> fit. Months omitted default to .off.
    var monthFit: [Int: MonthFit]

    // Attributes for secondary scoring / filtering
    var kidFriendly: Bool
    var permitRequired: Bool
    /// What the source said about driving. Only used when there's no home
    /// location set, or this destination couldn't be placed on a map.
    var driveableHint: Bool
    var budgetTier: Int           // 1 = cheap, 3 = pricey

    /// Short, month-aware pitch shown on the results card.
    var whyNow: String

    var coordinate: Coordinate?

    // Selection and planning details (ported from We Should Go's curated
    // picks). All have defaults, so older call sites and imports that
    // don't know them keep working; 0 / empty means "unknown".

    /// Short travel description, e.g. "Drive 2 hr" or "Nonstop ~6 hr".
    var travelLabel: String = ""
    var travelMode: TravelMode = .unknown
    /// One-way hours from home.
    var travelHours: Double = 0
    /// Good trip length in days (0 = unknown).
    var minDays: Int = 0
    var maxDays: Int = 0
    /// How far ahead the anchor booking (lodging, permit, flights) needs to
    /// be made.
    var bookAheadDays: Int = 0
    /// What to book first, e.g. "Campsite on recreation.gov (6 months out)".
    var anchorBooking: String = ""
    /// Youngest age (years) this suits when kids come along.
    var minKidAge: Int = 0
    /// Who it suits; empty = anyone.
    var parties: Set<TravelParty> = []
    /// Rough total cost in dollars, [low, high]; empty = unknown.
    var familyCost: [Int] = []
    var adultsCost: [Int] = []
    var comfort: ComfortRating = .unknown
    /// Safety or timing caveat worth seeing before choosing.
    var headsUp: String = ""
    var international: Bool = false
    var link: String = ""

    func fit(forMonth month: Int) -> MonthFit {
        monthFit[month] ?? .off
    }

    /// Distance from home decides when both ends are known; otherwise the
    /// source's own yes/no stands in.
    func isDriveable(from home: HomeBase?) -> Bool {
        guard let home, let coordinate else { return driveableHint }
        return home.coordinate.miles(to: coordinate) <= home.maxDriveMiles
    }

    /// Rough cost for this party: family and couple figures as given, solo
    /// at 60% of the couple figure (the We Should Go rule). Nil if unknown.
    func cost(for party: TravelParty) -> ClosedRange<Int>? {
        let pair: [Int]
        switch party {
        case .family: pair = familyCost
        case .couple: pair = adultsCost
        case .solo:
            pair = adultsCost.map { Int((Double($0) * 0.6 / 100).rounded()) * 100 }
        }
        guard pair.count == 2, pair[1] > 0 else { return nil }
        return min(pair[0], pair[1])...max(pair[0], pair[1])
    }

    /// The same destination under a fresh id — for copying a curated pick
    /// into the person's own list.
    func withNewID() -> Destination {
        Destination(id: UUID().uuidString, name: name, region: region, summary: summary,
                    tripTypes: tripTypes, monthFit: monthFit, kidFriendly: kidFriendly,
                    permitRequired: permitRequired, driveableHint: driveableHint,
                    budgetTier: budgetTier, whyNow: whyNow, coordinate: coordinate,
                    travelLabel: travelLabel, travelMode: travelMode, travelHours: travelHours,
                    minDays: minDays, maxDays: maxDays, bookAheadDays: bookAheadDays,
                    anchorBooking: anchorBooking, minKidAge: minKidAge, parties: parties,
                    familyCost: familyCost, adultsCost: adultsCost, comfort: comfort,
                    headsUp: headsUp, international: international, link: link)
    }

    func suits(_ party: TravelParty) -> Bool {
        parties.isEmpty || parties.contains(party)
    }

    /// A sensible default length in nights for a new planned trip.
    var suggestedNights: Int {
        guard maxDays > 0 else { return 3 }
        let days = Int((Double(minDays + maxDays) / 2).rounded())
        return max(1, min(maxDays, days) - 1)
    }

    /// Builds the month table from the two lists a spreadsheet or the
    /// model produces. Prime wins when a month appears in both.
    static func monthFit(prime: [Int], shoulder: [Int]) -> [Int: MonthFit] {
        var fit: [Int: MonthFit] = [:]
        for month in shoulder where (1...12).contains(month) { fit[month] = .shoulder }
        for month in prime where (1...12).contains(month) { fit[month] = .prime }
        return fit
    }
}

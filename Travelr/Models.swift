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

    func fit(forMonth month: Int) -> MonthFit {
        monthFit[month] ?? .off
    }

    /// Distance from home decides when both ends are known; otherwise the
    /// source's own yes/no stands in.
    func isDriveable(from home: HomeBase?) -> Bool {
        guard let home, let coordinate else { return driveableHint }
        return home.coordinate.miles(to: coordinate) <= home.maxDriveMiles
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

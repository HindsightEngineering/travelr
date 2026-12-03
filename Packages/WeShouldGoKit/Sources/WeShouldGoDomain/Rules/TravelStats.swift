import Foundation

/// Airport reference data (Reference Pack `airports.json`).
public struct AirportInfo: Codable, Hashable, Sendable {
    public var iata: String
    public var name: String
    public var city: String
    /// ISO 3166-1 alpha-2.
    public var country: String
    public var latitude: Double
    public var longitude: Double
    public var timeZoneID: String

    public init(iata: String, name: String, city: String, country: String, latitude: Double, longitude: Double, timeZoneID: String) {
        self.iata = iata
        self.name = name
        self.city = city
        self.country = country
        self.latitude = latitude
        self.longitude = longitude
        self.timeZoneID = timeZoneID
    }
}

public struct TripStats: Hashable, Sendable {
    public var flightSeconds: TimeInterval = 0
    public var layoverSeconds: TimeInterval = 0
    public var driveSeconds: TimeInterval = 0
    public var flightMeters: Double = 0
    public var driveMeters: Double = 0
    public var flights = 0
    public var nights = 0
    public var stays = 0
    public var countries: Set<String> = []
    /// Completed (or ended) trips are "actual"; future ones are "planned".
    public var isActual = false

    public init() {}

    public static func + (lhs: TripStats, rhs: TripStats) -> TripStats {
        var sum = lhs
        sum.flightSeconds += rhs.flightSeconds
        sum.layoverSeconds += rhs.layoverSeconds
        sum.driveSeconds += rhs.driveSeconds
        sum.flightMeters += rhs.flightMeters
        sum.driveMeters += rhs.driveMeters
        sum.flights += rhs.flights
        sum.nights += rhs.nights
        sum.stays += rhs.stays
        sum.countries.formUnion(rhs.countries)
        return sum
    }
}

public struct YearStats: Sendable {
    public struct Month: Hashable, Sendable, Identifiable {
        public var month: Int
        public var flightHours: Double
        public var driveHours: Double
        public var id: Int { month }
    }

    public var year: Int
    public var actual: TripStats
    public var planned: TripStats
    public var tripCount: Int
    public var months: [Month]

    public var total: TripStats { actual + planned }
}

/// All travel-stat math in one pure place (spec §6.20).
public enum TravelStatsCalculator {
    /// Great-circle distance in meters.
    public static func greatCircleMeters(_ a: AirportInfo, _ b: AirportInfo) -> Double {
        let radius = 6_371_008.8
        let lat1 = a.latitude * .pi / 180, lat2 = b.latitude * .pi / 180
        let dLat = lat2 - lat1
        let dLon = (b.longitude - a.longitude) * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * radius * asin(min(1, sqrt(h)))
    }

    /// Whether `travelerID` (nil = everyone) took a leg; empty assignees = everyone on the trip.
    static func includes(_ assignees: [UUID], _ travelerID: UUID?) -> Bool {
        guard let travelerID else { return true }
        return assignees.isEmpty || assignees.contains(travelerID)
    }

    /// Ideas and cancelled trips never count.
    public static func counts(_ trip: Trip) -> Bool {
        trip.status != .cancelled && trip.status != .idea && trip.start != nil
    }

    public static func stats(for trip: Trip, airports: [String: AirportInfo], traveler: UUID? = nil, today: LocalDate = .today()) -> TripStats {
        var stats = TripStats()
        stats.isActual = trip.status == .completed || (trip.end.map { $0 < today } ?? false)
        if let traveler, !trip.travelerIDs.contains(traveler) { return stats }

        let legs = trip.orderedTransports.filter { includes($0.assigneeIDs, traveler) }
        let flights = legs.filter { $0.kind == .flight }.sorted { ($0.departAt ?? .distantFuture) < ($1.departAt ?? .distantFuture) }
        for flight in flights {
            stats.flights += 1
            if let depart = flight.departAt, let arrive = flight.arriveAt, arrive > depart {
                // Real instants, so time zones are already accounted for.
                stats.flightSeconds += arrive.timeIntervalSince(depart)
            }
            let route = [flight.departAirport] + flight.connections.map(\.airport) + [flight.arriveAirport]
            let known = route.compactMap { airports[$0.uppercased()] }
            for (a, b) in zip(known, known.dropFirst()) {
                stats.flightMeters += greatCircleMeters(a, b)
            }
            for code in route.dropFirst() {
                if let country = airports[code.uppercased()]?.country { stats.countries.insert(country) }
            }
        }
        // Layovers: gaps under 24 h between consecutive flights.
        for (previous, next) in zip(flights, flights.dropFirst()) {
            if let arrive = previous.arriveAt, let depart = next.departAt {
                let gap = depart.timeIntervalSince(arrive)
                if gap > 0, gap < 24 * 3600 { stats.layoverSeconds += gap }
            }
        }
        for drive in legs where drive.kind == .drive {
            stats.driveSeconds += drive.effectiveDriveDuration ?? 0
            stats.driveMeters += drive.computedDistanceMeters ?? 0
        }
        stats.nights = trip.nights ?? 0
        stats.stays = trip.lodgings.filter { includes($0.assigneeIDs, traveler) }.count
        return stats
    }

    /// Running totals for a calendar year; trips belong to the year they start in, so the year's
    /// totals always equal the sum of its trips.
    public static func year(_ year: Int, trips: [Trip], airports: [String: AirportInfo], traveler: UUID? = nil, today: LocalDate = .today()) -> YearStats {
        var actual = TripStats()
        var planned = TripStats()
        var count = 0
        var flightByMonth = [Int: Double]()
        var driveByMonth = [Int: Double]()

        for trip in trips where counts(trip) && trip.start?.year == year {
            if let traveler, !trip.travelerIDs.contains(traveler) { continue }
            let tripStats = stats(for: trip, airports: airports, traveler: traveler, today: today)
            if tripStats.isActual { actual = actual + tripStats } else { planned = planned + tripStats }
            count += 1
            let month = trip.start?.month ?? 1
            flightByMonth[month, default: 0] += tripStats.flightSeconds / 3600
            driveByMonth[month, default: 0] += tripStats.driveSeconds / 3600
        }
        actual.isActual = true
        let months = (1...12).map { YearStats.Month(month: $0, flightHours: flightByMonth[$0] ?? 0, driveHours: driveByMonth[$0] ?? 0) }
        return YearStats(year: year, actual: actual, planned: planned, tripCount: count, months: months)
    }

    /// International = any flight lands outside the home country (falls back to the "international" tag).
    public static func isInternational(_ trip: Trip, airports: [String: AirportInfo], homeCountry: String = "US") -> Bool {
        if trip.tags.contains("international") { return true }
        return trip.transports.contains { leg in
            guard leg.kind == .flight, let country = airports[leg.arriveAirport.uppercased()]?.country else { return false }
            return country != homeCountry && !(homeCountry == "US" && country == "PR")
        }
    }
}

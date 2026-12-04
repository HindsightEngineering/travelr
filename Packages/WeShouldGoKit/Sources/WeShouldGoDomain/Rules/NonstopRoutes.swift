import Foundation

/// Nonstop routes from an origin airport, year-round or seasonal (Reference Pack `nonstop-routes.json`).
/// Schedules change often; every screen that uses this shows "verify before booking".
public struct NonstopRouteTable: Codable, Sendable {
    public struct Origin: Codable, Sendable {
        public var origin: String
        public var yearRound: [String]
        /// Destination → months (1–12) it operates.
        public var seasonal: [String: [Int]]

        public init(origin: String, yearRound: [String], seasonal: [String: [Int]] = [:]) {
            self.origin = origin
            self.yearRound = yearRound
            self.seasonal = seasonal
        }
    }

    public var origins: [Origin]

    public init(origins: [Origin]) {
        self.origins = origins
    }

    public var originCodes: [String] { origins.map(\.origin) }

    /// Months (1–12) a route operates; nil if there's no nonstop.
    public func months(from origin: String, to destination: String) -> Set<Int>? {
        guard let entry = origins.first(where: { $0.origin == origin }) else { return nil }
        if entry.yearRound.contains(destination) { return Set(1...12) }
        if let months = entry.seasonal[destination] { return Set(months) }
        return nil
    }
}

public struct NonstopDestination: Identifiable, Hashable, Sendable {
    public var airport: AirportInfo
    /// Origins with a nonstop during the window.
    public var origins: [String]
    /// Rough block time from the nearest origin (great-circle at ~800 km/h + 30 min).
    public var estimatedFlightSeconds: TimeInterval
    /// True when at least one origin only flies it part of the year.
    public var isSeasonal: Bool

    public var id: String { airport.iata }
}

public enum NonstopFinder {
    /// The calendar months a date window touches.
    public static func months(in window: ClosedRange<LocalDate>) -> Set<Int> {
        var months = Set<Int>()
        var day = LocalDate(year: window.lowerBound.year, month: window.lowerBound.month, day: 1)
        while day <= window.upperBound, months.count < 12 {
            months.insert(day.month)
            day = LocalDate(year: day.month == 12 ? day.year + 1 : day.year, month: day.month == 12 ? 1 : day.month + 1, day: 1)
        }
        return months
    }

    /// Destinations with a nonstop from any of `origins` operating in at least one month of `window`.
    public static func destinations(
        from origins: Set<String>, window: ClosedRange<LocalDate>, table: NonstopRouteTable, airports: [String: AirportInfo]
    ) -> [NonstopDestination] {
        let wanted = months(in: window)
        var byDestination: [String: (origins: [String], seasonal: Bool)] = [:]
        for origin in table.origins where origins.contains(origin.origin) {
            let destinations = Set(origin.yearRound).union(origin.seasonal.keys)
            for destination in destinations {
                guard let operating = table.months(from: origin.origin, to: destination), !operating.isDisjoint(with: wanted) else { continue }
                var entry = byDestination[destination] ?? ([], false)
                entry.origins.append(origin.origin)
                entry.seasonal = entry.seasonal || operating.count < 12
                byDestination[destination] = entry
            }
        }
        return byDestination.compactMap { code, entry -> NonstopDestination? in
            guard let airport = airports[code] else { return nil }
            let shortest = entry.origins.compactMap { airports[$0] }
                .map { TravelStatsCalculator.greatCircleMeters($0, airport) }.min() ?? 0
            return NonstopDestination(
                airport: airport, origins: entry.origins.sorted(),
                estimatedFlightSeconds: shortest / (800_000 / 3600) + 30 * 60, isSeasonal: entry.seasonal
            )
        }
        .sorted { $0.estimatedFlightSeconds < $1.estimatedFlightSeconds }
    }

    /// The airport a trip flies into: its first flight's arrival, else the nearest table airport
    /// within 150 km of the destination.
    public static func destinationAirport(for trip: Trip, airports: [String: AirportInfo]) -> String? {
        if let leg = trip.orderedTransports.first(where: { $0.kind == .flight && !$0.arriveAirport.isEmpty }) {
            return leg.arriveAirport.uppercased()
        }
        guard let lat = trip.destinationLatitude, let lon = trip.destinationLongitude else { return nil }
        return nearestAirport(latitude: lat, longitude: lon, airports: airports, withinMeters: 150_000)?.iata
    }

    public static func nearestAirport(latitude: Double, longitude: Double, airports: [String: AirportInfo], withinMeters limit: Double) -> AirportInfo? {
        let here = AirportInfo(iata: "", name: "", city: "", country: "", latitude: latitude, longitude: longitude, timeZoneID: "")
        return airports.values
            .map { ($0, TravelStatsCalculator.greatCircleMeters(here, $0)) }
            .filter { $0.1 <= limit }
            .min { $0.1 < $1.1 }?.0
    }

    /// Whether a trip is reachable nonstop from any of `origins` in its dates (any month if undated).
    public static func isReachable(_ trip: Trip, from origins: Set<String>, table: NonstopRouteTable, airports: [String: AirportInfo]) -> Bool {
        guard let destination = destinationAirport(for: trip, airports: airports) else { return false }
        let wanted: Set<Int> = if let start = trip.start { months(in: start...(trip.end ?? start)) } else { Set(1...12) }
        return origins.contains { origin in
            table.months(from: origin, to: destination).map { !$0.isDisjoint(with: wanted) } ?? false
        }
    }
}

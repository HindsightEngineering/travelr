import CoreLocation
import Foundation
import MapKit

/// What the finders look for (spec §6.13, §6.14).
public enum FinderCategory: String, CaseIterable, Sendable, Codable {
    case playground, park, zoo, aquarium, beach, amusementPark, museum, library, swimming, miniGolf, restroom
    case restaurant, cafe, bakery, foodMarket

    public static let kid: [FinderCategory] = [.playground, .park, .zoo, .aquarium, .beach, .amusementPark, .museum, .library, .swimming, .miniGolf, .restroom]
    public static let food: [FinderCategory] = [.restaurant, .cafe, .bakery, .foodMarket]

    var poiCategory: MKPointOfInterestCategory? {
        switch self {
        case .playground: nil // No playground category; found via text search plus .park.
        case .park: .park
        case .zoo: .zoo
        case .aquarium: .aquarium
        case .beach: .beach
        case .amusementPark: .amusementPark
        case .museum: .museum
        case .library: .library
        case .swimming: .swimming
        case .miniGolf: .miniGolf
        case .restroom: .restroom
        case .restaurant: .restaurant
        case .cafe: .cafe
        case .bakery: .bakery
        case .foodMarket: .foodMarket
        }
    }

    init?(_ category: MKPointOfInterestCategory?) {
        guard let category else { return nil }
        guard let match = FinderCategory.allCases.first(where: { $0.poiCategory == category }) else { return nil }
        self = match
    }

    /// Extra text queries for kid places MapKit has no category for.
    static let kidTextQueries: [(String, FinderCategory)] = [
        ("playground", .playground), ("splash pad", .playground), ("indoor playground", .playground),
        ("petting zoo", .zoo), ("children's museum", .museum),
    ]
}

public struct FoundPlace: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var category: FinderCategory
    public var coordinate: Coordinate
    public var address: String
    public var phone: String
    public var url: String
    public var mapItemIdentifier: String?
    public var straightLineMeters: Double
    public var driveSeconds: TimeInterval?

    // Route context (food along the way).
    public var routeMeters: Double?
    public var etaAtPlace: Date?
    public var detourSeconds: TimeInterval?
    public var nearPark = false
}

public struct BreakPoint: Identifiable, Hashable, Sendable {
    public var minutesIntoDrive: Int
    public var coordinate: Coordinate
    public var eta: Date
    public var routeMeters: Double
    public var id: Int { minutesIntoDrive }
}

public struct RouteFoodResult: Sendable {
    public var places: [FoundPlace]
    public var routeSeconds: TimeInterval
    public var routeMeters: Double
    public var breakPoints: [BreakPoint]
}

public enum Finders {
    /// Rough urban drive radius for "5 / 15 / 30 min" presets.
    public static func searchRadius(minutes: Int) -> CLLocationDistance {
        Double(minutes) * 800
    }

    // MARK: Near a point

    /// Kid stuff (or food) near an anchor, ranked by drive time for the closest ~15 results.
    public static func near(_ center: Coordinate, minutes: Int, categories: [FinderCategory], textFilter: String? = nil) async -> [FoundPlace] {
        let radius = searchRadius(minutes: minutes)
        var found = await search(center: center, radius: radius, categories: categories, textFilter: textFilter)
        found.sort { $0.straightLineMeters < $1.straightLineMeters }

        // ETA for the nearest 15 only (rate limits).
        let ranked = await withTaskGroup(of: (Int, TimeInterval?).self) { group in
            for (index, place) in found.prefix(15).enumerated() {
                group.addTask {
                    let eta = try? await DriveTimeService.eta(from: center, to: place.coordinate)
                    return (index, eta?.durationSeconds)
                }
            }
            var results = [Int: TimeInterval]()
            for await (index, seconds) in group {
                if let seconds { results[index] = seconds }
            }
            return results
        }
        for (index, seconds) in ranked { found[index].driveSeconds = seconds }
        let limit = Double(minutes * 60)
        return found
            .filter { ($0.driveSeconds ?? 0) <= limit * 1.2 }
            .sorted { ($0.driveSeconds ?? .infinity, $0.straightLineMeters) < ($1.driveSeconds ?? .infinity, $1.straightLineMeters) }
    }

    static func search(center: Coordinate, radius: CLLocationDistance, categories: [FinderCategory], textFilter: String?) async -> [FoundPlace] {
        let poiCategories = categories.compactMap(\.poiCategory)
        let textQueries: [(String, FinderCategory)] = {
            var queries = FinderCategory.kidTextQueries.filter { categories.contains($0.1) }
            if let textFilter, !textFilter.trimmingCharacters(in: .whitespaces).isEmpty {
                queries.append((textFilter, categories.first ?? .restaurant))
            }
            return queries
        }()

        return await withTaskGroup(of: [FoundPlace].self) { group in
            if !poiCategories.isEmpty, textFilter?.isEmpty ?? true {
                group.addTask {
                    let request = MKLocalPointsOfInterestRequest(center: center.clCoordinate, radius: radius)
                    request.pointOfInterestFilter = MKPointOfInterestFilter(including: poiCategories)
                    let items = (try? await MKLocalSearch(request: request).start().mapItems) ?? []
                    return items.compactMap { place(from: $0, fallback: nil, center: center) }
                }
            }
            for (query, category) in textQueries {
                group.addTask {
                    let request = MKLocalSearch.Request()
                    request.naturalLanguageQuery = query
                    request.region = MKCoordinateRegion(center: center.clCoordinate, latitudinalMeters: radius * 2, longitudinalMeters: radius * 2)
                    request.resultTypes = .pointOfInterest
                    let items = (try? await MKLocalSearch(request: request).start().mapItems) ?? []
                    return items.compactMap { place(from: $0, fallback: category, center: center) }
                        .filter { $0.straightLineMeters <= radius }
                }
            }
            var all: [String: FoundPlace] = [:]
            for await batch in group {
                for place in batch where all[place.id] == nil { all[place.id] = place }
            }
            return Array(all.values)
        }
    }

    static func place(from item: MKMapItem, fallback: FinderCategory?, center: Coordinate) -> FoundPlace? {
        guard let category = FinderCategory(item.pointOfInterestCategory) ?? fallback else { return nil }
        let coordinate = Coordinate(latitude: item.location.coordinate.latitude, longitude: item.location.coordinate.longitude)
        let name = item.name ?? ""
        let id = item.identifier?.rawValue ?? "\(name)@\(String(format: "%.4f,%.4f", coordinate.latitude, coordinate.longitude))"
        return FoundPlace(
            id: id, name: name, category: category, coordinate: coordinate,
            address: item.address?.shortAddress ?? item.address?.fullAddress ?? "",
            phone: item.phoneNumber ?? "", url: item.url?.absoluteString ?? "",
            mapItemIdentifier: item.identifier?.rawValue,
            straightLineMeters: coordinate.location.distance(from: center.location)
        )
    }

    // MARK: Along a route

    /// Default meal windows (minutes after local midnight): breakfast 7–9, lunch 11:30–1:30, dinner 5–7.
    public static let defaultMealWindows: [(start: Int, end: Int)] = [(7 * 60, 9 * 60), (11 * 60 + 30, 13 * 60 + 30), (17 * 60, 19 * 60)]

    /// Food along a drive (spec §6.14): sample every ~15 min (denser in meal windows), search ~2 mi
    /// around each point, dedupe, compute detours for the top candidates (max 10 lookups).
    public static func foodAlongRoute(
        from origin: Coordinate, to destination: Coordinate, departAt: Date, timeZone: TimeZone,
        mealWindows: [(start: Int, end: Int)] = defaultMealWindows, textFilter: String? = nil,
        breakEveryMinutes: Int = 90
    ) async throws -> RouteFoodResult {
        let route = try await DriveTimeService.route(from: origin, to: destination)
        let path = RoutePath(route.polyline)
        let total = route.expectedTravelTime
        guard total > 0, path.length > 0 else {
            return RouteFoodResult(places: [], routeSeconds: total, routeMeters: route.distance, breakPoints: [])
        }

        // Sample times: every 15 min, every 7.5 min inside meal windows; at most 16 points.
        var sampleTimes: [TimeInterval] = []
        var t: TimeInterval = 15 * 60
        while t < total && sampleTimes.count < 16 {
            sampleTimes.append(t)
            let minutes = localMinutes(departAt.addingTimeInterval(t), timeZone)
            let inMeal = mealWindows.contains { minutes >= $0.start && minutes <= $0.end }
            t += inMeal ? 7.5 * 60 : 15 * 60
        }

        let samples = sampleTimes.map { time -> (time: TimeInterval, point: Coordinate, meters: Double) in
            let meters = path.length * time / total
            return (time, path.coordinate(atMeters: meters), meters)
        }

        let radius: CLLocationDistance = 3_200
        var byID: [String: FoundPlace] = [:]
        var parks: [Coordinate] = []
        await withTaskGroup(of: ([FoundPlace], [FoundPlace]).self) { group in
            for sample in samples {
                group.addTask {
                    let food = await search(center: sample.point, radius: radius, categories: FinderCategory.food, textFilter: textFilter)
                        .map { place -> FoundPlace in
                            var place = place
                            place.routeMeters = sample.meters
                            place.etaAtPlace = departAt.addingTimeInterval(sample.time)
                            return place
                        }
                    // Category search only: the extra "splash pad"-style text searches would add three
                    // requests per sample and trip MapKit's per-minute limit.
                    let nearbyParks = await search(center: sample.point, radius: radius, categories: [.park], textFilter: nil)
                    return (food, nearbyParks)
                }
            }
            for await (food, nearbyParks) in group {
                for place in food {
                    // Keep the sample closest to the place.
                    if let existing = byID[place.id], existing.straightLineMeters <= place.straightLineMeters { continue }
                    byID[place.id] = place
                }
                parks += nearbyParks.map(\.coordinate)
            }
        }

        var places = Array(byID.values)
        for index in places.indices {
            places[index].nearPark = parks.contains { $0.location.distance(from: places[index].coordinate.location) < 800 }
        }
        places.sort { ($0.routeMeters ?? 0, $0.straightLineMeters) < ($1.routeMeters ?? 0, $1.straightLineMeters) }

        // Detours for the closest-to-route candidates, at most 10 lookups:
        // (sample → place → sample) driving time, minus nothing (we're already at the sample point).
        let detourTargets = places.indices.sorted { places[$0].straightLineMeters < places[$1].straightLineMeters }.prefix(10)
        for index in detourTargets {
            guard let meters = places[index].routeMeters else { continue }
            let samplePoint = path.coordinate(atMeters: meters)
            if let there = try? await DriveTimeService.eta(from: samplePoint, to: places[index].coordinate) {
                places[index].detourSeconds = there.durationSeconds * 2
            }
        }

        let breaks = breakPoints(path: path, total: total, departAt: departAt, everyMinutes: breakEveryMinutes)
        return RouteFoodResult(places: places, routeSeconds: total, routeMeters: route.distance, breakPoints: breaks)
    }

    /// Kid break points every `everyMinutes` along a route (spec §6.13).
    public static func breakPoints(from origin: Coordinate, to destination: Coordinate, departAt: Date, everyMinutes: Int) async throws -> [BreakPoint] {
        let route = try await DriveTimeService.route(from: origin, to: destination)
        return breakPoints(path: RoutePath(route.polyline), total: route.expectedTravelTime, departAt: departAt, everyMinutes: everyMinutes)
    }

    static func breakPoints(path: RoutePath, total: TimeInterval, departAt: Date, everyMinutes: Int) -> [BreakPoint] {
        guard everyMinutes > 0, total > 0 else { return [] }
        var result: [BreakPoint] = []
        var minutes = everyMinutes
        while Double(minutes * 60) < total - 15 * 60 {
            let meters = path.length * Double(minutes * 60) / total
            result.append(BreakPoint(
                minutesIntoDrive: minutes, coordinate: path.coordinate(atMeters: meters),
                eta: departAt.addingTimeInterval(Double(minutes * 60)), routeMeters: meters
            ))
            minutes += everyMinutes
        }
        return result
    }

    static func localMinutes(_ date: Date, _ zone: TimeZone) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}

/// A polyline flattened into coordinates with cumulative distances, for "position at N meters".
/// Time along the route is approximated as proportional to distance.
struct RoutePath: Sendable {
    var points: [Coordinate]
    var cumulative: [Double]

    init(_ polyline: MKPolyline) {
        let count = polyline.pointCount
        let mapPoints = polyline.points()
        var points: [Coordinate] = []
        points.reserveCapacity(count)
        for index in 0..<count {
            let coordinate = mapPoints[index].coordinate
            points.append(Coordinate(latitude: coordinate.latitude, longitude: coordinate.longitude))
        }
        self.init(points: points)
    }

    init(points: [Coordinate]) {
        self.points = points
        var cumulative = [0.0]
        for (a, b) in zip(points, points.dropFirst()) {
            cumulative.append((cumulative.last ?? 0) + a.location.distance(from: b.location))
        }
        self.cumulative = cumulative
    }

    var length: Double { cumulative.last ?? 0 }

    func coordinate(atMeters meters: Double) -> Coordinate {
        guard let first = points.first else { return Coordinate(latitude: 0, longitude: 0) }
        guard meters > 0 else { return first }
        guard let index = cumulative.firstIndex(where: { $0 >= meters }), index > 0 else { return points.last ?? first }
        let start = cumulative[index - 1], end = cumulative[index]
        let fraction = end > start ? (meters - start) / (end - start) : 0
        let a = points[index - 1], b = points[index]
        return Coordinate(latitude: a.latitude + (b.latitude - a.latitude) * fraction, longitude: a.longitude + (b.longitude - a.longitude) * fraction)
    }
}

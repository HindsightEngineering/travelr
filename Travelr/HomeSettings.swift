import Foundation
import MapKit

/// UserDefaults keys for the Finder's drive limit. Home itself now lives in
/// the trip planner's household (Settings → Home); the old home keys are
/// read once by `AppModel.migrateTravelrHomeIfNeeded()`.
enum HomeSettings {
    static let nameKey = "homeName"
    static let latitudeKey = "homeLatitude"
    static let longitudeKey = "homeLongitude"
    static let isSetKey = "homeIsSet"
    static let maxDriveMilesKey = "maxDriveMiles"

    static let defaultMaxDriveMiles: Double = 500
    static let driveMilesRange: ClosedRange<Double> = 50...1500

    /// Builds the engine's view of home from the stored values; nil when
    /// no home has been set.
    static func homeBase(isSet: Bool, latitude: Double, longitude: Double,
                         maxDriveMiles: Double) -> HomeBase? {
        guard isSet else { return nil }
        return HomeBase(coordinate: Coordinate(latitude: latitude, longitude: longitude),
                        maxDriveMiles: maxDriveMiles)
    }
}

/// Finder defaults. Kids' ages come from the trip planner's Family tab
/// (`AppModel.youngestChildBirth`).
nonisolated enum FinderSettings {
    /// Default "who's going" in the Finder.
    static let partyKey = "defaultParty"

    /// Whole years old on `date`.
    static func age(born: Date, on date: Date) -> Int {
        Calendar.current.dateComponents([.year], from: born, to: date).year ?? 0
    }
}

/// Address → coordinate through Apple Maps. Geocoding is rate-limited per
/// app, so callers ask once per place and keep the answer.
enum PlaceLookup {

    struct Place {
        let coordinate: Coordinate
        let displayName: String
    }

    static func locate(_ query: String) async -> Place? {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let request = MKGeocodingRequest(addressString: query),
              let item = try? await request.mapItems.first else { return nil }
        let location = item.location.coordinate
        return Place(coordinate: Coordinate(latitude: location.latitude,
                                            longitude: location.longitude),
                     displayName: item.addressRepresentations?.cityWithContext
                        ?? item.name
                        ?? query)
    }

    /// Tries "name, region" first — "Kalalau Trail, Kauai, HI" pins the
    /// trailhead — then the region alone, which almost always resolves.
    static func coordinate(for destination: Destination) async -> Coordinate? {
        let candidates = [
            [destination.name, destination.region].filter { !$0.isEmpty }.joined(separator: ", "),
            destination.region,
        ]
        for query in candidates where !query.isEmpty {
            if let place = await locate(query) { return place.coordinate }
        }
        return nil
    }
}

import Foundation
import MapKit

/// UserDefaults keys for the home location, bound with `@AppStorage` in the
/// views so every screen updates the moment home changes.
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

/// Who usually travels — used to rank picks and check kid ages.
nonisolated enum HouseholdSettings {
    /// Default "who's going" in the Finder.
    static let partyKey = "defaultParty"
    /// Youngest child's birth date as a time interval since 1970; 0 = not
    /// set. Picks with a minimum kid age are held back until the youngest
    /// is old enough on the trip date.
    static let youngestBirthKey = "youngestChildBirth"

    static func youngestBirth(from stored: Double) -> Date? {
        stored == 0 ? nil : Date(timeIntervalSince1970: stored)
    }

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

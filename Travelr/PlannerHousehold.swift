import Foundation
import WeShouldGoDomain

/// The Finder's view of the household, read from the trip planner: home
/// from Settings → Home, kids' ages from the Family tab. One home and one
/// list of people for the whole app.
@MainActor
extension AppModel {

    /// Home for the Finder's Driveable check, or nil when no home is set.
    func finderHome(maxDriveMiles: Double) -> HomeBase? {
        let household = repository.householdSettings()
        guard let latitude = household.homeLatitude, let longitude = household.homeLongitude else { return nil }
        return HomeBase(coordinate: Coordinate(latitude: latitude, longitude: longitude),
                        maxDriveMiles: maxDriveMiles)
    }

    /// The home address, for "travel time from home" in planner prompts.
    var homeName: String? {
        let address = repository.householdSettings().homeAddress
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return address.isEmpty ? nil : address
    }

    /// Birth date of the youngest traveler under 18 in Family; nil if none.
    var youngestChildBirth: Date? {
        let today = LocalDate.today()
        return travelers()
            .filter { ($0.info.age(on: today) ?? 99) < 18 }
            .compactMap { $0.birthday?.date(atMinutes: 12 * 60, in: .current) }
            .max()
    }

    /// Travelr kept its own home location before the trip planner moved in.
    /// Copies it into the household once, if the household has none.
    func migrateTravelrHomeIfNeeded(defaults: UserDefaults = .standard) {
        guard defaults.bool(forKey: HomeSettings.isSetKey) else { return }
        let household = repository.householdSettings()
        if household.homeLatitude == nil {
            household.homeLatitude = defaults.double(forKey: HomeSettings.latitudeKey)
            household.homeLongitude = defaults.double(forKey: HomeSettings.longitudeKey)
            if household.homeAddress.isEmpty {
                household.homeAddress = defaults.string(forKey: HomeSettings.nameKey) ?? ""
            }
            repository.trySave()
        }
        defaults.set(false, forKey: HomeSettings.isSetKey)
    }
}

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

    /// "2 adults, kids aged 2 and 5" for planner prompts, from Family; falls
    /// back to the party's own description when Family is empty.
    func travelersSummary(for party: TravelParty) -> (text: String, hasNappers: Bool) {
        let today = LocalDate.today()
        let ages = travelers().map { $0.info.age(on: today) }
        let kidAges = ages.compactMap { $0 }.filter { $0 < 18 }.sorted()
        let adults = ages.filter { ($0 ?? 18) >= 18 }.count
        guard !ages.isEmpty else {
            switch party {
            case .family: return ("A family with kids", false)
            case .couple: return ("Two adults", false)
            case .solo: return ("One adult", false)
            }
        }
        switch party {
        case .solo:
            return ("One adult", false)
        case .couple:
            return (adults == 1 ? "One adult" : "\(max(adults, 2)) adults", false)
        case .family:
            var parts = [adults == 1 ? "1 adult" : "\(adults) adults"]
            if !kidAges.isEmpty {
                let list = kidAges.map(String.init)
                let joined = list.count == 1 ? list[0]
                    : list.dropLast().joined(separator: ", ") + " and " + list.last!
                parts.append(kidAges.count == 1 ? "a kid aged \(joined)" : "kids aged \(joined)")
            }
            return (parts.joined(separator: ", "), kidAges.contains { $0 < 4 })
        }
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

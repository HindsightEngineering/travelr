import Foundation
import Testing
@testable import WeShouldGoDomain

@Suite("Nonstop routes")
@MainActor
struct NonstopTests {
    let airports: [String: AirportInfo] = [
        "SAN": AirportInfo(iata: "SAN", name: "San Diego", city: "San Diego", country: "US", latitude: 32.73, longitude: -117.19, timeZoneID: "America/Los_Angeles"),
        "PSP": AirportInfo(iata: "PSP", name: "Palm Springs", city: "Palm Springs", country: "US", latitude: 33.83, longitude: -116.51, timeZoneID: "America/Los_Angeles"),
        "OGG": AirportInfo(iata: "OGG", name: "Kahului", city: "Maui", country: "US", latitude: 20.90, longitude: -156.43, timeZoneID: "Pacific/Honolulu"),
        "ANC": AirportInfo(iata: "ANC", name: "Anchorage", city: "Anchorage", country: "US", latitude: 61.17, longitude: -150.0, timeZoneID: "America/Anchorage"),
        "JFK": AirportInfo(iata: "JFK", name: "JFK", city: "New York", country: "US", latitude: 40.64, longitude: -73.78, timeZoneID: "America/New_York"),
    ]
    let table = NonstopRouteTable(origins: [
        .init(origin: "SAN", yearRound: ["OGG"], seasonal: ["ANC": [5, 6, 7, 8, 9]]),
        .init(origin: "PSP", yearRound: [], seasonal: ["JFK": [11, 12, 1, 2, 3, 4]]),
    ])

    @Test("Seasonal routes appear only when the window overlaps their months")
    func seasonal() {
        let winter = LocalDate(year: 2027, month: 1, day: 10)...LocalDate(year: 2027, month: 2, day: 20)
        let winterCodes = NonstopFinder.destinations(from: ["SAN", "PSP"], window: winter, table: table, airports: airports).map(\.id)
        #expect(Set(winterCodes) == ["OGG", "JFK"])

        let summer = LocalDate(year: 2027, month: 7, day: 1)...LocalDate(year: 2027, month: 7, day: 14)
        let summerResults = NonstopFinder.destinations(from: ["SAN", "PSP"], window: summer, table: table, airports: airports)
        #expect(Set(summerResults.map(\.id)) == ["OGG", "ANC"])
        #expect(summerResults.first { $0.id == "ANC" }?.isSeasonal == true)
        #expect(summerResults.first { $0.id == "OGG" }?.origins == ["SAN"])
    }

    @Test("Only selected origins count; results sort by flight time")
    func originsAndOrder() {
        let window = LocalDate(year: 2027, month: 12, day: 20)...LocalDate(year: 2028, month: 1, day: 5)
        let onlyPSP = NonstopFinder.destinations(from: ["PSP"], window: window, table: table, airports: airports)
        #expect(onlyPSP.map(\.id) == ["JFK"])
        #expect(NonstopFinder.months(in: window) == [12, 1])
        let flight = try? #require(onlyPSP.first?.estimatedFlightSeconds)
        #expect((flight ?? 0) > 4 * 3600 && (flight ?? 0) < 6.5 * 3600)
    }

    @Test("A trip is reachable when its destination airport has a nonstop in its dates")
    func tripFilter() throws {
        let container = try WeShouldGoSchema.makeContainer(inMemory: true)
        let repository = Repository(context: container.mainContext)
        let maui = repository.newTrip(title: "Maui")
        maui.destinationLatitude = 20.8
        maui.destinationLongitude = -156.33
        maui.start = LocalDate(year: 2027, month: 4, day: 1)
        let alaska = repository.newTrip(title: "Alaska")
        alaska.destinationLatitude = 61.2
        alaska.destinationLongitude = -149.9
        alaska.start = LocalDate(year: 2027, month: 1, day: 5)
        try repository.save()

        #expect(NonstopFinder.isReachable(maui, from: ["SAN"], table: table, airports: airports))
        #expect(!NonstopFinder.isReachable(alaska, from: ["SAN"], table: table, airports: airports))
        alaska.start = LocalDate(year: 2027, month: 6, day: 5)
        #expect(NonstopFinder.isReachable(alaska, from: ["SAN"], table: table, airports: airports))
    }
}

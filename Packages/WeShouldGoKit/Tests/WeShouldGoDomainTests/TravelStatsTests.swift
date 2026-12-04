import Foundation
import Testing
@testable import WeShouldGoDomain

@Suite("Travel stats")
@MainActor
struct TravelStatsTests {
    let airports: [String: AirportInfo] = [
        "SAN": AirportInfo(iata: "SAN", name: "San Diego", city: "San Diego", country: "US", latitude: 32.7338, longitude: -117.1933, timeZoneID: "America/Los_Angeles"),
        "JFK": AirportInfo(iata: "JFK", name: "JFK", city: "New York", country: "US", latitude: 40.6413, longitude: -73.7781, timeZoneID: "America/New_York"),
        "LHR": AirportInfo(iata: "LHR", name: "Heathrow", city: "London", country: "GB", latitude: 51.4700, longitude: -0.4543, timeZoneID: "Europe/London"),
    ]

    func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int, _ zone: String) -> Date {
        LocalDate(year: y, month: m, day: d).date(atMinutes: h * 60 + min, in: .resolved(zone))
    }

    func flight(_ repository: Repository, _ trip: Trip, _ from: String, _ to: String, depart: Date, arrive: Date) {
        let leg = repository.addTransport(.flight, to: trip)
        leg.departAirport = from
        leg.arriveAirport = to
        leg.departAt = depart
        leg.arriveAt = arrive
    }

    @Test("SAN→JFK→LHR plus an overnight return: flight time uses real instants across time zones")
    func londonTrip() throws {
        let container = try WeShouldGoSchema.makeContainer(inMemory: true)
        let repository = Repository(context: container.mainContext)
        let trip = repository.newTrip(title: "London")
        trip.status = .booked
        trip.start = LocalDate(year: 2027, month: 6, day: 1)
        trip.end = LocalDate(year: 2027, month: 6, day: 10)
        // SAN 07:00 PDT → JFK 15:20 EDT = 5h20m.
        flight(repository, trip, "SAN", "JFK", depart: at(2027, 6, 1, 7, 0, "America/Los_Angeles"), arrive: at(2027, 6, 1, 15, 20, "America/New_York"))
        // JFK 18:30 EDT → LHR 06:40 BST next day = 7h10m. Layover 3h10m.
        flight(repository, trip, "JFK", "LHR", depart: at(2027, 6, 1, 18, 30, "America/New_York"), arrive: at(2027, 6, 2, 6, 40, "Europe/London"))
        // LHR 22:00 BST → SAN 01:30 PDT next day (overnight) = 11h30m.
        flight(repository, trip, "LHR", "SAN", depart: at(2027, 6, 10, 22, 0, "Europe/London"), arrive: at(2027, 6, 11, 1, 30, "America/Los_Angeles"))
        try repository.save()

        let stats = TravelStatsCalculator.stats(for: trip, airports: airports, today: LocalDate(year: 2027, month: 1, day: 1))
        #expect(stats.flightSeconds == (5 * 60 + 20 + 7 * 60 + 10 + 11 * 60 + 30) * 60)
        #expect(stats.layoverSeconds == (3 * 60 + 10) * 60)
        #expect(stats.flights == 3)
        #expect(stats.countries.contains("GB"))
        #expect(!stats.isActual)
        // SAN–JFK ≈ 3,926 km; JFK–LHR ≈ 5,540 km; LHR–SAN ≈ 8,800 km.
        #expect(abs(stats.flightMeters - 18_270_000) < 150_000)
        #expect(TravelStatsCalculator.isInternational(trip, airports: airports))
    }

    @Test("Year totals equal the sum of the year's trips; ideas, cancelled and other years are excluded")
    func yearTotals() throws {
        let container = try WeShouldGoSchema.makeContainer(inMemory: true)
        let repository = Repository(context: container.mainContext)
        let today = LocalDate(year: 2027, month: 7, day: 1)

        let done = repository.newTrip(title: "Done")
        done.status = .completed
        done.start = LocalDate(year: 2027, month: 2, day: 1)
        done.end = LocalDate(year: 2027, month: 2, day: 3)
        flight(repository, done, "SAN", "JFK", depart: at(2027, 2, 1, 7, 0, "America/Los_Angeles"), arrive: at(2027, 2, 1, 15, 20, "America/New_York"))
        let drive = repository.addTransport(.drive, to: done)
        drive.computedDurationSeconds = 3 * 3600
        drive.manualDurationSeconds = 2.5 * 3600

        let future = repository.newTrip(title: "Future")
        future.status = .booked
        future.start = LocalDate(year: 2027, month: 11, day: 20)
        future.end = LocalDate(year: 2027, month: 11, day: 22)
        repository.addTransport(.drive, to: future).computedDurationSeconds = 2 * 3600

        let idea = repository.newTrip(title: "Idea")
        idea.status = .idea
        repository.addTransport(.drive, to: idea).computedDurationSeconds = 10 * 3600

        let cancelled = repository.newTrip(title: "Cancelled")
        cancelled.status = .cancelled
        cancelled.start = LocalDate(year: 2027, month: 3, day: 1)
        repository.addTransport(.drive, to: cancelled).computedDurationSeconds = 10 * 3600

        let lastYear = repository.newTrip(title: "2026")
        lastYear.status = .completed
        lastYear.start = LocalDate(year: 2026, month: 12, day: 30)
        repository.addTransport(.drive, to: lastYear).computedDurationSeconds = 10 * 3600
        try repository.save()

        let trips = [done, future, idea, cancelled, lastYear]
        let year = TravelStatsCalculator.year(2027, trips: trips, airports: airports, today: today)
        let sum = [done, future].map { TravelStatsCalculator.stats(for: $0, airports: airports, today: today) }.reduce(TripStats(), +)
        #expect(year.tripCount == 2)
        #expect(year.total.driveSeconds == sum.driveSeconds)
        #expect(year.total.flightSeconds == sum.flightSeconds)
        // Manual override wins over the MapKit estimate.
        #expect(year.actual.driveSeconds == 2.5 * 3600)
        #expect(year.planned.driveSeconds == 2 * 3600)
        #expect(year.months.first { $0.month == 11 }?.driveHours == 2)
    }

    @Test("Per-traveler split: a traveler who skipped a leg isn't credited with it")
    func perTraveler() throws {
        let container = try WeShouldGoSchema.makeContainer(inMemory: true)
        let repository = Repository(context: container.mainContext)
        let kyle = UUID(), sam = UUID()
        let trip = repository.newTrip(title: "Split")
        trip.status = .booked
        trip.travelerIDs = [kyle, sam]
        trip.start = LocalDate(year: 2027, month: 5, day: 1)
        let both = repository.addTransport(.drive, to: trip)
        both.computedDurationSeconds = 3600
        let kyleOnly = repository.addTransport(.drive, to: trip)
        kyleOnly.computedDurationSeconds = 7200
        kyleOnly.assigneeIDs = [kyle]
        try repository.save()

        #expect(TravelStatsCalculator.stats(for: trip, airports: airports, traveler: kyle).driveSeconds == 3 * 3600)
        #expect(TravelStatsCalculator.stats(for: trip, airports: airports, traveler: sam).driveSeconds == 3600)
        #expect(TravelStatsCalculator.stats(for: trip, airports: airports).driveSeconds == 3 * 3600)
    }
}

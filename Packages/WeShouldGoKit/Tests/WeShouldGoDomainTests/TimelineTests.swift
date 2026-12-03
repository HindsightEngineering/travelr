import Foundation
import Testing
@testable import WeShouldGoDomain

private let losAngeles = "America/Los_Angeles"
private let honolulu = "Pacific/Honolulu"
private let newYork = "America/New_York"
private let london = "Europe/London"

private func instant(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0, _ zone: String) -> Date {
    LocalDate(year: y, month: m, day: d).date(atMinutes: h * 60 + min, in: .resolved(zone))
}

@Suite("Timeline builder")
struct TimelineTests {
    @Test("Merges legs, stays, stops and activities into days by local date")
    @MainActor
    func mergesAcrossTimeZones() throws {
        let container = try WeShouldGoSchema.makeContainer(inMemory: true)
        let repository = Repository(context: container.mainContext)
        let trip = repository.newTrip(title: "Maui")
        trip.start = LocalDate(year: 2027, month: 4, day: 10)
        trip.end = LocalDate(year: 2027, month: 4, day: 14)
        trip.timeZoneID = honolulu

        // SAN 9:00 PDT → OGG 11:45 HST, a 5h45m flight that lands the same local day.
        let flight = repository.addTransport(.flight, to: trip)
        flight.airline = "Alaska"
        flight.flightNumber = "AS 819"
        flight.departAirport = "SAN"
        flight.arriveAirport = "OGG"
        flight.departAt = instant(2027, 4, 10, 9, 0, losAngeles)
        flight.departTimeZoneID = losAngeles
        flight.arriveAt = instant(2027, 4, 10, 11, 45, honolulu)
        flight.arriveTimeZoneID = honolulu

        let stay = repository.addLodging(to: trip)
        stay.name = "Kaanapali condo"

        let beach = repository.addPlace(to: trip, name: "Baby Beach")
        beach.dayIndex = 1
        beach.startMinutes = 9 * 60

        let anytime = repository.addItineraryItem(to: trip, dayIndex: 1, title: "Shave ice")
        let timed = repository.addItineraryItem(to: trip, dayIndex: 1, title: "Luau")
        timed.startMinutes = 17 * 60
        timed.endMinutes = 20 * 60

        // Options never appear on the timeline.
        repository.addPlace(to: trip, name: "Maybe: aquarium", status: .option).dayIndex = 2

        try repository.save()

        let days = TimelineBuilder.build(
            entries: trip.allTimelineEntries(),
            tripRange: LocalDate(year: 2027, month: 4, day: 10)...LocalDate(year: 2027, month: 4, day: 14),
            overlayTimeZoneID: trip.timeZoneID
        )

        #expect(days.count == 5)
        let day1 = try #require(days.first)
        #expect(day1.date == LocalDate(year: 2027, month: 4, day: 10))
        #expect(day1.entries.map(\.kind) == [.flight, .checkIn])
        #expect(day1.entries.first?.endTimeZoneID == honolulu)

        let day2 = days[1]
        #expect(day2.entries.map(\.title) == ["Shave ice", "Baby Beach", "Luau"])
        #expect(day2.entries[1].start == instant(2027, 4, 11, 9, 0, honolulu))
        #expect(!days.flatMap(\.entries).contains { $0.title.hasPrefix("Maybe") })

        let lastDay = try #require(days.last)
        #expect(lastDay.entries.map(\.kind) == [.checkOut])
        #expect(anytime.orderInDay == 0)
    }

    @Test("An overnight eastbound flight is listed on its local departure day")
    func overnightFlightGroupsByDepartureDay() {
        // LAX 22:30 PDT → JFK 06:55 EDT next day.
        let entry = TimelineEntry(
            id: "red-eye", sourceID: UUID(), kind: .flight, title: "Red-eye",
            start: instant(2027, 6, 1, 22, 30, losAngeles), end: instant(2027, 6, 2, 6, 55, newYork),
            timeZoneID: losAngeles, endTimeZoneID: newYork
        )
        let days = TimelineBuilder.build(entries: [entry])
        #expect(days.map(\.date) == [LocalDate(year: 2027, month: 6, day: 1)])
        #expect(LocalDate(entry.end!, in: .resolved(newYork)) == LocalDate(year: 2027, month: 6, day: 2))
    }

    @Test("Without trip dates, relative days are kept in order")
    @MainActor
    func undatedTripUsesRelativeDays() throws {
        let container = try WeShouldGoSchema.makeContainer(inMemory: true)
        let repository = Repository(context: container.mainContext)
        let trip = repository.newTrip(title: "Someday Kyoto")
        repository.addItineraryItem(to: trip, dayIndex: 2, title: "Nara deer")
        repository.addItineraryItem(to: trip, dayIndex: 0, title: "Fushimi Inari")
        try repository.save()

        let days = TimelineBuilder.build(entries: trip.allTimelineEntries())
        #expect(days.map(\.key) == [.relative(0), .relative(2)])
    }

    @Test("Split group: Everyone sees both, each person sees only their branch")
    @MainActor
    func splitGroupFiltering() throws {
        let container = try WeShouldGoSchema.makeContainer(inMemory: true)
        let repository = Repository(context: container.mainContext)
        let kyle = Traveler(name: "Kyle")
        let partner = Traveler(name: "Sam")
        let kid = Traveler(name: "June", birthDate: LocalDate(year: 2024, month: 5, day: 1))
        [kyle, partner, kid].forEach(container.mainContext.insert)

        let trip = repository.newTrip(title: "San Diego staycation", travelers: [kyle, partner, kid])
        trip.start = LocalDate(year: 2027, month: 3, day: 6)
        trip.end = LocalDate(year: 2027, month: 3, day: 7)
        let slot = repository.addItineraryItem(to: trip, dayIndex: 0, title: "Morning")
        slot.startMinutes = 10 * 60
        slot.endMinutes = 12 * 60
        let parts = repository.split(slot, into: [[kyle.id, kid.id], [partner.id]])
        parts[0].title = "Playground"
        parts[1].title = "Spa"
        try repository.save()

        let entries = trip.allTimelineEntries()
        let everyone = TimelineBuilder.build(entries: entries).flatMap(\.entries).map(\.title)
        let kyles = TimelineBuilder.build(entries: entries, filter: .traveler(kyle.id)).flatMap(\.entries).map(\.title)
        let partners = TimelineBuilder.build(entries: entries, filter: .traveler(partner.id)).flatMap(\.entries).map(\.title)

        #expect(Set(everyone) == ["Playground", "Spa"])
        #expect(kyles == ["Playground"])
        #expect(partners == ["Spa"])
        #expect(parts[0].splitGroupID != nil && parts[0].splitGroupID == parts[1].splitGroupID)
    }

    @Test("Nap overlays appear for kids on dated days in the trip time zone")
    func napOverlays() {
        let child = TravelerInfo(
            name: "June", birthday: LocalDate(year: 2024, month: 5, day: 1),
            napWindows: [TimeWindow(start: (12, 30), end: (14, 30))], bedtimeMinutes: 19 * 60 + 30
        )
        let adult = TravelerInfo(name: "Kyle", birthday: LocalDate(year: 1988, month: 2, day: 3), napWindows: [TimeWindow(start: (13, 0), end: (14, 0))])
        let day = LocalDate(year: 2027, month: 4, day: 11)
        let days = TimelineBuilder.build(entries: [], tripRange: day...day, children: [child, adult], overlayTimeZoneID: honolulu)
        let overlays = days[0].overlays
        #expect(overlays.count == 2)
        #expect(overlays.first { $0.kind == .nap }?.interval.start == instant(2027, 4, 11, 12, 30, honolulu))
    }

    @Test("Next up skips finished entries")
    func nextUp() {
        let now = instant(2027, 4, 11, 12, 0, honolulu)
        let past = TimelineEntry(id: "a", sourceID: UUID(), kind: .activity, title: "Breakfast",
                                 start: instant(2027, 4, 11, 8, 0, honolulu), end: instant(2027, 4, 11, 9, 0, honolulu), timeZoneID: honolulu)
        let current = TimelineEntry(id: "b", sourceID: UUID(), kind: .stop, title: "Beach",
                                    start: instant(2027, 4, 11, 11, 0, honolulu), end: instant(2027, 4, 11, 13, 0, honolulu), timeZoneID: honolulu)
        let later = TimelineEntry(id: "c", sourceID: UUID(), kind: .activity, title: "Dinner",
                                  start: instant(2027, 4, 11, 18, 0, honolulu), timeZoneID: honolulu)
        #expect(TimelineBuilder.nextUp(in: [later, past, current], after: now)?.id == "b")
    }

    @Test("London to San Diego date math across DST")
    func dstSafeLocalDates() {
        // Clocks change in the US on Mar 14, 2027; a 9:00 item stays 9:00 local.
        let before = LocalDate(year: 2027, month: 3, day: 13).date(atMinutes: 9 * 60, in: .resolved(losAngeles))
        let after = LocalDate(year: 2027, month: 3, day: 15).date(atMinutes: 9 * 60, in: .resolved(losAngeles))
        #expect(after.timeIntervalSince(before) == 2 * 24 * 3600 - 3600)
        #expect(LocalDate(instant(2027, 3, 28, 0, 30, london), in: .resolved(london)) == LocalDate(year: 2027, month: 3, day: 28))
    }
}

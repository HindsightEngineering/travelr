import Foundation
import SwiftData
import Testing
@testable import WeShouldGoDomain

@Suite("Repository")
@MainActor
struct RepositoryTests {
    @Test("Editing a child bumps the trip's modifiedAt")
    func childEditBumpsTrip() async throws {
        let container = try WeShouldGoSchema.makeContainer(inMemory: true)
        let repository = Repository(context: container.mainContext)
        let trip = repository.newTrip(title: "Big Bear")
        let stay = repository.addLodging(to: trip)
        stay.name = "Cabin"
        try repository.save()
        let first = trip.modifiedAt

        try await Task.sleep(for: .milliseconds(20))
        stay.confirmationCode = "ABC123"
        let summary = try repository.save()
        #expect(trip.modifiedAt > first)
        #expect(summary.changedTripIDs == [trip.id])

        try await Task.sleep(for: .milliseconds(20))
        let beforeDelete = trip.modifiedAt
        container.mainContext.delete(stay)
        try repository.save()
        #expect(trip.modifiedAt > beforeDelete)
    }

    @Test("Sync saves keep server timestamps")
    func syncSaveDoesNotBump() throws {
        let container = try WeShouldGoSchema.makeContainer(inMemory: true)
        let repository = Repository(context: container.mainContext)
        let trip = repository.newTrip(title: "Remote")
        let serverTime = Date(timeIntervalSince1970: 1_000)
        trip.modifiedAt = serverTime
        try repository.save(isLocalEdit: false)
        #expect(trip.modifiedAt == serverTime)
    }

    @Test("Primary transport icon prefers flights")
    func denormalizedTransportKind() throws {
        let container = try WeShouldGoSchema.makeContainer(inMemory: true)
        let repository = Repository(context: container.mainContext)
        let trip = repository.newTrip(title: "Mixed")
        repository.addTransport(.drive, to: trip)
        try repository.save()
        #expect(trip.primaryTransportKind == .drive)
        repository.addTransport(.flight, to: trip)
        try repository.save()
        #expect(trip.primaryTransportKind == .flight)
    }

    @Test("Duplicate keeps structure, drops dates and confirmation codes")
    func duplicate() throws {
        let container = try WeShouldGoSchema.makeContainer(inMemory: true)
        let repository = Repository(context: container.mainContext)
        let trip = repository.newTrip(title: "Mammoth 2027")
        trip.start = LocalDate(year: 2027, month: 1, day: 10)
        trip.end = LocalDate(year: 2027, month: 1, day: 13)
        let leg = repository.addTransport(.drive, to: trip)
        leg.departAt = .now
        leg.confirmationCode = "XYZ"
        let stay = repository.addLodging(to: trip)
        stay.name = "Condo"
        stay.confirmationCode = "CONF"
        repository.addPlace(to: trip, name: "Skip me", status: .skipped)
        repository.addPlace(to: trip, name: "Mountain coffee").dayIndex = 1
        repository.addItineraryItem(to: trip, dayIndex: 0, title: "Ski school")
        let template = PackingTemplate(name: "Snow", items: [TemplateItem(name: "Gloves", quantity: 2)])
        container.mainContext.insert(template)
        repository.addPackingList(to: trip, from: template).items.first?.isPacked = true
        try repository.save()

        let copy = repository.duplicate(trip)
        try repository.save()

        #expect(copy.source == .duplicate)
        #expect(copy.startDate == nil && copy.endDate == nil)
        #expect(copy.transports.count == 1 && copy.transports[0].departAt == nil && copy.transports[0].confirmationCode.isEmpty)
        #expect(copy.lodgings.count == 1 && copy.lodgings[0].checkIn == nil && copy.lodgings[0].confirmationCode.isEmpty)
        #expect(copy.places.map(\.name) == ["Mountain coffee"])
        #expect(copy.itineraryItems.map(\.title) == ["Ski school"])
        #expect(copy.packingLists.first?.items.first?.isPacked == false)
    }

    @Test("Option → stop moves it onto the itinerary")
    func makeStop() throws {
        let container = try WeShouldGoSchema.makeContainer(inMemory: true)
        let repository = Repository(context: container.mainContext)
        let trip = repository.newTrip(title: "Road trip")
        trip.start = LocalDate(year: 2027, month: 5, day: 1)
        let option = repository.addPlace(to: trip, name: "Taco stand", status: .option)
        try repository.save()
        #expect(trip.allTimelineEntries().isEmpty)

        repository.makeStop(option)
        try repository.save()
        #expect(trip.allTimelineEntries().map(\.title) == ["Taco stand"])
    }

    @Test("Trips survive reopening the store")
    func persistsAcrossRelaunch() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "wsg-\(UUID().uuidString).store")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let container = try WeShouldGoSchema.makeContainer(url: url)
            let repository = Repository(context: container.mainContext)
            let trip = repository.newTrip(title: "Persisted")
            repository.addLodging(to: trip).name = "Hotel"
            try repository.save()
        }
        let reopened = try WeShouldGoSchema.makeContainer(url: url)
        let trips = try reopened.mainContext.fetch(FetchDescriptor<Trip>())
        #expect(trips.map(\.title) == ["Persisted"])
        #expect(trips.first?.lodgings.map(\.name) == ["Hotel"])
    }
}

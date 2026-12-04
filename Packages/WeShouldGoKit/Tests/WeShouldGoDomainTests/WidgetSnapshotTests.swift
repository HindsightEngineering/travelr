import Foundation
import Testing
@testable import WeShouldGoDomain

@Suite("Widget snapshot")
@MainActor
struct WidgetSnapshotTests {
    @Test("Next trip, upcoming entries for me, packing, and change detection")
    func snapshot() throws {
        let container = try WeShouldGoSchema.makeContainer(inMemory: true)
        let repository = Repository(context: container.mainContext)
        let me = UUID(), other = UUID()
        let now = Date.now
        let today = LocalDate.today(now: now)

        let trip = repository.newTrip(title: "Big Bear")
        trip.travelerIDs = [me, other]
        trip.start = today.adding(days: 2)
        trip.end = today.adding(days: 4)
        let drive = repository.addTransport(.drive, to: trip)
        drive.departAt = now.addingTimeInterval(2 * 86400)
        drive.computedDurationSeconds = 3 * 3600
        let skiSchool = repository.addItineraryItem(to: trip, dayIndex: 1, title: "Ski school")
        skiSchool.startMinutes = 9 * 60
        skiSchool.assigneeIDs = [other]
        let list = PackingList(name: "Family")
        container.mainContext.insert(list)
        list.trip = trip
        let gloves = PackingItem(name: "Gloves")
        container.mainContext.insert(gloves)
        gloves.list = list
        try repository.save()

        let snapshot = WidgetSnapshotBuilder.make(trips: [trip], me: me, airports: [:], now: now) { $0.rawValue }
        #expect(snapshot.nextTrip?.title == "Big Bear")
        #expect(snapshot.upcomingEntries.map(\.title).contains { $0.hasPrefix("Drive") || $0 == "Drive" })
        #expect(!snapshot.upcomingEntries.contains { $0.title == "Ski school" })
        #expect(snapshot.packing?.items.map(\.name) == ["Gloves"])
        #expect(snapshot.changedKinds(from: nil) == WidgetSnapshot.allKinds)
        #expect(snapshot.changedKinds(from: snapshot).isEmpty)

        gloves.isPacked = true
        let after = WidgetSnapshotBuilder.make(trips: [trip], me: me, airports: [:], now: now) { $0.rawValue }
        #expect(after.changedKinds(from: snapshot).contains("Packing"))
        #expect(!after.changedKinds(from: snapshot).contains("Countdown"))
    }
}

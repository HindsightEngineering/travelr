import Foundation
import Testing
@testable import WeShouldGoDomain

@Suite("Reminders")
@MainActor
struct ReminderTests {
    @Test("With 120 future reminders only the soonest 50 are scheduled; the rest follow as time passes")
    func soonestFifty() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let reminders = (0..<120).map { index in
            ReminderSnapshot(id: UUID(), fireAt: now.addingTimeInterval(Double(index + 1) * 3600), isDone: false, assigneeIDs: [])
        }.shuffled()
        let chosen = ReminderSelection.toSchedule(reminders, now: now, me: nil)
        #expect(chosen.count == 50)
        #expect(chosen.last?.fireAt == now.addingTimeInterval(50 * 3600))

        // 60 hours later, the next window is scheduled.
        let later = ReminderSelection.toSchedule(reminders, now: now.addingTimeInterval(60 * 3600 + 1), me: nil)
        #expect(later.first?.fireAt == now.addingTimeInterval(61 * 3600))
        #expect(later.count == 50)
    }

    @Test("Each device schedules only reminders for its 'me' or for everyone")
    func assigneeFiltering() {
        let me = UUID()
        let other = UUID()
        let now = Date.now
        let reminders = [
            ReminderSnapshot(id: UUID(), fireAt: now.addingTimeInterval(60), isDone: false, assigneeIDs: []),
            ReminderSnapshot(id: UUID(), fireAt: now.addingTimeInterval(120), isDone: false, assigneeIDs: [me]),
            ReminderSnapshot(id: UUID(), fireAt: now.addingTimeInterval(180), isDone: false, assigneeIDs: [other]),
            ReminderSnapshot(id: UUID(), fireAt: now.addingTimeInterval(240), isDone: true, assigneeIDs: []),
            ReminderSnapshot(id: UUID(), fireAt: now.addingTimeInterval(-60), isDone: false, assigneeIDs: []),
        ]
        #expect(ReminderSelection.toSchedule(reminders, now: now, me: me).count == 2)
        #expect(ReminderSelection.toSchedule(reminders, now: now, me: nil).count == 3)
    }

    @Test("Check-in fires 24 h before departure; cancellation 2 days before the deadline; reconcile is idempotent")
    func tripRules() throws {
        let container = try WeShouldGoSchema.makeContainer(inMemory: true)
        let repository = Repository(context: container.mainContext)
        let trip = repository.newTrip(title: "Maui")
        trip.travelerIDs = [UUID()]
        let flight = repository.addTransport(.flight, to: trip)
        flight.airline = "Alaska"
        flight.flightNumber = "AS 819"
        flight.arriveAirport = "OGG"
        let departure = Date(timeIntervalSince1970: 1_900_000_000)
        flight.departAt = departure
        let stay = repository.addLodging(to: trip)
        stay.name = "Condo"
        let deadline = departure.addingTimeInterval(-10 * 24 * 3600)
        stay.freeCancellationUntil = deadline
        try repository.save()

        let planned = TripReminderRules.plan(for: trip)
        let checkIn = try #require(planned.first { $0.kind == .checkIn })
        #expect(checkIn.fireAt == departure.addingTimeInterval(-24 * 3600))
        #expect(checkIn.isTimeSensitive)
        #expect(planned.first { $0.kind == .cancellationDeadline }?.fireAt == deadline.addingTimeInterval(-2 * 24 * 3600))
        #expect(planned.contains { $0.kind == .bookingChecklist })

        #expect(repository.reconcileAutomaticReminders(planned, scope: trip.reminders, trip: trip))
        try repository.save()
        #expect(trip.reminders.count == planned.count)
        #expect(!repository.reconcileAutomaticReminders(planned, scope: trip.reminders, trip: trip))

        // Moving the flight updates the reminder in place.
        flight.departAt = departure.addingTimeInterval(3600)
        #expect(repository.reconcileAutomaticReminders(TripReminderRules.plan(for: trip), scope: trip.reminders, trip: trip))
        #expect(trip.reminders.first { $0.kind == .checkIn }?.fireAt == departure.addingTimeInterval(-23 * 3600))

        // Disabled kinds disappear.
        let fewer = TripReminderRules.plan(for: trip, preferences: ReminderPreferences(disabledKinds: [.checkIn]))
        repository.reconcileAutomaticReminders(fewer, scope: trip.reminders, trip: trip)
        try repository.save()
        #expect(!trip.reminders.contains { $0.kind == .checkIn })
    }
}

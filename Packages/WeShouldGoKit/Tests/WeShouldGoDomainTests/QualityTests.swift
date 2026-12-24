import Foundation
import SwiftData
import Testing
@testable import WeShouldGoDomain

@Suite("Household records across devices")
@MainActor
struct HouseholdRecordTests {
    private func make() throws -> (ModelContainer, Repository) {
        let container = try WeShouldGoSchema.makeContainer(inMemory: true)
        return (container, Repository(context: container.mainContext))
    }

    @Test("Stable IDs repeat, differ by name, and are valid UUIDs")
    func stableIDs() {
        #expect(StableID.uuid("a") == StableID.uuid("a"))
        #expect(StableID.uuid("a") != StableID.uuid("b"))
        let ids = Set((0..<5_000).map { StableID.uuid("reminder:\($0)") })
        #expect(ids.count == 5_000)
        // Pinned: changing the hash would orphan every synced record.
        #expect(StableID.uuid("household-settings").uuidString == "BC62B617-469F-8FD8-9225-DB4DC3713448")
    }

    @Test("Two settings records merge without losing either device's answers")
    func mergesSettings() throws {
        let (container, repository) = try make()
        let old = HouseholdSettings()
        old.createdAt = Date(timeIntervalSince1970: 100)
        old.modifiedAt = Date(timeIntervalSince1970: 500)
        old.homeAddress = "Old address"
        old.homeAirports = ["SAN"]
        let new = HouseholdSettings()
        new.createdAt = Date(timeIntervalSince1970: 200)
        new.modifiedAt = Date(timeIntervalSince1970: 900)
        new.homeAddress = "New address"
        new.emergencyContactName = "Sam"
        container.mainContext.insert(old)
        container.mainContext.insert(new)
        #expect(repository.mergeDuplicateHouseholdRecords())
        try repository.save()
        let left = try container.mainContext.fetch(FetchDescriptor<HouseholdSettings>())
        #expect(left.count == 1)
        #expect(left.first?.homeAddress == "New address")
        #expect(left.first?.homeAirports == ["SAN"])
        #expect(left.first?.emergencyContactName == "Sam")
        #expect(!repository.mergeDuplicateHouseholdRecords())
    }

    @Test("An edited built-in template survives; the untouched copy goes; custom ones are left alone")
    func mergesTemplates() throws {
        let (container, repository) = try make()
        let edited = PackingTemplate(name: "Beach (ours)", builtInID: "beach")
        let seeded = PackingTemplate(name: "Beach", builtInID: "beach")
        seeded.modifiedAt = StableID.seededAt
        let mine = PackingTemplate(name: "Ski"), alsoMine = PackingTemplate(name: "Ski")
        [edited, seeded, mine, alsoMine].forEach(container.mainContext.insert)
        repository.mergeDuplicateHouseholdRecords()
        try repository.save()
        let names = try container.mainContext.fetch(FetchDescriptor<PackingTemplate>()).map(\.name).sorted()
        #expect(names == ["Beach (ours)", "Ski", "Ski"])
    }

    @Test("Editing a traveler bumps its timestamp, so the edit can win a sync conflict")
    func bumpsHouseholdTimestamps() throws {
        let (container, repository) = try make()
        let sam = Traveler(name: "Sam")
        sam.modifiedAt = Date(timeIntervalSince1970: 100)
        container.mainContext.insert(sam)
        try repository.save()
        #expect(sam.modifiedAt == Date(timeIntervalSince1970: 100))
        sam.name = "Samantha"
        try repository.save()
        #expect(sam.modifiedAt > Date(timeIntervalSince1970: 100))
    }

    @Test("Deleting a traveler removes their IDs and trip roles, and never turns a solo item into Everyone")
    func deletesTraveler() throws {
        let (container, repository) = try make()
        let kyle = Traveler(name: "Kyle"), sam = Traveler(name: "Sam")
        [kyle, sam].forEach(container.mainContext.insert)
        container.mainContext.insert(PassportInfo(travelerID: sam.id))
        container.mainContext.insert(PassportInfo(travelerID: kyle.id))
        let trip = repository.newTrip(title: "Maui", travelers: [kyle, sam])
        let both = repository.addItineraryItem(to: trip, dayIndex: 0, title: "Snorkel")
        both.assigneeIDs = [kyle.id, sam.id]
        let solo = repository.addItineraryItem(to: trip, dayIndex: 0, title: "Spa")
        solo.assigneeIDs = [sam.id]
        solo.responsibleID = sam.id
        try repository.save()

        repository.deleteTraveler(sam)
        try repository.save()
        #expect(trip.travelerIDs == [kyle.id])
        #expect(both.assigneeIDs == [kyle.id])
        #expect(!solo.assigneeIDs.isEmpty)
        #expect(solo.responsibleID == nil)
        #expect(try container.mainContext.fetch(FetchDescriptor<PassportInfo>()).map(\.travelerID) == [kyle.id])
    }

    @Test("Deleting a packing list also syncs the deletion of its items")
    func deletesListItems() throws {
        let (container, repository) = try make()
        let trip = repository.newTrip(title: "Snow")
        let list = repository.addPackingList(to: trip, from: PackingTemplate(name: "Snow", items: [TemplateItem(name: "Gloves"), TemplateItem(name: "Hats")]))
        try repository.save()
        container.mainContext.delete(list)
        let deletions = try repository.save().recordChanges.filter(\.isDeletion)
        #expect(deletions.count { $0.recordType == PackingItem.syncRecordType } == 2)
        #expect(deletions.count { $0.recordType == PackingList.syncRecordType } == 1)
    }
}

@Suite("Reminder stability")
@MainActor
struct ReminderStabilityTests {
    let zone = TimeZone(identifier: "America/Los_Angeles")!

    @Test("A late passport warning keeps its first time instead of sliding on every re-plan")
    func passportDoesNotSlide() throws {
        let container = try WeShouldGoSchema.makeContainer(inMemory: true)
        let repository = Repository(context: container.mainContext)
        let id = UUID(), traveler = UUID()
        let trip = (tripID: UUID(), title: "Kyoto", start: LocalDate(year: 2027, month: 3, day: 1), end: LocalDate(year: 2027, month: 3, day: 9))
        func plan(_ now: Date) -> [PlannedReminder] {
            DocumentReminderRules.passport(id: id, travelerID: traveler, travelerName: "June", expiresOn: LocalDate(year: 2027, month: 6, day: 1),
                                           now: now, internationalTrips: [trip], timeZone: zone).filter { $0.ruleKey.contains(":trip:") }
        }
        let now = LocalDate(year: 2027, month: 1, day: 15).date(atMinutes: 600, in: zone)
        #expect(repository.reconcileAutomaticReminders(plan(now), scope: []))
        try repository.save()
        let stored = try container.mainContext.fetch(FetchDescriptor<Reminder>())
        #expect(stored.map(\.fireAt) == [now.addingTimeInterval(3600)])
        // Opened again 30 minutes later, and the next day: nothing moves.
        #expect(!repository.reconcileAutomaticReminders(plan(now.addingTimeInterval(1800)), scope: stored))
        #expect(!repository.reconcileAutomaticReminders(plan(now.addingTimeInterval(86_400)), scope: stored))
        #expect(stored.map(\.fireAt) == [now.addingTimeInterval(3600)])
    }

    @Test("Family members in different time zones don't keep rewriting each other's renewal reminders")
    func timeZonesAgree() throws {
        let container = try WeShouldGoSchema.makeContainer(inMemory: true)
        let repository = Repository(context: container.mainContext)
        let id = UUID()
        let now = LocalDate(year: 2027, month: 1, day: 15).date(atMinutes: 600, in: zone)
        func plan(_ zoneID: String, expires: LocalDate) -> [PlannedReminder] {
            DocumentReminderRules.passport(id: id, travelerID: id, travelerName: "Kyle", expiresOn: expires, now: now,
                                           internationalTrips: [], timeZone: TimeZone(identifier: zoneID)!)
        }
        let expiry = LocalDate(year: 2029, month: 6, day: 1)
        repository.reconcileAutomaticReminders(plan("America/Los_Angeles", expires: expiry), scope: [])
        let stored = try container.mainContext.fetch(FetchDescriptor<Reminder>())
        #expect(!repository.reconcileAutomaticReminders(plan("Pacific/Honolulu", expires: expiry), scope: stored))
        #expect(!repository.reconcileAutomaticReminders(plan("Europe/London", expires: expiry), scope: stored))
        // A real change of date still goes through.
        #expect(repository.reconcileAutomaticReminders(plan("America/Los_Angeles", expires: expiry.adding(days: 1)), scope: stored))
    }

    @Test("Copies of the same rule from two devices collapse to one, keeping Done")
    func collapsesDuplicates() throws {
        let container = try WeShouldGoSchema.makeContainer(inMemory: true)
        let repository = Repository(context: container.mainContext)
        let trip = repository.newTrip(title: "Maui")
        let plan = PlannedReminder(ruleKey: "checkIn:x", kind: .checkIn, fireAt: Date(timeIntervalSince1970: 2_000_000_000), message: "Check in")
        for (offset, done) in [(0.0, false), (5.0, true)] {
            let copy = Reminder(kind: .checkIn, fireAt: plan.fireAt, message: plan.message)
            copy.isAutomatic = true
            copy.ruleKey = plan.ruleKey
            copy.createdAt = Date(timeIntervalSince1970: 1_000 + offset)
            copy.isDone = done
            container.mainContext.insert(copy)
            copy.trip = trip
        }
        try repository.save()
        #expect(repository.reconcileAutomaticReminders([plan], scope: trip.reminders, trip: trip))
        try repository.save()
        #expect(trip.reminders.count == 1)
        #expect(trip.reminders.first?.isDone == true)
    }

    @Test("A switched-off kind isn't scheduled on this device")
    func disabledKinds() {
        let now = Date.now
        let reminders = [ReminderSnapshot(id: UUID(), fireAt: now.addingTimeInterval(60), isDone: false, assigneeIDs: [], kind: .checkIn),
                         ReminderSnapshot(id: UUID(), fireAt: now.addingTimeInterval(60), isDone: false, assigneeIDs: [], kind: .custom)]
        #expect(ReminderSelection.toSchedule(reminders, now: now, me: nil, disabledKinds: [.checkIn]).map(\.kind) == [.custom])
    }
}

@Suite("Moving, costs and export")
@MainActor
struct TripToolsTests {
    private let losAngeles = TimeZone(identifier: "America/Los_Angeles")!

    private func trip() throws -> (ModelContainer, Repository, Trip) {
        let container = try WeShouldGoSchema.makeContainer(inMemory: true)
        let repository = Repository(context: container.mainContext)
        let trip = repository.newTrip(title: "Big Bear, snow; fun", destination: "Big Bear Lake, CA")
        trip.timeZoneID = "America/Los_Angeles"
        trip.start = LocalDate(year: 2027, month: 3, day: 12)
        trip.end = LocalDate(year: 2027, month: 3, day: 13)
        let drive = repository.addTransport(.drive, to: trip)
        drive.departPlace = PlaceRef(name: "Home")
        drive.arrivePlace = PlaceRef(name: "Big Bear")
        drive.departTimeZoneID = "America/Los_Angeles"
        drive.departAt = LocalDate(year: 2027, month: 3, day: 12).date(atMinutes: 9 * 60, in: losAngeles)
        drive.manualDurationSeconds = 3 * 3600
        drive.cost = 40
        let cabin = repository.addLodging(to: trip)
        cabin.name = "Cabin"
        cabin.confirmationCode = "SECRET1"
        cabin.cost = Decimal(string: "512.50")
        drive.currencyCode = "USD"
        cabin.currencyCode = "USD"
        return (container, repository, trip)
    }

    @Test("Moving a trip keeps local clock times across the DST change")
    func movesBookings() throws {
        let (container, repository, trip) = try trip()
        repository.moveBookings(of: trip, byDays: 7)
        // Clocks change on Mar 14, 2027; 9:00 stays 9:00.
        #expect(trip.transports[0].departAt == LocalDate(year: 2027, month: 3, day: 19).date(atMinutes: 9 * 60, in: losAngeles))
        #expect(trip.lodgings[0].checkIn == LocalDate(year: 2027, month: 3, day: 19).date(atMinutes: 15 * 60, in: losAngeles))
        #expect(trip.datedBookingCount == 2)
        _ = container
    }

    @Test("Costs add up per currency")
    func costs() throws {
        let (container, repository, trip) = try trip()
        #expect(trip.bookedCosts.map(\.total) == [Decimal(string: "552.50")!])
        let train = repository.addTransport(.train, to: trip)
        train.cost = 9000
        train.currencyCode = "JPY"
        #expect(trip.bookedCosts.map(\.currencyCode) == ["JPY", "USD"])
        _ = container
    }

    @Test("The text summary leaves out confirmation codes; the printout keeps them")
    func document() throws {
        let (container, _, trip) = try trip()
        let text = TripExport.document(for: trip, travelers: [], includesCodes: false).text
        #expect(text.hasPrefix("Big Bear, snow; fun\nBig Bear Lake, CA · "))
        #expect(text.contains("Home → Big Bear"))
        #expect(!text.contains("SECRET1"))
        let full = TripExport.document(for: trip, travelers: [], includesCodes: true)
        #expect(full.sections.map(\.heading).first?.hasPrefix("Day 1 · Friday") == true)
        #expect(full.text.contains("SECRET1"))
        _ = container
    }

    @Test("The calendar file is valid iCalendar: escaped, folded, exclusive end date, UTC times")
    func calendarFile() throws {
        let (container, repository, trip) = try trip()
        repository.addItineraryItem(to: trip, dayIndex: 0, title: String(repeating: "Long ❄️ name ", count: 12)).startMinutes = 14 * 60
        let ics = try #require(TripExport.calendarFile(for: trip))
        #expect(ics.contains("SUMMARY:Big Bear\\, snow\\; fun\r\n"))
        #expect(ics.contains("DTSTART;VALUE=DATE:20270312\r\nDTEND;VALUE=DATE:20270314"))
        #expect(ics.contains("DTSTART:20270312T170000Z\r\nDTEND:20270312T200000Z"))
        #expect(ics.components(separatedBy: "\r\n").allSatisfy { $0.utf8.count <= 75 })
        #expect(ics.components(separatedBy: "BEGIN:VEVENT").count == ics.components(separatedBy: "END:VEVENT").count)
        trip.start = nil
        #expect(TripExport.calendarFile(for: trip) == nil)
        _ = container
    }
}

import CloudKit
import Foundation
import SwiftData
import Testing
@testable import WeShouldGoDomain
@testable import WeShouldGoSync

@Suite("Record mapper")
@MainActor
struct RecordMapperTests {
    /// A store populated with one of every synced model, with non-default values.
    func populated() throws -> (ModelContainer, [any SyncMappable]) {
        let container = try WeShouldGoSchema.makeContainer(inMemory: true)
        let context = container.mainContext
        let repository = Repository(context: context)
        let kyle = Traveler(name: "Kyle", color: .green, birthDate: LocalDate(year: 1988, month: 3, day: 2))
        kyle.napWindows = [TimeWindow(start: (12, 0), end: (13, 0))]
        kyle.needs = [.stroller]
        context.insert(kyle)

        let trip = repository.newTrip(title: "Maui", destination: "Maui", travelers: [kyle])
        trip.start = LocalDate(year: 2027, month: 4, day: 10)
        trip.tags = ["beach"]
        trip.coverImageData = Data([1, 2, 3, 4])
        trip.participantTravelerMap = ["_abc": kyle.id]
        let leg = repository.addTransport(.flight, to: trip)
        leg.flightNumber = "AS 819"
        leg.departAt = Date(timeIntervalSince1970: 1_900_000_000)
        leg.connections = [FlightConnection(airport: "SFO", terminal: "2", layoverMinutes: 60)]
        leg.cost = Decimal(string: "412.30")
        leg.bookingChecklist = ["\(kyle.id):ktn": true]
        let stay = repository.addLodging(to: trip)
        stay.name = "Condo"
        stay.amenities.crib = .yes
        stay.rooms = [Room(name: "Kids", occupantIDs: [kyle.id])]
        let place = repository.addPlace(to: trip, name: "Beach")
        place.dayIndex = 1
        let item = repository.addItineraryItem(to: trip, dayIndex: 2, title: "Luau")
        item.startMinutes = 1050
        let list = PackingList(name: "Family")
        context.insert(list)
        list.trip = trip
        let packing = PackingItem(name: "Sunscreen", quantity: 2)
        context.insert(packing)
        packing.list = list
        let attachment = Attachment(title: "Ticket", fileName: "ticket.pdf", kind: .pdf, data: Data("pdf".utf8))
        context.insert(attachment)
        attachment.trip = trip
        let note = Note(body: "Bring **snorkels**", author: "Kyle")
        context.insert(note)
        note.trip = trip
        let reminder = Reminder(kind: .checkIn, fireAt: .now, message: "Check in")
        context.insert(reminder)
        reminder.trip = trip
        let template = PackingTemplate(name: "Snow", items: [TemplateItem(name: "Gloves", quantity: 2, scale: .perDay)])
        context.insert(template)
        let settings = repository.householdSettings()
        settings.homeAirports = ["SAN"]
        let program = TrustedTravelerProgram(travelerID: kyle.id, program: .globalEntry)
        program.memberNumber = "987654821"
        program.expiresOn = LocalDate(year: 2028, month: 3, day: 2).floatingDate
        context.insert(program)
        let loyalty = LoyaltyAccount(travelerID: kyle.id, provider: "Alaska")
        loyalty.memberNumber = "123456789"
        context.insert(loyalty)
        let passport = PassportInfo(travelerID: kyle.id)
        passport.number = "X1234567"
        context.insert(passport)
        let redress = RedressNumber(travelerID: kyle.id, number: "R99")
        context.insert(redress)
        try repository.save()

        let models: [any SyncMappable] = [trip, leg, stay, place, item, list, packing, attachment, note, reminder,
                                          kyle, template, settings, program, loyalty, passport, redress]
        return (container, models)
    }

    @Test("Every model round-trips through a CKRecord with no changed fields")
    func roundTrip() throws {
        let (container, models) = try populated()
        #expect(Set(models.map { type(of: $0).syncRecordType }) == Set(SyncRegistry.all.map(\.recordType)))
        let target = try WeShouldGoSchema.makeContainer(inMemory: true)
        for model in models {
            let zone = try #require(model.syncZone)
            let record = RecordMapper.record(for: model, recordID: RecordMapper.recordID(model.id, zone: zone), base: nil)
            #expect(record.recordType == type(of: model).syncRecordType)
            let selfDiff = RecordMapper.changedKeys(of: model, since: record); #expect(selfDiff.isEmpty, "\(type(of: model)) differs from its own record: \(selfDiff)")

            let type = try #require(SyncRegistry.type(named: record.recordType))
            let copy = type.make(model.id, target.mainContext)
            RecordMapper.apply(record, to: copy)
            let copyDiff = RecordMapper.changedKeys(of: copy, since: record).subtracting(Swift.type(of: model).parentKeys); #expect(copyDiff.isEmpty, "\(record.recordType) didn't round-trip: \(copyDiff)")
            // Archiving keeps values for the merge cache.
            let restored = try #require(RecordMapper.unarchive(RecordMapper.archive(record)))
            #expect(RecordMapper.changedKeys(of: model, since: restored).subtracting(["coverImage", "file"]).isEmpty)
        }
        _ = container
    }

    @Test("ID numbers are only ever in encryptedValues, and never in a trip zone")
    func encryption() throws {
        let (container, models) = try populated()
        for model in models {
            let zone = try #require(model.syncZone)
            let record = RecordMapper.record(for: model, recordID: RecordMapper.recordID(model.id, zone: zone), base: nil)
            for key in ["memberNumber", "number"] {
                #expect(record[key] == nil, "\(record.recordType).\(key) must not be a plain field")
            }
            if case .trip = zone {
                let allValues = record.allKeys().compactMap { record[$0] as? String }.joined(separator: " ")
                for secret in ["987654821", "123456789", "X1234567", "R99"] {
                    #expect(!allValues.contains(secret), "Trip zone record \(record.recordType) leaks an ID number")
                }
            }
        }
        let program = try #require(models.first { $0 is TrustedTravelerProgram })
        let record = RecordMapper.record(for: program, recordID: RecordMapper.recordID(program.id, zone: .travelIDs), base: nil)
        #expect(record.encryptedValues["memberNumber"] as? String == "987654821")
        #expect(program.syncZone == .travelIDs)
        _ = container
    }

    @Test("Offline edits to different fields on two devices both survive the merge")
    func fieldLevelMerge() throws {
        let (container, models) = try populated()
        let trip = try #require(models.first { $0 is Trip } as? Trip)
        let recordID = RecordMapper.recordID(trip.id, zone: .trip(trip.id))
        let lastSynced = RecordMapper.record(for: trip, recordID: recordID, base: nil)

        // The other device changed notes-like field (target window) and saved first.
        let server = lastSynced.copy() as! CKRecord
        server["targetWindow"] = "Spring break" as NSString
        server["modifiedAt"] = Date.now.addingTimeInterval(-60) as NSDate

        // This device changed the title, later.
        trip.title = "Maui with grandparents"
        trip.modifiedAt = .now

        let localWon = RecordMapper.merge(server: server, into: trip, cached: lastSynced)
        #expect(localWon)
        #expect(trip.title == "Maui with grandparents")
        #expect(trip.targetWindow == "Spring break")
        _ = container
    }

    @Test("Same field edited on both sides: the newer modifiedAt wins")
    func sameFieldNewerWins() throws {
        let (container, models) = try populated()
        let trip = try #require(models.first { $0 is Trip } as? Trip)
        let recordID = RecordMapper.recordID(trip.id, zone: .trip(trip.id))
        let lastSynced = RecordMapper.record(for: trip, recordID: recordID, base: nil)

        trip.title = "Local title"
        trip.modifiedAt = Date(timeIntervalSince1970: 1_900_000_000)
        let server = lastSynced.copy() as! CKRecord
        server["title"] = "Server title" as NSString
        server["modifiedAt"] = Date(timeIntervalSince1970: 1_900_000_100) as NSDate

        let localWon = RecordMapper.merge(server: server, into: trip, cached: lastSynced)
        #expect(!localWon)
        #expect(trip.title == "Server title")
        #expect(trip.modifiedAt == Date(timeIntervalSince1970: 1_900_000_100))
        _ = container
    }

    @Test("Zone names round-trip and never collide with the spike or Core Data")
    func zoneNames() {
        let id = UUID()
        for zone in [SyncZone.trip(id), .household, .travelIDs] {
            #expect(SyncZone(zoneName: zone.zoneName) == zone)
            #expect(zone.zoneName.hasPrefix("wsg."))
        }
        #expect(SyncZone(zoneName: "trip-\(id)") == nil)
        #expect(SyncZone(zoneName: "com.apple.coredata.cloudkit.zone") == nil)
    }

    @Test("Children that arrive before their trip wait on a stand-in, and the real trip then fills it")
    func childrenBeforeTrip() throws {
        let (container, models) = try populated()
        let trip = try #require(models.first { $0 is Trip } as? Trip)
        let leg = try #require(models.first { $0 is Transport } as? Transport)
        let item = try #require(models.first { $0 is PackingItem } as? PackingItem)
        let zone = SyncZone.trip(trip.id)
        let target = try WeShouldGoSchema.makeContainer(inMemory: true)

        func receive(_ model: any SyncMappable) throws -> any SyncMappable {
            let record = RecordMapper.record(for: model, recordID: RecordMapper.recordID(model.id, zone: zone), base: nil)
            let type = try #require(SyncRegistry.type(named: record.recordType))
            let local: any SyncMappable
            if let existing = type.fetch(model.id, target.mainContext) {
                local = existing
                #expect(!RecordMapper.merge(server: record, into: local, cached: nil), "the stand-in must never win")
            } else {
                local = type.make(model.id, target.mainContext)
                RecordMapper.apply(record, to: local)
            }
            local.link(zone: zone, fields: RecordMapper.values(of: record, type: local), context: target.mainContext)
            return local
        }
        _ = try receive(item)
        _ = try receive(leg)
        _ = try receive(trip)
        _ = try receive(try #require(models.first { $0 is PackingList }))

        let trips = try target.mainContext.fetch(FetchDescriptor<Trip>())
        #expect(trips.map(\.title) == ["Maui"])
        #expect(trips.first?.transports.map(\.flightNumber) == ["AS 819"])
        #expect(trips.first?.packingLists.map(\.name) == ["Family"])
        #expect(trips.first?.packingLists.first?.items.map(\.name) == ["Sunscreen"])
        _ = container
    }
}

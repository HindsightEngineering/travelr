import Foundation
import SwiftData
import SwiftUI
import WeShouldGoDomain

/// Sample family and trips for previews and the optional onboarding sample trip.
@MainActor
enum SampleData {
    static func insert(into app: AppModel) {
        insert(into: app.repository, context: app.context)
    }

    static func insert(into repository: Repository, context: ModelContext) {
        var travelers = repository.travelers()
        if travelers.isEmpty {
            let kyle = Traveler(name: "Kyle", color: .blue, birthDate: LocalDate(year: 1988, month: 3, day: 2))
            kyle.defaultHomeAirport = "SAN"
            let sam = Traveler(name: "Sam", color: .green)
            sam.birthYearKnown = false
            let june = Traveler(name: "June", color: .orange, birthDate: LocalDate(year: 2024, month: 8, day: 18))
            june.napWindows = [TimeWindow(start: (12, 30), end: (14, 30))]
            june.bedtimeMinutes = 19 * 60 + 30
            june.isCarNapper = true
            june.needs = [.stroller, .carSeat, .crib]
            for (index, traveler) in [kyle, sam, june].enumerated() {
                traveler.sortOrder = index
                context.insert(traveler)
            }
            travelers = [kyle, sam, june]
        }
        let ids = travelers.map(\.id)
        let adults = travelers.filter { !$0.info.isChild(on: .today()) }
        let today = LocalDate.today()

        // A flight trip ~2 months out.
        let maui = repository.newTrip(title: "Maui spring break", destination: "Maui, Hawaii", travelers: travelers)
        maui.status = .booked
        maui.timeZoneID = "Pacific/Honolulu"
        maui.start = today.adding(days: 60)
        maui.end = today.adding(days: 66)
        maui.tags = ["beach", "flight"]
        maui.destinationLatitude = 20.7984
        maui.destinationLongitude = -156.3319

        let outbound = repository.addTransport(.flight, to: maui)
        outbound.airline = "Alaska"
        outbound.flightNumber = "AS 819"
        outbound.departAirport = "SAN"
        outbound.arriveAirport = "OGG"
        outbound.departTerminal = "2"
        outbound.departTimeZoneID = "America/Los_Angeles"
        outbound.arriveTimeZoneID = "Pacific/Honolulu"
        outbound.departAt = maui.start?.date(atMinutes: 9 * 60 + 5, in: .resolved("America/Los_Angeles"))
        outbound.arriveAt = maui.start?.date(atMinutes: 11 * 60 + 50, in: .resolved("Pacific/Honolulu"))
        outbound.confirmationCode = "QWERTY"
        outbound.lapInfantTravelerIDs = travelers.filter { $0.name == "June" }.map(\.id)

        let condo = repository.addLodging(to: maui)
        condo.name = "Kaanapali Beach Condo"
        condo.kind = .airbnb
        condo.address = "2481 Kaanapali Pkwy, Lahaina, HI"
        condo.latitude = 20.9201
        condo.longitude = -156.6942
        condo.timeZoneID = "Pacific/Honolulu"
        condo.confirmationCode = "HMX42Z"
        condo.freeCancellationUntil = Calendar.current.date(byAdding: .day, value: 30, to: .now)
        condo.amenities.crib = .yes
        condo.amenities.separateBedroom = .yes
        condo.amenities.blackoutCurtains = .unknown

        let beach = repository.addPlace(to: maui, name: "Baby Beach (Kahului)")
        beach.category = .beach
        beach.dayIndex = 1
        beach.startMinutes = 9 * 60
        beach.isMustDo = true
        beach.latitude = 20.9104
        beach.longitude = -156.3770

        let aquarium = repository.addPlace(to: maui, name: "Maui Ocean Center", status: .option)
        aquarium.category = .kidActivity
        aquarium.latitude = 20.7925
        aquarium.longitude = -156.5122

        let luau = repository.addItineraryItem(to: maui, dayIndex: 2, title: "Old Lahaina Luau")
        luau.startMinutes = 17 * 60 + 30
        luau.endMinutes = 20 * 60 + 30
        luau.assigneeIDs = adults.map(\.id)
        luau.responsibleID = adults.first?.id
        let sitter = repository.addItineraryItem(to: maui, dayIndex: 2, title: "Sitter at the condo")
        sitter.startMinutes = 17 * 60
        sitter.endMinutes = 21 * 60
        sitter.assigneeIDs = travelers.filter { $0.name == "June" }.map(\.id)

        // A drive trip in a few weeks.
        let bigBear = repository.newTrip(title: "Big Bear snow weekend", destination: "Big Bear Lake, CA", travelers: travelers)
        bigBear.timeZoneID = "America/Los_Angeles"
        bigBear.start = today.adding(days: 20)
        bigBear.end = today.adding(days: 22)
        bigBear.tags = ["snow", "drive"]
        let drive = repository.addTransport(.drive, to: bigBear)
        drive.departPlace = PlaceRef(name: "Home")
        drive.arrivePlace = PlaceRef(name: "Big Bear Lake", latitude: 34.2439, longitude: -116.9114)
        drive.departAt = bigBear.start?.date(atMinutes: 12 * 60 + 30, in: .resolved("America/Los_Angeles"))
        drive.computedDurationSeconds = 2.75 * 3600
        drive.computedDistanceMeters = 190_000
        drive.responsibleID = adults.first?.id
        drive.departTimeZoneID = "America/Los_Angeles"
        drive.arriveTimeZoneID = "America/Los_Angeles"

        // An undated idea.
        let kyoto = repository.newTrip(title: "Kyoto in the fall", destination: "Kyoto, Japan", travelers: travelers)
        kyoto.status = .idea
        kyoto.targetWindow = "November, someday"
        kyoto.timeZoneID = "Asia/Tokyo"
        kyoto.tags = ["international"]
        repository.addItineraryItem(to: kyoto, dayIndex: 0, title: "Fushimi Inari early")
        _ = ids

        repository.trySave()
    }

    /// An in-memory store with sample data, for previews.
    static var previewApp: AppModel {
        let container: ModelContainer
        do {
            container = try WeShouldGoSchema.makeContainer(inMemory: true)
        } catch {
            fatalError("Preview store failed: \(error)")
        }
        let app = AppModel(container: container)
        app.seedReferenceDataIfNeeded()
        insert(into: app)
        return app
    }
}

extension View {
    /// Sample data environment for #Preview blocks.
    func previewEnvironment(_ app: AppModel = SampleData.previewApp) -> some View {
        environment(app).modelContainer(app.container)
    }
}

import Foundation
import Testing
@testable import WeShouldGoDomain

private func instant(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0, _ zone: String = "America/Los_Angeles") -> Date {
    LocalDate(year: y, month: m, day: d).date(atMinutes: h * 60 + min, in: .resolved(zone))
}

@Suite("Assignment checks")
struct AssignmentCheckerTests {
    let kyle = TravelerInfo(name: "Kyle", birthday: LocalDate(year: 1988, month: 2, day: 3))
    let sam = TravelerInfo(name: "Sam")
    let june = TravelerInfo(
        name: "June", birthday: LocalDate(year: 2024, month: 5, day: 1),
        napWindows: [TimeWindow(start: (12, 30), end: (14, 30))], isCarNapper: true
    )

    var tripIDs: [UUID] { [kyle.id, sam.id, june.id] }

    @Test("A child assigned without an adult is flagged")
    func childWithoutAdult() {
        let entry = TimelineEntry(
            id: "e", sourceID: UUID(), kind: .activity, title: "Kids club",
            start: instant(2027, 4, 11, 9), end: instant(2027, 4, 11, 11), timeZoneID: "America/Los_Angeles",
            assigneeIDs: [june.id]
        )
        let warnings = AssignmentChecker.warnings(entries: [entry], travelers: [kyle, sam, june], tripTravelerIDs: tripIDs, napTimeZoneID: "America/Los_Angeles")
        #expect(warnings.contains { $0.kind == .childWithoutAdult(childID: june.id) })
    }

    @Test("Overlapping entries for the same traveler are flagged on both")
    func overlap() {
        let a = TimelineEntry(id: "a", sourceID: UUID(), kind: .activity, title: "Zoo",
                              start: instant(2027, 4, 11, 9), end: instant(2027, 4, 11, 12), timeZoneID: "America/Los_Angeles", assigneeIDs: [kyle.id])
        let b = TimelineEntry(id: "b", sourceID: UUID(), kind: .activity, title: "Golf",
                              start: instant(2027, 4, 11, 11), end: instant(2027, 4, 11, 13), timeZoneID: "America/Los_Angeles", assigneeIDs: [kyle.id, sam.id])
        let warnings = AssignmentChecker.warnings(entries: [a, b], travelers: [kyle, sam, june], tripTravelerIDs: tripIDs, napTimeZoneID: "America/Los_Angeles")
        let overlaps = warnings.filter { if case .overlap = $0.kind { true } else { false } }
        #expect(Set(overlaps.map(\.entryID)) == ["a", "b"])
        #expect(overlaps.allSatisfy { if case .overlap(let id, _) = $0.kind { id == kyle.id } else { false } })
    }

    @Test("Drives: missing driver flagged; car-napper nap is a positive hint")
    func driveChecks() {
        let drive = TimelineEntry(id: "d", sourceID: UUID(), kind: .drive, title: "Drive to Big Bear",
                                  start: instant(2027, 2, 13, 12, 45), end: instant(2027, 2, 13, 15, 30), timeZoneID: "America/Los_Angeles")
        let warnings = AssignmentChecker.warnings(entries: [drive], travelers: [kyle, sam, june], tripTravelerIDs: tripIDs, napTimeZoneID: "America/Los_Angeles")
        #expect(warnings.contains { $0.kind == .noDriver })
        let hint = warnings.first { $0.kind == .napDuringDrive(childID: june.id) }
        #expect(hint?.isPositive == true)
        #expect(!warnings.contains { $0.kind == .childWithoutAdult(childID: june.id) })
    }

    @Test("A non-drive entry during a nap is a warning")
    func napOverlap() {
        let museum = TimelineEntry(id: "m", sourceID: UUID(), kind: .stop, title: "Museum",
                                   start: instant(2027, 4, 11, 13), end: instant(2027, 4, 11, 15), timeZoneID: "America/Los_Angeles")
        let warnings = AssignmentChecker.warnings(entries: [museum], travelers: [kyle, sam, june], tripTravelerIDs: tripIDs, napTimeZoneID: "America/Los_Angeles")
        #expect(warnings.contains { $0.kind == .napOverlap(childID: june.id) })
    }
}

@Suite("Trip list")
struct TripListTests {
    let today = LocalDate(year: 2027, month: 1, day: 15)

    func item(_ title: String, start: LocalDate?, end: LocalDate? = nil, status: TripStatus = .planning, created: Double, modified: Double) -> TripListItem {
        TripListItem(id: UUID(), title: title, status: status, start: start, end: end ?? start,
                     createdAt: Date(timeIntervalSince1970: created), modifiedAt: Date(timeIntervalSince1970: modified))
    }

    var items: [TripListItem] {
        [
            item("Maui", start: LocalDate(year: 2027, month: 4, day: 10), end: LocalDate(year: 2027, month: 4, day: 14), created: 1, modified: 50),
            item("Big Bear", start: LocalDate(year: 2027, month: 2, day: 13), end: LocalDate(year: 2027, month: 2, day: 15), created: 3, modified: 10),
            item("Joshua Tree", start: LocalDate(year: 2026, month: 11, day: 1), end: LocalDate(year: 2026, month: 11, day: 3), created: 2, modified: 20),
            item("Kyoto someday", start: nil, status: .idea, created: 4, modified: 5),
            item("Now", start: LocalDate(year: 2027, month: 1, day: 14), end: LocalDate(year: 2027, month: 1, day: 16), created: 5, modified: 1),
        ]
    }

    @Test("Trip date: Upcoming (incl. in progress) · Ideas · Past")
    func byTripDate() {
        let groups = TripListOrganizer.organize(items, sort: .tripDate, ascending: true, today: today)
        #expect(groups.map(\.section) == [.upcoming, .ideas, .past])
        #expect(groups[0].items.map(\.title) == ["Now", "Big Bear", "Maui"])
        #expect(groups[1].items.map(\.title) == ["Kyoto someday"])
        #expect(groups[2].items.map(\.title) == ["Joshua Tree"])

        let descending = TripListOrganizer.organize(items, sort: .tripDate, ascending: false, today: today)
        #expect(descending[0].items.map(\.title) == ["Maui", "Big Bear", "Now"])
    }

    @Test("Date added and date modified are flat lists")
    func flatSorts() {
        let added = TripListOrganizer.organize(items, sort: .dateAdded, ascending: false, today: today)
        #expect(added.count == 1 && added[0].section == nil)
        #expect(added[0].items.map(\.title) == ["Now", "Kyoto someday", "Big Bear", "Joshua Tree", "Maui"])

        let modified = TripListOrganizer.organize(items, sort: .dateModified, ascending: false, today: today)
        #expect(modified[0].items.map(\.title) == ["Maui", "Joshua Tree", "Big Bear", "Kyoto someday", "Now"])
    }

    @Test("Countdown states")
    func countdown() {
        let start = LocalDate(year: 2027, month: 2, day: 7)
        #expect(TripCountdown(start: start, end: start.adding(days: 2), today: today) == .inDays(23))
        #expect(TripCountdown(start: today.adding(days: 1), end: nil, today: today) == .tomorrow)
        #expect(TripCountdown(start: today, end: today, today: today) == .today)
        #expect(TripCountdown(start: today.adding(days: -2), end: today.adding(days: 4), today: today) == .inProgress(day: 3, of: 7))
        #expect(TripCountdown(start: today.adding(days: -5), end: today.adding(days: -1), today: today) == .ended)
        #expect(TripCountdown(start: nil, end: nil, today: today) == .none)
    }
}

@Suite("Travelers")
struct TravelerTests {
    @Test("Age at trip dates and lap-infant cut-off")
    func ages() {
        let june = TravelerInfo(name: "June", birthday: LocalDate(year: 2025, month: 6, day: 20))
        #expect(june.age(on: LocalDate(year: 2027, month: 6, day: 19)) == 1)
        #expect(june.age(on: LocalDate(year: 2027, month: 6, day: 20)) == 2)
        #expect(june.lapInfantUntil == LocalDate(year: 2027, month: 6, day: 20))
        #expect(june.isChild(on: LocalDate(year: 2027, month: 1, day: 1)))
        #expect(!TravelerInfo(name: "Adult, no birthday").isChild(on: LocalDate(year: 2027, month: 1, day: 1)))

        let leap = TravelerInfo(name: "Leap", birthday: LocalDate(year: 2024, month: 2, day: 29))
        #expect(leap.lapInfantUntil == LocalDate(year: 2026, month: 2, day: 28))
    }

    @Test("Packing quantities scale by days and nights")
    func packingScale() {
        #expect(TemplateItem(name: "Diapers", quantity: 6, scale: .perDay).quantity(days: 5, nights: 4) == 30)
        #expect(TemplateItem(name: "Wipes", quantity: 1, scale: .perNight).quantity(days: 5, nights: 4) == 4)
        #expect(TemplateItem(name: "Stroller", quantity: 1).quantity(days: 5, nights: 4) == 1)
    }
}

import Foundation
import Testing
@testable import WeShouldGoAI
@testable import WeShouldGoDomain

@Suite("Trip description rules")
struct TripDescriptionTests {
    let today = LocalDate(year: 2027, month: 1, day: 6) // a Wednesday
    let people = ["Kyle", "Sam", "June"]
    let codes: Set<String> = ["SAN", "LAX", "OGG"]

    func parse(_ text: String) -> TripDescription {
        TripDescriptionParser.heuristic(text, today: today, travelerNames: people, airportCodes: codes)
    }

    @Test("Drive, destination, nights and people")
    func driveTrip() {
        let trip = parse("Drive to Big Bear Lake with June and Sam for 2 nights to play in the snow")
        #expect(trip.mode == .drive)
        #expect(trip.destination == "Big Bear Lake")
        #expect(trip.nights == 2)
        #expect(Set(trip.travelerNames) == ["June", "Sam"])
        #expect(trip.tags.contains("snow"))
    }

    @Test("Weekends resolve to the coming Friday–Sunday")
    func weekend() {
        let trip = parse("next weekend in Joshua Tree, camping")
        #expect(trip.start == LocalDate(year: 2027, month: 1, day: 15))
        #expect(trip.end == LocalDate(year: 2027, month: 1, day: 17))
        #expect(trip.destination == "Joshua Tree")
        #expect(Set(trip.tags).isSuperset(of: ["camping", "desert"]))
    }

    @Test("Flights from named airports; a lone month is a window, not dates")
    func flight() {
        let trip = parse("Fly to Maui from SAN in April, 5 nights, beach")
        #expect(trip.mode == .fly)
        #expect(trip.departureAirports == ["SAN"])
        #expect(trip.start == nil)
        #expect(trip.targetWindow == "April 2027", "got \(String(describing: trip.targetWindow))")
        #expect(trip.destination == "Maui")
        #expect(trip.nights == 5)
    }

    @Test("Explicit dates via the data detector")
    func dates() throws {
        let trip = parse("Road trip to Sequoia March 12 to March 15")
        let start = try #require(trip.start)
        #expect(start.month == 3 && start.day == 12)
        #expect(trip.end?.day == 15)
        #expect(trip.mode == .drive)
    }

    @Test("Nothing invented when the text is vague")
    func vague() {
        let trip = parse("somewhere warm")
        #expect(trip.destination == nil && trip.start == nil && trip.mode == nil && trip.nights == nil)
    }

    @Test("\"Car-free\" describes the beach, not the way there")
    func carFree() {
        #expect(parse("flight to a warm car-free beach").mode == .fly)
        #expect(parse("somewhere warm and car-free").mode == nil)
        #expect(parse("fly to Denver and rent a car").mode == .fly)
        #expect(parse("take the car to the desert").mode == .drive)
    }

    @Test("Holiday weekends land on the holiday, not the coming weekend")
    func holidays() {
        let presidents = parse("Presidents Day weekend in Mammoth")
        #expect(presidents.start == LocalDate(year: 2027, month: 2, day: 12))
        #expect(presidents.end == LocalDate(year: 2027, month: 2, day: 15))
        #expect(presidents.targetWindow == "Presidents Day weekend")
        #expect(parse("memorial day weekend camping").start == LocalDate(year: 2027, month: 5, day: 28))
        #expect(parse("Thanksgiving weekend").start == LocalDate(year: 2027, month: 11, day: 25))
        #expect(parse("Labor Day weekend 2028").end == LocalDate(year: 2028, month: 9, day: 4))
    }

    @Test("The weekend of a Saturday is that weekend")
    func weekendOfSaturday() {
        // Feb 13, 2027 is a Saturday.
        let trip = parse("Big Bear the weekend of Feb 13")
        #expect(trip.start == LocalDate(year: 2027, month: 2, day: 12))
        #expect(trip.end == LocalDate(year: 2027, month: 2, day: 14))
    }

    @Test("Weeks, long weekends, and words that only look like months or tags")
    func durationsAndFalseFriends() {
        #expect(parse("two weeks in Portugal").nights == 14)
        #expect(parse("a long weekend in Tahoe").nights == 3)
        #expect(parse("we may go somewhere").targetWindow == nil)
        #expect(parse("somewhere warm in may").targetMonth == LocalDate(year: 2027, month: 5, day: 1))
        #expect(parse("a harvest dinner").tags.isEmpty)
        #expect(TripDescriptionParser.parseISO("2027-02-30") == nil)
    }
}

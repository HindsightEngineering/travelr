import Foundation
import Testing
@testable import WeShouldGoMaps

@Suite("Route sampling")
struct RoutePathTests {
    // A straight north-bound line ~111 km long (1° of latitude).
    let path = RoutePath(points: [Coordinate(latitude: 33, longitude: -117), Coordinate(latitude: 34, longitude: -117)])

    @Test("Position at a distance interpolates along the line")
    func interpolation() {
        #expect(abs(path.length - 110_900) < 1_000)
        let middle = path.coordinate(atMeters: path.length / 2)
        #expect(abs(middle.latitude - 33.5) < 0.001)
        #expect(path.coordinate(atMeters: -5) == Coordinate(latitude: 33, longitude: -117))
        #expect(path.coordinate(atMeters: path.length * 2) == Coordinate(latitude: 34, longitude: -117))
    }

    @Test("Break points every 90 minutes on a 3h40m drive")
    func breaks() {
        let depart = Date(timeIntervalSince1970: 1_800_000_000)
        let points = Finders.breakPoints(path: path, total: 220 * 60, departAt: depart, everyMinutes: 90)
        #expect(points.map(\.minutesIntoDrive) == [90, 180])
        #expect(points.first?.eta == depart.addingTimeInterval(90 * 60))
    }

    @Test("A 3-hour drive leaving at 10:30 crosses the lunch window")
    func lunchWindow() {
        let zone = TimeZone(identifier: "America/Los_Angeles")!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let depart = calendar.date(from: DateComponents(year: 2027, month: 2, day: 13, hour: 10, minute: 30))!
        let lunchMinutes = (0...180).map { Finders.localMinutes(depart.addingTimeInterval(Double($0) * 60), zone) }
        let lunch = Finders.defaultMealWindows[1]
        #expect(lunchMinutes.contains { $0 >= lunch.start && $0 <= lunch.end })
        #expect(Finders.searchRadius(minutes: 15) == 12_000)
    }
}

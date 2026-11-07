//
//  TravelrTests.swift
//  TravelrTests
//
//  Created by Kyle Hamilton on 7/20/26.
//

import Foundation
import Testing
@testable import Travelr

// MARK: - Helpers

private func destination(_ name: String,
                         types: [TripType] = [.beach],
                         prime: [Int] = [],
                         shoulder: [Int] = [],
                         kidFriendly: Bool = true,
                         driveableHint: Bool = false,
                         coordinate: Coordinate? = nil) -> Destination {
    Destination(id: name, name: name, region: "", summary: "", tripTypes: types,
                monthFit: Destination.monthFit(prime: prime, shoulder: shoulder),
                kidFriendly: kidFriendly, permitRequired: false,
                driveableHint: driveableHint, budgetTier: 2, whyNow: "",
                coordinate: coordinate)
}

// MARK: - Recommendation engine

struct RecommendationEngineTests {

    @Test func equalScoresSortByName() {
        let pool = [destination("Zion", prime: [5]), destination("Acadia", prime: [5])]
        let results = RecommendationEngine.recommend(
            for: TripQuery(months: [5], tripTypes: [.beach]), from: pool)
        #expect(results.map(\.destination.name) == ["Acadia", "Zion"])
    }

    @Test func bestMonthTieGoesToEarliestMonth() {
        let pool = [destination("Anywhere", prime: [3, 7, 11])]
        // Run several times — a Set's iteration order is what used to make this flaky.
        for _ in 0..<20 {
            let result = RecommendationEngine.recommend(
                for: TripQuery(months: [11, 7, 3], tripTypes: [.beach]), from: pool)
            #expect(result.first?.bestMonth == 3)
        }
    }

    @Test func primeBeatsShoulder() {
        let pool = [destination("Shoulder", shoulder: [6]), destination("Prime", prime: [6])]
        let results = RecommendationEngine.recommend(
            for: TripQuery(months: [6], tripTypes: [.beach]), from: pool)
        #expect(results.first?.destination.name == "Prime")
    }

    @Test func outOfSeasonAndWrongTypeAreDropped() {
        let pool = [destination("Winter", prime: [1]),
                    destination("Snow", types: [.snow], prime: [6])]
        let results = RecommendationEngine.recommend(
            for: TripQuery(months: [6], tripTypes: [.beach]), from: pool)
        #expect(results.isEmpty)
    }

    @Test func kidsFilterRemovesUnfriendly() {
        let pool = [destination("Rugged", prime: [6], kidFriendly: false),
                    destination("Easy", prime: [6], kidFriendly: true)]
        let results = RecommendationEngine.recommend(
            for: TripQuery(months: [6], tripTypes: [.beach], kidsComingAlong: true), from: pool)
        #expect(results.map(\.destination.name) == ["Easy"])
    }

    @Test func driveableUsesDistanceFromHome() {
        let sanDiego = Coordinate(latitude: 32.72, longitude: -117.16)
        let palmSprings = Coordinate(latitude: 33.83, longitude: -116.55)   // ~85 mi
        let kauai = Coordinate(latitude: 22.18, longitude: -159.65)
        let near = destination("Near", prime: [6], driveableHint: false, coordinate: palmSprings)
        let far = destination("Far", prime: [6], driveableHint: true, coordinate: kauai)
        let home = HomeBase(coordinate: sanDiego, maxDriveMiles: 300)

        // Distance overrides the source's hint in both directions.
        #expect(near.isDriveable(from: home))
        #expect(!far.isDriveable(from: home))
        // No home → the hint stands in.
        #expect(!near.isDriveable(from: nil))
        #expect(far.isDriveable(from: nil))

        let results = RecommendationEngine.recommend(
            for: TripQuery(months: [6], tripTypes: [.beach], preferDriveable: true),
            from: [far, near], home: home)
        #expect(results.first?.destination.name == "Near")
        #expect(results.first?.score == 120)
    }

    @Test func seedDataHasStableUniqueIDs() {
        let ids = SeedData.destinations.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(SeedData.destinations.allSatisfy { $0.coordinate != nil })
    }
}

// MARK: - Spreadsheet parsing

struct SpreadsheetTests {

    @Test(arguments: [
        ("May-Sep", [5, 6, 7, 8, 9]),
        ("Nov–Mar", [1, 2, 3, 11, 12]),
        ("Jan, Feb", [1, 2]),
        ("3/4/5", [3, 4, 5]),
        ("Spring", [3, 4, 5]),
        ("winter", [1, 2, 12]),
        ("late February", [2]),
        ("June to August", [6, 7, 8]),
        ("Year-round", Array(1...12)),
        ("", []),
    ])
    func parsesMonths(text: String, expected: [Int]) {
        #expect(TripRowMapper.parseMonths(text) == expected)
    }

    @Test func parsesTripTypes() {
        #expect(TripRowMapper.parseTypes("Beach, Road Trip") == [.beach, .roadTrip])
        #expect(TripRowMapper.parseTypes("hiking / hot springs") == [.backpacking, .hotSprings])
        #expect(TripRowMapper.parseTypes("Skiing") == [.snow])
        #expect(TripRowMapper.parseTypes("museum") == [])
    }

    @Test func parsesBooleansAndBudget() {
        #expect(TripRowMapper.parseBool("Yes") == true)
        #expect(TripRowMapper.parseBool("✓") == true)
        #expect(TripRowMapper.parseBool("no") == false)
        #expect(TripRowMapper.parseBool("") == nil)
        #expect(TripRowMapper.parseBudget("$$$") == 3)
        #expect(TripRowMapper.parseBudget("cheap") == 1)
        #expect(TripRowMapper.parseBudget("7") == 3)
    }

    @Test func csvHandlesQuotesAndNewlines() {
        let csv = "Name,Notes\r\n\"Big Sur, CA\",\"Says \"\"wow\"\"\nand more\"\r\n,\r\n"
        let rows = SpreadsheetTripReader.parseDelimited(csv, delimiter: ",")
        #expect(rows == [["Name", "Notes"], ["Big Sur, CA", "Says \"wow\"\nand more"]])
    }

    @Test func detectsSemicolonDelimiter() {
        #expect(SpreadsheetTripReader.guessDelimiter("Name;Region;Types\nA;B;C") == ";")
        #expect(SpreadsheetTripReader.guessDelimiter("Name,Region\nA,B") == ",")
    }

    @Test func mapsLabeledRows() throws {
        let rows = [
            ["My trip list"],                                    // title row above the header
            ["Destination", "Where", "Type", "Best Months", "OK Months", "Kids", "Budget"],
            ["Joshua Tree", "California", "Backpacking, Road Trip", "Mar-May", "Oct-Nov", "yes", "$"],
            ["", "", "", "", "", "", ""],                        // blank row skipped
            ["Mystery Spot", "Somewhere", "", "", "", "", ""],
        ]
        let ideas = try #require(TripRowMapper.map(rows: rows))
        #expect(ideas.count == 2)

        let joshua = ideas[0]
        #expect(joshua.destination.name == "Joshua Tree")
        #expect(joshua.destination.region == "California")
        #expect(joshua.destination.tripTypes == [.backpacking, .roadTrip])
        #expect(joshua.destination.fit(forMonth: 4) == .prime)
        #expect(joshua.destination.fit(forMonth: 10) == .shoulder)
        #expect(joshua.destination.fit(forMonth: 7) == .off)
        #expect(joshua.destination.kidFriendly)
        #expect(joshua.destination.budgetTier == 1)
        #expect(!joshua.needsReview)

        // No type and no season → still imported, but flagged, and
        // workable year-round so it isn't silently invisible.
        let mystery = ideas[1]
        #expect(mystery.needsReview)
        #expect(mystery.destination.fit(forMonth: 1) == .shoulder)
    }

    @Test func unlabeledSheetReturnsNil() {
        #expect(TripRowMapper.map(rows: [["Hawaii", "summer"], ["Utah", "fall"]]) == nil)
    }

    @Test func dedupKeyIgnoresCaseAndPunctuation() {
        #expect(TripIdea.dedupKey(name: "Puerto Vallarta!", region: "Jalisco, México")
                == TripIdea.dedupKey(name: "puerto vallarta", region: "jalisco mexico"))
    }
}

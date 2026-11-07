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

// MARK: - Trip planner

struct ClaudePlannerTests {

    /// A trimmed-down real response shape: thinking, a web search, its
    /// results, then the save_trip_plan tool call.
    private let response = """
    {
      "id": "msg_1", "type": "message", "role": "assistant", "model": "claude-opus-5-5",
      "stop_reason": "tool_use",
      "content": [
        {"type": "thinking", "thinking": "", "signature": "sig"},
        {"type": "server_tool_use", "id": "srvtoolu_1", "name": "web_search",
         "input": {"query": "Lost Coast Trail best time permits"}},
        {"type": "web_search_tool_result", "tool_use_id": "srvtoolu_1",
         "content": [
           {"type": "web_search_result", "url": "https://www.blm.gov/lost-coast", "title": "BLM"},
           {"type": "web_search_result", "url": "https://example.com/tides", "title": "Tides"}
         ]},
        {"type": "tool_use", "id": "toolu_1", "name": "save_trip_plan",
         "input": {
           "name": "Lost Coast Trail", "region": "Northern California",
           "summary": "Three days of wild coastline.",
           "trip_types": ["Backpacking", "Beach", "Spaceflight"],
           "best_months": [6, 7, 8, 9], "ok_months": [5, 9, 10],
           "kid_friendly": false, "permit_required": true, "budget_tier": 1,
           "why_now": "Dry trail and calmer surf.",
           "latitude": 40.02, "longitude": -124.07,
           "tips": ["Book the permit early", "Carry a tide table", "Bring a bear canister", "Pack layers", "Extra"]
         }}
      ]
    }
    """

    @Test func parsesPlanAndSources() throws {
        let parsed = try ClaudeTripPlanner.parse(Data(response.utf8))
        #expect(parsed.stopReason == "tool_use")
        #expect(parsed.sources == ["https://www.blm.gov/lost-coast", "https://example.com/tides"])

        let input = try #require(parsed.planInput)
        let plan = try ClaudeTripPlanner.decodePlan(input)
        let d = plan.destination
        #expect(d.name == "Lost Coast Trail")
        // Unknown types are dropped rather than failing the whole plan.
        #expect(d.tripTypes == [.backpacking, .beach])
        // Best wins when a month is in both lists.
        #expect(d.fit(forMonth: 9) == .prime)
        #expect(d.fit(forMonth: 5) == .shoulder)
        #expect(d.permitRequired)
        #expect(d.coordinate == Coordinate(latitude: 40.02, longitude: -124.07))
        #expect(plan.tips.count == 4)
    }

    @Test func pausedTurnHasNoPlan() throws {
        let paused = """
        {"stop_reason": "pause_turn", "content": [
          {"type": "server_tool_use", "id": "srvtoolu_1", "name": "web_search", "input": {"query": "x"}}
        ]}
        """
        let parsed = try ClaudeTripPlanner.parse(Data(paused.utf8))
        #expect(parsed.stopReason == "pause_turn")
        #expect(parsed.planInput == nil)
        #expect(parsed.content.count == 1)   // echoed back unchanged to resume
    }

    @Test func searchErrorIsNotASource() throws {
        let failed = """
        {"stop_reason": "end_turn", "content": [
          {"type": "web_search_tool_result", "tool_use_id": "s1",
           "content": {"type": "web_search_tool_result_error", "error_code": "max_uses_exceeded"}}
        ]}
        """
        #expect(try ClaudeTripPlanner.parse(Data(failed.utf8)).sources.isEmpty)
    }

    @Test func nullCoordinatesAreAllowed() throws {
        let input = """
        {"name": "Somewhere", "region": "", "summary": "", "trip_types": [], "best_months": [],
         "ok_months": [], "kid_friendly": true, "permit_required": false, "budget_tier": 9,
         "why_now": "", "latitude": null, "longitude": null, "tips": []}
        """
        let plan = try ClaudeTripPlanner.decodePlan(Data(input.utf8))
        #expect(plan.destination.coordinate == nil)
        #expect(plan.destination.budgetTier == 3)   // clamped
    }

    @Test func promptIncludesExistingDetails() {
        let existing = Destination(id: "x", name: "Zion", region: "Utah", summary: "",
                                   tripTypes: [.backpacking], monthFit: [4: .prime],
                                   kidFriendly: false, permitRequired: false, driveableHint: false,
                                   budgetTier: 2, whyNow: "", coordinate: nil)
        let prompt = TripPlanner.prompt(notes: "  Narrows hike  ", existing: existing)
        #expect(prompt.hasPrefix("Trip notes from the traveler:\nNarrows hike"))
        #expect(prompt.contains("Name: Zion"))
        #expect(prompt.contains("Best months: 4"))
        #expect(!TripPlanner.prompt(notes: "Zion", existing: nil).contains("Already saved"))
    }
}

@MainActor
struct AppRouterTests {

    @Test func deepLinksOpenScreens() {
        let router = AppRouter()
        router.handle(URL(string: "travelr://trips")!)
        #expect(router.selectedTab == .trips)

        router.showSettings = true
        router.handle(URL(string: "travelr://add-idea")!)
        #expect(router.showQuickAdd)
        #expect(!router.showSettings)   // never two sheets at once

        router.handle(URL(string: "https://example.com/finder")!)
        #expect(router.selectedTab == .trips)   // other schemes ignored
    }
}

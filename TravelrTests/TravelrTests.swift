//
//  TravelrTests.swift
//  TravelrTests
//
//  Created by Kyle Hamilton on 7/20/26.
//

import Foundation
import Testing
import WeShouldGoAI
import WeShouldGoDomain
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
        ("1 June - 10 July", [6, 7]),
        ("June to August", [6, 7, 8]),
        ("Year-round", Array(1...12)),
        ("", []),
    ])
    func parsesMonths(text: String, expected: [Int]) {
        #expect(TripRowMapper.parseMonths(text) == expected)
    }

    @Test func parsesTripTypes() {
        #expect(TripRowMapper.parseTypes("Beach, Road Trip") == [.beach, .roadTrip])
        #expect(TripRowMapper.parseTypes("hiking / hot springs") == [.hiking, .hotSprings])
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
        // "Trip Ideas" in Shortcuts: the idea list, not the planner.
        router.handle(URL(string: "travelr://trips")!)
        #expect(router.selectedTab == .ideas)
        router.handle(URL(string: "travelr://plan")!)
        #expect(router.selectedTab == .trips)

        router.showSettings = true
        router.handle(URL(string: "travelr://add-idea")!)
        #expect(router.showQuickAdd)
        #expect(!router.showSettings)   // never two sheets at once

        router.handle(URL(string: "https://example.com/finder")!)
        #expect(router.selectedTab == .trips)   // other schemes ignored
    }
}

// MARK: - We Should Go selection features

private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
    Calendar.current.date(from: DateComponents(year: y, month: m, day: d))!
}

struct CuratedSelectionTests {

    private func pick(_ name: String,
                      mode: Travelr.TravelMode = .drive,
                      days: ClosedRange<Int> = 2...4,
                      bookAhead: Int = 0,
                      minKidAge: Int = 0,
                      parties: Set<TravelParty> = [],
                      familyCost: [Int] = [],
                      comfort: ComfortRating = .unknown) -> Destination {
        var d = destination(name, prime: [6], driveableHint: mode == .drive)
        d.travelMode = mode
        d.minDays = days.lowerBound
        d.maxDays = days.upperBound
        d.bookAheadDays = bookAhead
        d.minKidAge = minKidAge
        d.parties = parties
        d.familyCost = familyCost
        d.comfort = comfort
        return d
    }

    private let today = day(2026, 12, 3)

    @Test func emptyTripTypesMeansAny() {
        let pool = [destination("Snow", types: [.snow], prime: [6])]
        let results = RecommendationEngine.recommend(
            for: TripQuery(months: [6], tripTypes: []), from: pool, today: today)
        #expect(results.count == 1)
    }

    @Test func partyMustBeSuited() {
        let pool = [pick("Adults", parties: [.couple, .solo]), pick("Anyone")]
        var query = TripQuery(months: [6], tripTypes: [])
        query.party = .family
        let names = RecommendationEngine.recommend(for: query, from: pool, today: today)
            .map(\.destination.name)
        #expect(names == ["Anyone"])
    }

    @Test func lengthFitScoresAndExplains() {
        let pool = [pick("Weekend", days: 2...4), pick("Long", days: 9...14)]
        var query = TripQuery(months: [6], tripTypes: [])
        query.length = .longWeekend
        let results = RecommendationEngine.recommend(for: query, from: pool, today: today)
        #expect(results.map(\.destination.name) == ["Weekend", "Long"])
        #expect(results[0].score == 115)
        #expect(results[0].reasons.contains("Fits a long weekend"))
        #expect(results[1].score == 75)
    }

    @Test func travelLimitFiltersByMode() {
        let pool = [pick("Drive"), pick("Nonstop", mode: .nonstop), pick("Connect", mode: .connecting)]
        var query = TripQuery(months: [6], tripTypes: [])
        query.travelLimit = .driveOnly
        #expect(RecommendationEngine.recommend(for: query, from: pool, today: today)
            .map(\.destination.name) == ["Drive"])
        query.travelLimit = .driveOrNonstop
        #expect(Set(RecommendationEngine.recommend(for: query, from: pool, today: today)
            .map(\.destination.name)) == ["Drive", "Nonstop"])
    }

    @Test func budgetUsesLowEndOfCost() {
        let pool = [pick("Cheap", familyCost: [800, 1500]), pick("Pricey", familyCost: [6000, 9000]),
                    pick("Unknown")]
        var query = TripQuery(months: [6], tripTypes: [])
        query.maxBudgetDollars = 5000
        #expect(Set(RecommendationEngine.recommend(for: query, from: pool, today: today)
            .map(\.destination.name)) == ["Cheap", "Unknown"])
    }

    @Test func youngKidsHoldBackTripsThatNeedOlderKids() {
        let pool = [pick("Rugged", minKidAge: 7), pick("Easy")]
        var query = TripQuery(months: [6], tripTypes: [])
        query.party = .family
        query.youngestChildBirth = day(2025, 1, 1)
        let ranked = RecommendationEngine.rank(for: query, from: pool, today: today)
        #expect(ranked.matches.map(\.destination.name) == ["Easy"])
        #expect(ranked.matches[0].reasons.contains("Toddler-friendly"))
        #expect(ranked.laterWhenKidsOlder.map(\.neededAge) == [7])
    }

    @Test func bookByAndLateFlag() {
        let pool = [pick("Soon", bookAhead: 365), pick("Plenty", bookAhead: 30)]
        let results = RecommendationEngine.recommend(
            for: TripQuery(months: [6], tripTypes: []), from: pool, today: today)
        let soon = results.first { $0.destination.name == "Soon" }
        let plenty = results.first { $0.destination.name == "Plenty" }
        #expect(soon?.isBookingLate == true)
        #expect(plenty?.isBookingLate == false)
        #expect(plenty?.suggestedStart == day(2027, 6, 5))   // first Saturday of June 2027
        #expect(plenty?.bookBy == day(2027, 5, 6))
    }

    @Test func anyTimeUsesNextPeakMonth() {
        let pool = [destination("Winter", prime: [1, 2]), destination("Summer", prime: [7])]
        let results = RecommendationEngine.recommend(
            for: TripQuery(months: [], tripTypes: []), from: pool, today: today)
        #expect(results.first { $0.destination.name == "Winter" }?.bestMonth == 1)
        #expect(results.first { $0.destination.name == "Summer" }?.bestMonth == 7)
    }

    @Test func firstSaturdayRollsToNextYear() {
        #expect(RecommendationEngine.firstSaturday(ofMonth: 12, onOrAfter: day(2026, 12, 3)) == day(2026, 12, 5))
        #expect(RecommendationEngine.firstSaturday(ofMonth: 11, onOrAfter: day(2026, 12, 3)) == day(2027, 11, 6))
        // Late in the month there's still a Saturday left this year...
        #expect(RecommendationEngine.firstSaturday(ofMonth: 12, onOrAfter: day(2026, 12, 24)) == day(2026, 12, 26))
        // ...until there isn't.
        #expect(RecommendationEngine.firstSaturday(ofMonth: 12, onOrAfter: day(2026, 12, 27)) == day(2027, 12, 4))
    }

    @Test func comfortFilter() {
        let pool = [pick("C", comfort: .celebrated), pick("W", comfort: .welcome), pick("N", comfort: .notTypical)]
        var query = TripQuery(months: [6], tripTypes: [])
        query.comfort = .welcomeOrBetter
        let results = RecommendationEngine.recommend(for: query, from: pool, today: today)
        #expect(results.map(\.destination.name) == ["C", "W"])   // celebrated gets +4
    }

    @Test func curatedPicksAreUsable() {
        let picks = CuratedPicks.destinations
        #expect(picks.count == 55)
        #expect(Set(picks.map(\.id)).count == picks.count)
        #expect(picks.allSatisfy { !$0.tripTypes.isEmpty && !$0.monthFit.isEmpty && $0.travelMode != .unknown })
    }

    @Test func soloCostIsSixtyPercentOfCouple() {
        var d = destination("X")
        d.adultsCost = [1000, 2000]
        #expect(d.cost(for: .solo) == 600...1200)
        #expect(d.cost(for: .family) == nil)
    }
}

// MARK: - Trip options (Claude)

struct TripOptionsDecodingTests {

    @Test func decodesSeveralOptionsWithSources() throws {
        let input = """
        {"options": [
          {"name": "Big Bear Lake", "region": "Southern California", "summary": "Snow play.",
           "fit_reason": "Closest reliable snow.", "trip_types": ["Snow"], "best_months": [1, 2],
           "ok_months": [12, 3], "kid_friendly": true, "permit_required": false, "budget_tier": 2,
           "why_now": "Deepest snow.", "travel_mode": "drive", "travel_hours": 2.5,
           "min_days": 2, "max_days": 4, "book_ahead_days": 45, "anchor_booking": "Cabin",
           "international": false, "heads_up": "Carry chains.", "latitude": null, "longitude": null,
           "tips": ["Go midweek"], "source_urls": ["https://example.com/bigbear", "not a url"]},
          {"name": "Mammoth Lakes", "region": "California", "summary": "", "fit_reason": "",
           "trip_types": ["Snow"], "best_months": [2], "ok_months": [], "kid_friendly": true,
           "permit_required": false, "budget_tier": 3, "why_now": "", "travel_mode": "drive",
           "travel_hours": 6, "min_days": 3, "max_days": 5, "book_ahead_days": 60,
           "anchor_booking": "", "international": false, "heads_up": "", "latitude": 37.6,
           "longitude": -118.97, "tips": [], "source_urls": []}
        ]}
        """
        let plans = try ClaudeTripPlanner.decodeOptions(Data(input.utf8))
        #expect(plans.count == 2)
        #expect(plans[0].fitReason == "Closest reliable snow.")
        #expect(plans[0].destination.travelMode == .drive)
        #expect(plans[0].destination.driveableHint)
        #expect(plans[0].destination.bookAheadDays == 45)
        #expect(plans[0].sources == ["https://example.com/bigbear"])
        #expect(plans[1].destination.coordinate != nil)
    }

    @Test func parseFindsTheOptionsTool() throws {
        let response = """
        {"stop_reason": "tool_use", "content": [
          {"type": "tool_use", "id": "t1", "name": "save_trip_options", "input": {"options": []}}
        ]}
        """
        #expect(try ClaudeTripPlanner.parse(Data(response.utf8), toolName: "save_trip_options").planInput != nil)
        #expect(try ClaudeTripPlanner.parse(Data(response.utf8)).planInput == nil)
    }

    @Test func dedupeDropsRepeatsAndBlanks() {
        func plan(_ name: String, _ region: String) -> TripPlan {
            var d = destination(name)
            d.region = region
            return TripPlan(destination: d, tips: [], sources: [], notice: nil)
        }
        let kept = TripPlanner.dedupe([plan("Big Bear", "CA"), plan("big bear", "ca"), plan("", ""),
                                       plan("Mammoth", "CA")])
        #expect(kept.map(\.destination.name) == ["Big Bear", "Mammoth"])
    }

    @Test func optionsPromptListsSavedTrips() {
        let prompt = TripPlanner.optionsPrompt(notes: " snow ", count: 3,
                                               savedNames: ["Big Bear", " "], homeName: "Vista, CA")
        #expect(prompt.contains("Suggest 3 different destinations"))
        #expect(prompt.contains("- Big Bear"))
        #expect(prompt.contains("lives in Vista, CA"))
    }
}

// MARK: - Master destination list import

struct MasterListImportTests {

    private let header = ["Destination / Event", "Distance Tier", "Region / Group", "♨️ Springs",
                          "🌊 Swim", "👙 Cloth-Opt", "🔥 Event", "🏕 Wild", "🎨 Art",
                          "👨‍👩‍👧 Family", "🌈 Femme", "Best Months", "Summary", "Link"]

    private func row(_ name: String, tier: String, region: String = "", springs: String = "",
                     swim: String = "", co: String = "", event: String = "", wild: String = "",
                     art: String = "", family: String = "", femme: String = "",
                     months: String, summary: String = "") -> [String] {
        [name, tier, region, springs, swim, co, event, wild, art, family, femme, months, summary, "Link"]
    }

    @Test func mapsMasterListColumns() throws {
        let rows = [
            header,
            row("Black's Beach", tier: "1 · Short road trip", swim: "✓", co: "✓",
                femme: "Celebrated", months: "year-round",
                summary: "Dramatic cliffs, tight naturist community below Torrey Pines."),
            row("Big Bear / Wrightwood snow days", tier: "1 · Short road trip", family: "✓",
                femme: "Welcome", months: "Dec–Mar", summary: "Sledding and first ski runs."),
            row("Bombay Beach Biennale", tier: "1 · Short road trip", event: "✓", art: "✓",
                femme: "Celebrated", months: "spring (dates semi-secret)"),
            row("Fossil Creek, Arizona", tier: "2 · Long road trip", swim: "✓", wild: "✓",
                family: "✓", months: "Apr–Oct (permit)", summary: "Travertine-blue spring creek pools."),
            row("Berlin lakes & FKK culture", tier: "4 · Multi-stop flight", region: "Europe",
                swim: "✓", co: "✓", event: "🔥", art: "🎨", months: "Jun–Sep"),
        ]
        let ideas = try #require(TripRowMapper.map(rows: rows))
        #expect(ideas.count == 5)

        let blacks = ideas[0].destination
        #expect(blacks.tripTypes == [.beach, .clothingOptional])
        #expect(blacks.travelMode == .drive)
        #expect(blacks.travelLabel == "Short road trip")
        #expect(blacks.driveableHint)
        #expect(blacks.comfort == .celebrated)
        #expect(blacks.link == "")                       // "Link" display text isn't a URL
        #expect(blacks.monthFit.count == 12)
        #expect(ideas[0].unclear.isEmpty)

        let bigBear = ideas[1]
        #expect(bigBear.destination.tripTypes == [.snow])
        #expect(bigBear.destination.kidFriendly)
        #expect(!bigBear.needsReview)

        #expect(ideas[2].destination.tripTypes == [.festival, .culture])
        #expect(ideas[2].destination.fit(forMonth: 4) == .prime)

        #expect(ideas[3].destination.tripTypes == [.lakes, .hiking])
        #expect(ideas[3].destination.fit(forMonth: 7) == .prime)

        let berlin = ideas[4].destination
        #expect(berlin.tripTypes == [.lakes, .clothingOptional, .festival, .culture])
        #expect(berlin.travelMode == .connecting)
        #expect(berlin.region == "Europe")
    }

    @Test func unparsedCellsAreHandedToTheResolver() throws {
        let rows = [
            ["Name", "Type", "Season", "Vibe", "Femme"],
            ["Dallas (DFW)", "", "holidays", "family anchor", "Mixed"],
            ["Mystery Fest", "museum, Festival", "dates TBD", "", "sort of"],
        ]
        let ideas = try #require(TripRowMapper.map(rows: rows))

        let dallas = ideas[0]
        #expect(dallas.destination.fit(forMonth: 12) == .prime)
        #expect(dallas.unclear == ["Trip Types": "(blank)"])
        #expect(dallas.otherColumns == ["Vibe": "family anchor"])

        let mystery = ideas[1]
        #expect(mystery.destination.tripTypes == [.festival])
        #expect(mystery.unclear["Trip Types"] == "museum")
        #expect(mystery.unclear["Best Months"] == "dates TBD")
        #expect(mystery.unclear["Femme / Comfort"] == "sort of")
        #expect(mystery.needsReview)

        let prompt = ImportResolver.prompt(for: mystery)
        #expect(prompt.contains("Destination: Mystery Fest"))
        #expect(prompt.contains("- Best Months: \"dates TBD\""))
        #expect(prompt.contains("Trip types already known: Festival"))
    }

    @Test(arguments: [
        ("Memorial Day weekend", [5]),
        ("holidays", [11, 12]),
        ("Jun–Sep or Dec–Mar", [1, 2, 3, 6, 7, 8, 9, 12]),
        ("mid-Aug–Dec (low water)", [8, 9, 10, 11, 12]),
        ("Jun–Sep (year-round locals)", [6, 7, 8, 9]),
        ("Apr–May (Jazz Fest), Feb (Mardi Gras)", [2, 4, 5]),
        ("spring (dates semi-secret)", [3, 4, 5]),
        ("mid–late Oct", [10]),
        ("May & Oct", [5, 10]),
        ("late Jul–mid Sep", [7, 8, 9]),
    ])
    func parsesMasterListSeasons(text: String, expected: [Int]) {
        #expect(TripRowMapper.parseMonths(text) == expected)
    }

    @Test func parsesTierAndComfort() {
        #expect(TripRowMapper.parseTier("1 · Short road trip")?.mode == .drive)
        #expect(TripRowMapper.parseTier("1 · Short road trip")?.label == "Short road trip")
        #expect(TripRowMapper.parseTier("3")?.mode == .nonstop)
        #expect(TripRowMapper.parseTier("3")?.label == "Nonstop flight")
        #expect(TripRowMapper.parseTier("4 · Multi-stop flight")?.mode == .connecting)
        #expect(TripRowMapper.parseTier("120") == nil)   // miles, not a tier
        #expect(TripRowMapper.parseComfort("Not typical") == .notTypical)
        #expect(TripRowMapper.parseComfort("Welcome") == .welcome)
        #expect(TripRowMapper.parseComfort("") == .unknown)
    }
}

// MARK: - Finder → trip planner

@MainActor
struct PlanBridgeTests {

    @Test func prefillCarriesThePicksDetails() {
        var pick = destination("Joshua Tree", types: [.hiking])
        pick.region = "California"
        pick.travelMode = .drive
        pick.minDays = 2
        pick.maxDays = 4
        pick.bookAheadDays = 180
        pick.anchorBooking = "Campsite on recreation.gov"
        pick.international = false

        let prefill = PlanBridge.prefill(for: pick, start: day(2027, 3, 6), party: .couple)
        #expect(prefill.title == "Joshua Tree")
        #expect(prefill.destination == "Joshua Tree, California")
        #expect(prefill.mode == .drive)
        #expect(prefill.tags == ["hiking"])
        #expect(prefill.adultsOnly)
        #expect(prefill.bookAheadDays == 180)
        #expect(prefill.anchorBooking == "Campsite on recreation.gov")
        #expect(prefill.latitude == nil)          // looked up in Apple Maps by the editor
        #expect(prefill.window?.lowerBound == LocalDate(year: 2027, month: 3, day: 6))
        #expect(prefill.window?.upperBound == LocalDate(year: 2027, month: 3, day: 8))
    }

    @Test func flightsAndInternationalTags() {
        var pick = destination("Ibiza & Formentera", types: [.beach, .clothingOptional])
        pick.travelMode = .connecting
        pick.international = true
        let prefill = PlanBridge.prefill(for: pick, start: nil, party: .family)
        #expect(prefill.mode == .fly)
        #expect(prefill.window == nil)
        #expect(!prefill.adultsOnly)
        #expect(prefill.tags == ["beach", "clothing-optional", "international"])
    }
}

// MARK: - Itinerary

struct ItineraryPlannerTests {

    @Test(arguments: [
        ("09:30", 570), ("9:30 AM", 570), ("2pm", 840), ("12am", 0), ("12:15 pm", 735),
        ("14:00", 840), ("25:00", nil), ("morning", nil),
    ] as [(String, Int?)])
    func parsesTimes(text: String, expected: Int?) {
        #expect(ItineraryPlanner.minutes(from: text) == expected)
    }

    @Test func promptCarriesDatesPeopleAndRequest() {
        var maui = destination("Maui")
        maui.region = "Hawaii"
        let request = ItineraryRequest(destination: maui,
                                       notes: "somewhere warm with a beach in April for a week",
                                       start: day(2027, 4, 3), nights: 7,
                                       travelers: "2 adults, kids aged 2 and 5",
                                       homeName: "Vista, CA", hasNappers: true)
        #expect(request.dayCount == 8)
        let prompt = ItineraryPlanner.prompt(for: request, days: 7, stopsPerDay: 4)
        #expect(prompt.contains("Destination: Maui, Hawaii"))
        #expect(prompt.contains("7 nights starting Saturday, April 3, 2027"))
        #expect(prompt.contains("Day 8 is departure day"))
        #expect(prompt.contains("2 adults, kids aged 2 and 5"))
        #expect(prompt.contains("naps midday"))
        #expect(prompt.contains("Plan Day 1 through Day 7, at most 4 stops a day"))
    }

    @Test func decodesClaudeItinerary() throws {
        let input = """
        {"stay_area": "Kīhei", "stay_reason": "Calm water and easy beaches.",
         "days": [
           {"title": "Arrive", "stops": [
             {"time": "15:00", "title": "Check in and pool", "place_name": "", "category": "other", "note": ""},
             {"time": "18:30", "title": "Dinner", "place_name": "Coconut's Fish Cafe", "category": "food", "note": "No reservations."}
           ]},
           {"title": "Beach day", "stops": [
             {"time": "8:00", "title": "Snorkel", "place_name": "Kamaole Beach III", "category": "unknown", "note": ""}
           ]}
         ],
         "tips": ["Book the snorkel boat early"], "source_urls": ["https://example.com", "x"]}
        """
        let plan = try ClaudeTripPlanner.decodeItinerary(Data(input.utf8))
        #expect(plan.stayArea == "Kīhei")
        #expect(plan.days.map(\.index) == [0, 1])
        #expect(plan.days[0].stops[1].minutes == 18 * 60 + 30)
        #expect(plan.days[0].stops[1].placeName == "Coconut's Fish Cafe")
        #expect(plan.days[1].stops[0].category == "other")
        #expect(plan.sources == ["https://example.com"])
    }
}

@MainActor
struct DescribedTimingTests {

    @Test func monthAndWeekFromTheDescription() {
        var described = TripDescription()
        described.targetWindow = "April 2027"
        described.nights = 7
        let timing = PlanBridge.timing(from: described, destination: destination("Maui"),
                                       today: day(2026, 12, 3))
        #expect(timing.start == day(2027, 4, 3))      // first Saturday in April
        #expect(timing.nights == 7)
    }

    @Test func fallsBackToTheDestination() {
        var pick = destination("Big Bear", prime: [1])
        pick.minDays = 2
        pick.maxDays = 3
        let timing = PlanBridge.timing(from: nil, destination: pick, today: day(2026, 12, 3))
        #expect(timing.start == day(2027, 1, 2))
        #expect(timing.nights == 2)                    // 2–3 day trip → 3 days → 2 nights
    }
}

// MARK: - Pasted lists and form helpers

struct PastedListTests {

    @Test func bulletsNumbersAndBoxesAreStripped() {
        let text = """
            • Zion — go in spring
            2. Lost Coast Trail

            3) Joshua Tree
            - [ ] Catalina
            49er Trail
            4.5 mile loop at Torrey Pines
            """
        #expect(TripImportManager.listLines(in: text) == [
            "Zion — go in spring", "Lost Coast Trail", "Joshua Tree", "Catalina",
            "49er Trail", "4.5 mile loop at Torrey Pines",
        ])
    }

    @Test func blankPasteFindsNothing() async {
        await #expect(throws: (any Error).self) { try await TripImportManager.importText(" \n • \n") }
    }

    @Test func everyLineBecomesAnIdeaWithoutTheModel() async throws {
        guard !AITripAnalyzer.isAvailable else { return }
        let text = (1...25).map { "Place \($0) — note \($0)" }.joined(separator: "\n")
        let ideas = try await TripImportManager.importText(text)
        #expect(ideas.count == 25)
        #expect(ideas[0].destination.name == "Place 1")
        #expect(ideas[0].destination.summary == "Place 1 — note 1")
        #expect(ideas.count(where: { $0.needsReview }) == 25)
    }

    @Test func importSummaryCountsDuplicates() {
        #expect(TripImportCoordinator.summary(added: 1, skipped: 0) == "1 idea added.")
        #expect(TripImportCoordinator.summary(added: 3, skipped: 1) == "3 ideas added. 1 was already on your list.")
    }

    @Test func airportCodesAcceptAnySeparator() {
        #expect(AirportCodesField.parse("san, lax SNA") == ["SAN", "LAX", "SNA"])
        #expect(AirportCodesField.parse("SAN, ") == ["SAN"])
    }
}

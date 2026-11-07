import Foundation

// MARK: - Seed Data (personal test set)
// Starter ideas, shown only until trip ideas are imported from a folder.
// `driveableHint` assumes a Southern California home; once a home is set
// in Settings, the coordinates decide instead.

nonisolated enum SeedData {

    static let destinations: [Destination] = [

        Destination(
            id: "kalalau-trail",
            name: "Kalalau Trail",
            region: "Kauai, HI",
            summary: "11-mile Nā Pali Coast trek to a remote beach. The benchmark backpacking trip.",
            tripTypes: [.backpacking, .beach],
            monthFit: [4: .prime, 5: .prime, 6: .prime, 7: .prime, 8: .prime, 9: .prime,
                       3: .shoulder, 10: .shoulder],
            kidFriendly: false,
            permitRequired: true,
            driveableHint: false,
            budgetTier: 2,
            whyNow: "Dry season means safer stream crossings and a camp-able Kalalau Beach.",
            coordinate: Coordinate(latitude: 22.18, longitude: -159.65)
        ),

        Destination(
            id: "waimanu-valley",
            name: "Waimanu Valley",
            region: "Big Island, HI",
            summary: "Steep, rugged descent into a Jurassic valley with black sand and waterfalls.",
            tripTypes: [.backpacking],
            monthFit: [5: .prime, 6: .prime, 7: .prime, 8: .prime, 9: .prime,
                       4: .shoulder, 10: .shoulder],
            kidFriendly: false,
            permitRequired: true,
            driveableHint: false,
            budgetTier: 2,
            whyNow: "Summer keeps the Muliwai Trail's stream crossings manageable.",
            coordinate: Coordinate(latitude: 20.15, longitude: -155.63)
        ),

        Destination(
            id: "lost-coast-trail",
            name: "Lost Coast Trail",
            region: "Northern California",
            summary: "25 miles of wild, roadless Pacific coastline. Tide-table backpacking.",
            tripTypes: [.backpacking, .beach],
            monthFit: [5: .prime, 6: .prime, 7: .prime, 8: .prime, 9: .prime,
                       4: .shoulder, 10: .shoulder],
            kidFriendly: false,
            permitRequired: true,
            driveableHint: true,
            budgetTier: 1,
            whyNow: "Long days and calmer surf windows for the impassable-at-high-tide sections.",
            coordinate: Coordinate(latitude: 40.02, longitude: -124.07)
        ),

        Destination(
            id: "trans-catalina-trail",
            name: "Trans-Catalina Trail",
            region: "Catalina Island, CA",
            summary: "38.5 miles island crossing with beach camps, bison, and ferry logistics.",
            tripTypes: [.backpacking, .beach],
            monthFit: [3: .prime, 4: .prime, 5: .prime, 10: .prime, 11: .prime,
                       2: .shoulder, 6: .shoulder, 9: .shoulder, 12: .shoulder],
            kidFriendly: false,
            permitRequired: true,
            driveableHint: true,
            budgetTier: 2,
            whyNow: "Spring green hills or fall crowds-gone weather; summer is hot and booked out.",
            coordinate: Coordinate(latitude: 33.39, longitude: -118.42)
        ),

        Destination(
            id: "puerto-vallarta",
            name: "Puerto Vallarta — Zona Romántica",
            region: "Jalisco, Mexico",
            summary: "Walkable beach-town base with a free-spirited beach scene and great food.",
            tripTypes: [.beach, .familyResort],
            monthFit: [11: .prime, 12: .prime, 1: .prime, 2: .prime, 3: .prime, 4: .prime,
                       5: .shoulder, 10: .shoulder],
            kidFriendly: true,
            permitRequired: false,
            driveableHint: false,
            budgetTier: 2,
            whyNow: "Dry season: warm water, no humidity wall, everything open.",
            coordinate: Coordinate(latitude: 20.6, longitude: -105.24)
        ),

        Destination(
            id: "maui-wailea",
            name: "Maui — Wailea & Little Beach",
            region: "Maui, HI",
            summary: "Family-friendly Wailea base with Little Beach as the clothing-optional anchor.",
            tripTypes: [.beach, .familyResort],
            monthFit: [4: .prime, 5: .prime, 9: .prime, 10: .prime, 11: .prime,
                       1: .shoulder, 2: .shoulder, 3: .shoulder, 6: .shoulder, 12: .shoulder],
            kidFriendly: true,
            permitRequired: false,
            driveableHint: false,
            budgetTier: 3,
            whyNow: "Shoulder months dodge peak pricing while keeping the weather.",
            coordinate: Coordinate(latitude: 20.69, longitude: -156.44)
        ),

        Destination(
            id: "palm-springs",
            name: "Palm Springs",
            region: "Coachella Valley, CA",
            summary: "Mid-century desert resort weekend. Pools, mountains, easy drive.",
            tripTypes: [.familyResort, .roadTrip],
            monthFit: [11: .prime, 12: .prime, 1: .prime, 2: .prime, 3: .prime, 4: .prime,
                       10: .shoulder, 5: .shoulder],
            kidFriendly: true,
            permitRequired: false,
            driveableHint: true,
            budgetTier: 2,
            whyNow: "Pool weather without the 110° furnace — this is the window.",
            coordinate: Coordinate(latitude: 33.83, longitude: -116.55)
        ),

        Destination(
            id: "eastern-sierra-hot-springs",
            name: "Eastern Sierra Hot Springs",
            region: "Mammoth / Bridgeport, CA",
            summary: "Wild soaking circuit: Travertine, Wild Willy's, Hilltop, with alpine views.",
            tripTypes: [.hotSprings, .roadTrip],
            monthFit: [5: .prime, 6: .prime, 9: .prime, 10: .prime,
                       4: .shoulder, 7: .shoulder, 8: .shoulder, 11: .shoulder],
            kidFriendly: true,
            permitRequired: false,
            driveableHint: true,
            budgetTier: 1,
            whyNow: "Snow-free access roads plus cool air that makes the soak worth it.",
            coordinate: Coordinate(latitude: 37.65, longitude: -118.97)
        ),

        Destination(
            id: "green-valley-lake",
            name: "Green Valley Lake / Wrightwood",
            region: "San Bernardino Mtns, CA",
            summary: "Crowd-free yard snow with a toddler and infant. Skip the Big Bear circus.",
            tripTypes: [.snow, .roadTrip],
            monthFit: [1: .prime, 2: .prime, 12: .shoulder, 3: .shoulder],
            kidFriendly: true,
            permitRequired: false,
            driveableHint: true,
            budgetTier: 1,
            whyNow: "Mid-winter storm cycles mean reliable snow at cabin elevation.",
            coordinate: Coordinate(latitude: 34.24, longitude: -117.07)
        ),

        Destination(
            id: "envision-festival",
            name: "Envision Festival",
            region: "Uvita, Costa Rica",
            summary: "Jungle-meets-ocean transformational festival. Flow arts, music, surf.",
            tripTypes: [.festival, .beach],
            monthFit: [2: .prime, 3: .shoulder],
            kidFriendly: false,
            permitRequired: false,
            driveableHint: false,
            budgetTier: 3,
            whyNow: "It only happens in late February — dry season on the Pacific coast.",
            coordinate: Coordinate(latitude: 9.15, longitude: -83.73)
        ),

        Destination(
            id: "burning-man",
            name: "Burning Man",
            region: "Black Rock Desert, NV",
            summary: "The big one. Radical self-reliance, art, and dust in every possession you own.",
            tripTypes: [.festival, .roadTrip],
            monthFit: [8: .prime, 9: .prime],
            kidFriendly: false,
            permitRequired: true,
            driveableHint: true,
            budgetTier: 3,
            whyNow: "Burn week spans late August into early September. That's it, that's the window.",
            coordinate: Coordinate(latitude: 40.79, longitude: -119.2)
        )
    ]
}

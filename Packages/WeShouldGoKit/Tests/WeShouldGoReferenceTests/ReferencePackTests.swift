import Foundation
import Testing
@testable import WeShouldGoReference

@Suite("Reference pack")
struct ReferencePackTests {
    @Test("Packing templates decode with header and the spec's defaults")
    func packingTemplates() throws {
        let pack = try ReferencePack.packingTemplates()
        #expect(pack.header.version >= 1)
        #expect(pack.header.lastVerifiedDate != nil)
        let names = Set(pack.templates.map(\.name))
        #expect(names.isSuperset(of: ["Beach", "Snow", "Hut trek", "Road trip", "International", "Toddler"]))
        let scales = Set(pack.templates.flatMap(\.items).map(\.scale))
        #expect(scales.isSubset(of: ["fixed", "perDay", "perNight"]))
        #expect(Set(pack.templates.map(\.id)).count == pack.templates.count)
    }

    @Test("Airports and trusted traveler rules decode; every time zone is valid")
    func airportsAndRules() throws {
        let airports = try ReferencePack.airports()
        #expect(airports["SAN"]?.timeZoneID == "America/Los_Angeles")
        #expect(airports.values.allSatisfy { TimeZone(identifier: $0.timeZoneID) != nil })
        let rules = try ReferencePack.trustedTravelerRules().rules
        #expect(rules.rule(for: .globalEntry)?.gracePeriodMonths == 24)
    }

    @Test("Verify badge after 12 months")
    func verifyBadge() throws {
        let header = ReferenceHeader(version: 1, lastVerified: "2025-01-01", sources: [])
        let now = try #require(ReferenceHeader(version: 1, lastVerified: "2026-06-01", sources: []).lastVerifiedDate)
        #expect(header.needsVerification(now: now))
        #expect(!ReferenceHeader(version: 1, lastVerified: "2026-01-01", sources: []).needsVerification(now: now))
    }
}

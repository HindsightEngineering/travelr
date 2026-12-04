import Foundation
import WeShouldGoDomain

/// Every reference file carries a version, a last-verified date and its sources (spec §4a).
public struct ReferenceSource: Codable, Hashable, Sendable {
    public var title: String
    public var url: String
    public var publisher: String?
    public var year: Int?
}

public struct ReferenceHeader: Codable, Hashable, Sendable {
    public var version: Int
    /// yyyy-MM-dd
    public var lastVerified: String
    public var sources: [ReferenceSource]

    public var lastVerifiedDate: Date? {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .gmt
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: lastVerified)
    }

    /// Anything older than 12 months shows a "verify" badge.
    public func needsVerification(now: Date = .now) -> Bool {
        guard let date = lastVerifiedDate else { return true }
        return now.timeIntervalSince(date) > 365 * 24 * 3600
    }
}

public struct PackingTemplatePack: Codable, Sendable {
    public struct Template: Codable, Hashable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var symbol: String
        public var items: [Item]
    }

    public struct Item: Codable, Hashable, Sendable {
        public var name: String
        public var category: String
        public var quantity: Int
        /// "fixed" | "perDay" | "perNight"
        public var scale: String
    }

    public var header: ReferenceHeader
    public var templates: [Template]
}

public enum ReferencePackError: Error {
    case missingFile(String)
}

/// Loads bundled reference files. Newer versions published to the CloudKit public database
/// (spec §4a, Phase 4) override these when valid.
public enum ReferencePack {
    public static func url(for name: String) -> URL? {
        Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "reference")
    }

    public static func load<T: Decodable>(_ type: T.Type, named name: String) throws -> T {
        guard let url = url(for: name) else { throw ReferencePackError.missingFile(name) }
        return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
    }

    public static func packingTemplates() throws -> PackingTemplatePack {
        try load(PackingTemplatePack.self, named: "packing-templates")
    }

    private struct AirportsFile: Decodable {
        var header: ReferenceHeader
        var airports: [AirportInfo]
    }

    /// IATA → airport.
    public static func airports() throws -> [String: AirportInfo] {
        let file = try load(AirportsFile.self, named: "airports")
        return Dictionary(file.airports.map { ($0.iata, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private struct NonstopFile: Decodable {
        var header: ReferenceHeader
        var origins: [NonstopRouteTable.Origin]
    }

    public static func nonstopRoutes() throws -> (header: ReferenceHeader, table: NonstopRouteTable) {
        let file = try load(NonstopFile.self, named: "nonstop-routes")
        return (file.header, NonstopRouteTable(origins: file.origins))
    }

    private struct TrustedTravelerFile: Decodable {
        var header: ReferenceHeader
        var programs: [TrustedTravelerRule]
    }

    public static func trustedTravelerRules() throws -> (header: ReferenceHeader, rules: TrustedTravelerRuleSet) {
        let file = try load(TrustedTravelerFile.self, named: "trusted-traveler-rules")
        return (file.header, TrustedTravelerRuleSet(lastVerified: file.header.lastVerified, programs: file.programs))
    }
}

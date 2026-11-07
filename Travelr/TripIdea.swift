import Foundation
import SwiftData

/// A trip idea imported from the trip folder (or typed in by hand).
///
/// Every property has a default and nothing is marked unique, because the
/// app carries the CloudKit entitlement — SwiftData's CloudKit sync refuses
/// to load a model that breaks either rule.
@Model
final class TripIdea {
    var ideaID: String = UUID().uuidString
    var name: String = ""
    var region: String = ""
    var summary: String = ""
    var tripTypeRaw: [String] = []
    var primeMonths: [Int] = []
    var shoulderMonths: [Int] = []
    var kidFriendly: Bool = false
    var permitRequired: Bool = false
    var driveableHint: Bool = false
    var budgetTier: Int = 2
    var whyNow: String = ""
    var latitude: Double? = nil
    var longitude: Double? = nil

    /// The person's own notes — what the trip planner builds from.
    var notes: String = ""
    /// Practical tips from the trip planner.
    var planningTips: [String] = []
    /// Web pages the planner used (Claude + web search only).
    var sourceLinks: [String] = []

    /// Path relative to the trip folder; empty for ideas added by hand.
    var sourceFile: String = ""
    /// The import couldn't fill in everything the recommender needs (trip
    /// type or season), or Apple Intelligence wasn't available to read it.
    var needsReview: Bool = false
    /// Normalized "name|region", used to skip ideas already in the list.
    var dedupKey: String = ""
    var createdAt: Date = Date.now

    init(destination: Destination, sourceFile: String = "", needsReview: Bool = false) {
        self.sourceFile = sourceFile
        self.needsReview = needsReview
        self.createdAt = .now
        update(from: destination)
    }

    func update(from destination: Destination) {
        name = destination.name
        region = destination.region
        summary = destination.summary
        tripTypes = destination.tripTypes
        primeMonths = destination.monthFit.filter { $0.value == .prime }.keys.sorted()
        shoulderMonths = destination.monthFit.filter { $0.value == .shoulder }.keys.sorted()
        kidFriendly = destination.kidFriendly
        permitRequired = destination.permitRequired
        driveableHint = destination.driveableHint
        budgetTier = destination.budgetTier
        whyNow = destination.whyNow
        coordinate = destination.coordinate
        dedupKey = Self.dedupKey(name: name, region: region)
    }

    var tripTypes: [TripType] {
        get { tripTypeRaw.compactMap(TripType.init(rawValue:)) }
        set { tripTypeRaw = newValue.map(\.rawValue) }
    }

    var coordinate: Coordinate? {
        get {
            guard let latitude, let longitude else { return nil }
            return Coordinate(latitude: latitude, longitude: longitude)
        }
        set {
            latitude = newValue?.latitude
            longitude = newValue?.longitude
        }
    }

    /// The value type the recommendation engine ranks.
    var destination: Destination {
        Destination(id: ideaID,
                    name: name,
                    region: region,
                    summary: summary,
                    tripTypes: tripTypes,
                    monthFit: Destination.monthFit(prime: primeMonths,
                                                   shoulder: shoulderMonths),
                    kidFriendly: kidFriendly,
                    permitRequired: permitRequired,
                    driveableHint: driveableHint,
                    budgetTier: budgetTier,
                    whyNow: whyNow,
                    coordinate: coordinate)
    }

    nonisolated static func dedupKey(name: String, region: String) -> String {
        func clean(_ s: String) -> String {
            s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .filter { $0.isLetter || $0.isNumber }
        }
        return clean(name) + "|" + clean(region)
    }
}

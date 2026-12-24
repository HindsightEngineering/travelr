import Foundation

/// Repeatable UUIDs for records every device creates on its own (automatic reminders, built-in
/// packing templates, household settings). Two devices then make the *same* record, so sync merges
/// them instead of leaving duplicates.
public enum StableID {
    public static func uuid(_ name: String) -> UUID {
        // Two FNV-1a passes with different seeds; Hasher is seeded per launch, so it can't be used.
        func hash(_ seed: UInt64) -> UInt64 {
            name.utf8.reduce(seed) { ($0 ^ UInt64($1)) &* 0x0000_0100_0000_01B3 }
        }
        let high = hash(0xCBF2_9CE4_8422_2325), low = hash(0x9E37_79B9_7F4A_7C15)
        var bytes = (0..<8).map { UInt8(truncatingIfNeeded: high >> (56 - 8 * $0)) }
            + (0..<8).map { UInt8(truncatingIfNeeded: low >> (56 - 8 * $0)) }
        bytes[6] = (bytes[6] & 0x0F) | 0x80 // version 8: custom
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    /// `modifiedAt` for records seeded with defaults, so anything a person really edited wins a merge.
    public static let seededAt = Date(timeIntervalSince1970: 0)
}

/// Household and Travel ID records: no parent trip, but edits still need a timestamp for
/// last-writer-wins merging.
public protocol HouseholdRecord: AnyObject {
    var modifiedAt: Date { get set }
}

extension Traveler: HouseholdRecord {}
extension PackingTemplate: HouseholdRecord {}
extension HouseholdSettings: HouseholdRecord {}
extension TrustedTravelerProgram: HouseholdRecord {}
extension LoyaltyAccount: HouseholdRecord {}
extension PassportInfo: HouseholdRecord {}
extension RedressNumber: HouseholdRecord {}

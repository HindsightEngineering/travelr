import Foundation
import SwiftData

// Travel IDs live in their own store ("travel-ids", spec §4): never in a trip, never shared with
// extended family. Number fields are encrypted in CloudKit (Phase 2) and the local store file uses
// complete file protection. Reveal/copy requires Face ID or the passcode.

public enum TrustedTravelerKind: String, Codable, CaseIterable, Sendable {
    case globalEntry, tsaPreCheck, nexus, sentri, clear, other
}

public enum RenewalStatus: String, Codable, CaseIterable, Sendable {
    case active, renewalWindowOpen, renewalSubmitted, conditionallyApproved, interviewScheduled, approved, expired
}

public enum LoyaltyKind: String, Codable, CaseIterable, Sendable {
    case airline, hotel, carRental, other
}

@Model
public final class TrustedTravelerProgram {
    public var id: UUID = UUID()
    public var createdAt: Date = Date.now
    public var modifiedAt: Date = Date.now
    public var travelerID: UUID = UUID()

    public var programRaw: String = TrustedTravelerKind.globalEntry.rawValue
    /// PASSID / Known Traveler Number. Sensitive.
    public var memberNumber: String = ""
    /// Floating dates.
    public var issuedOn: Date?
    public var expiresOn: Date?
    public var renewalStatusRaw: String = RenewalStatus.active.rawValue
    public var statusChangedAt: Date?
    public var renewalSubmittedOn: Date?
    public var interviewAt: Date?
    public var interviewTimeZoneID: String = TimeZone.current.identifier
    public var interviewLocation: String = ""
    public var notes: String = ""

    public init(travelerID: UUID, program: TrustedTravelerKind) {
        self.travelerID = travelerID
        self.programRaw = program.rawValue
    }

    public var program: TrustedTravelerKind {
        get { TrustedTravelerKind(rawValue: programRaw) ?? .other }
        set { programRaw = newValue.rawValue }
    }

    public var renewalStatus: RenewalStatus {
        get { RenewalStatus(rawValue: renewalStatusRaw) ?? .active }
        set {
            if newValue.rawValue != renewalStatusRaw { statusChangedAt = .now }
            renewalStatusRaw = newValue.rawValue
            if newValue == .renewalSubmitted, renewalSubmittedOn == nil {
                renewalSubmittedOn = LocalDate.today().floatingDate
            }
        }
    }

    public var expiry: LocalDate? {
        get { expiresOn.map(LocalDate.init(floating:)) }
        set { expiresOn = newValue?.floatingDate }
    }
}

@Model
public final class LoyaltyAccount {
    public var id: UUID = UUID()
    public var createdAt: Date = Date.now
    public var modifiedAt: Date = Date.now
    public var travelerID: UUID = UUID()

    public var kindRaw: String = LoyaltyKind.airline.rawValue
    public var provider: String = ""
    public var programName: String = ""
    /// Airline IATA code, for matching to flights (e.g. "AS").
    public var iataCode: String = ""
    /// Sensitive.
    public var memberNumber: String = ""
    public var statusTier: String = ""
    public var statusExpiresOn: Date?
    public var pointsBalance: Int?
    public var balanceUpdatedAt: Date?
    public var companionPassExpiresOn: Date?
    /// No passwords are ever stored; this opens the site / Passwords app instead.
    public var websiteURL: String = ""
    public var notes: String = ""

    public init(travelerID: UUID, kind: LoyaltyKind = .airline, provider: String = "") {
        self.travelerID = travelerID
        self.kindRaw = kind.rawValue
        self.provider = provider
    }

    public var kind: LoyaltyKind {
        get { LoyaltyKind(rawValue: kindRaw) ?? .other }
        set { kindRaw = newValue.rawValue }
    }
}

@Model
public final class PassportInfo {
    public var id: UUID = UUID()
    public var createdAt: Date = Date.now
    public var modifiedAt: Date = Date.now
    public var travelerID: UUID = UUID()

    public var issuingCountry: String = "US"
    /// Optional and sensitive.
    public var number: String = ""
    public var issuedOn: Date?
    public var expiresOn: Date?

    public init(travelerID: UUID) {
        self.travelerID = travelerID
    }

    public var expiry: LocalDate? {
        get { expiresOn.map(LocalDate.init(floating:)) }
        set { expiresOn = newValue?.floatingDate }
    }
}

@Model
public final class RedressNumber {
    public var id: UUID = UUID()
    public var createdAt: Date = Date.now
    public var modifiedAt: Date = Date.now
    public var travelerID: UUID = UUID()
    /// Sensitive.
    public var number: String = ""

    public init(travelerID: UUID, number: String = "") {
        self.travelerID = travelerID
        self.number = number
    }
}

public enum SensitiveText {
    /// "•••••4821" — the last 4 only.
    public static func masked(_ value: String) -> String {
        guard !value.isEmpty else { return "" }
        let tail = value.suffix(4)
        return String(repeating: "•", count: max(3, min(6, value.count - tail.count))) + tail
    }
}

/// Expiry badge colours (spec §5.4): green > 12 months, amber ≤ 12 months, red ≤ 3 months or expired.
public enum ExpiryLevel: Sendable, Equatable {
    case ok, soon, urgent

    public init(expiry: LocalDate, today: LocalDate) {
        let days = today.days(until: expiry)
        if days <= 91 {
            self = .urgent
        } else if days <= 365 {
            self = .soon
        } else {
            self = .ok
        }
    }
}

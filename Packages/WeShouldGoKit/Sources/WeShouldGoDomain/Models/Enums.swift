import Foundation

// Enums are persisted as their raw strings (`…Raw` properties on the models) so predicates
// can filter on them and new cases never break decoding of older records.

public enum TripStatus: String, Codable, CaseIterable, Sendable {
    case idea, planning, booked, completed, cancelled
}

public enum TripSource: String, Codable, CaseIterable, Sendable {
    case manual, smartImport, brainstorm, eventDiscovery, duplicate
}

public enum TransportKind: String, Codable, CaseIterable, Sendable {
    case flight, drive, train, ferry, other
}

public enum LodgingKind: String, Codable, CaseIterable, Sendable {
    case hotel, airbnb, campsite, hut, family, other
}

public enum AmenityState: String, Codable, CaseIterable, Sendable {
    case unknown, yes, no, requested
}

public enum PlaceCategory: String, Codable, CaseIterable, Sendable {
    case food, playground, kidActivity, hike, beach, sight, restroom, fuel, other
}

/// Options are saved ideas, not stops. Only `planned` places appear in the itinerary.
public enum PlaceStatus: String, Codable, CaseIterable, Sendable {
    case option, planned, visited, skipped
}

public enum PlaceFoundVia: String, Codable, CaseIterable, Sendable {
    case manual, kidFinder, foodFinder, smartImport, brainstorm
}

public enum TriState: String, Codable, CaseIterable, Sendable {
    case unknown, yes, no
}

public enum AttachmentKind: String, Codable, CaseIterable, Sendable {
    case pdf, image, pkpass, other

    public static func from(fileExtension: String) -> AttachmentKind {
        switch fileExtension.lowercased() {
        case "pdf": .pdf
        case "png", "jpg", "jpeg", "heic", "gif", "tiff": .image
        case "pkpass": .pkpass
        default: .other
        }
    }
}

public enum ReminderKind: String, Codable, CaseIterable, Sendable {
    case checkIn, cancellationDeadline, bookBy, bookingChecklist, trustedTravelerRenewal,
         passportRenewal, loyaltyExpiry, creditExpiry, eventTickets, custom
}

/// How a template packing item scales with trip length.
public enum PackingScale: String, Codable, CaseIterable, Sendable {
    case fixed, perDay, perNight
}

public enum ChildNeed: String, Codable, CaseIterable, Sendable {
    case stroller, carSeat, crib, highChair, carrier
}

/// Small fixed palette for traveler dots and initials (never large fills, spec §8.1).
public enum TravelerColor: String, Codable, CaseIterable, Sendable {
    case blue, green, orange, pink, purple, teal, red, yellow
}

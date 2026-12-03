import Foundation
import SwiftData

@Model
public final class Traveler {
    public var id: UUID = UUID()
    public var createdAt: Date = Date.now
    public var modifiedAt: Date = Date.now

    public var name: String = ""
    public var colorRaw: String = TravelerColor.blue.rawValue
    /// Floating date. Adults may leave the year unknown (`birthYearKnown = false`).
    public var birthDate: Date?
    public var birthYearKnown: Bool = true
    public var defaultHomeAirport: String = ""
    public var seatPreference: String = ""
    public var mealPreference: String = ""
    public var notes: String = ""

    // Kids (spec §3, §6.13)
    public var napWindows: [TimeWindow] = []
    /// Minutes after midnight.
    public var bedtimeMinutes: Int?
    public var isCarNapper: Bool = false
    public var needsRaw: [String] = []
    public var carSeatType: String = ""
    public var driveBreakEveryMinutes: Int = 90
    public var sortOrder: Int = 0

    public init(name: String, color: TravelerColor = .blue, birthDate: LocalDate? = nil) {
        self.name = name
        self.colorRaw = color.rawValue
        self.birthDate = birthDate?.floatingDate
    }

    public var color: TravelerColor {
        get { TravelerColor(rawValue: colorRaw) ?? .blue }
        set { colorRaw = newValue.rawValue }
    }

    public var birthday: LocalDate? {
        get { birthDate.map(LocalDate.init(floating:)) }
        set { birthDate = newValue?.floatingDate }
    }

    public var needs: Set<ChildNeed> {
        get { Set(needsRaw.compactMap(ChildNeed.init(rawValue:))) }
        set { needsRaw = newValue.map(\.rawValue).sorted() }
    }

    public var initials: String {
        let parts = name.split(separator: " ").prefix(2)
        let letters = parts.compactMap(\.first).map(String.init).joined()
        return letters.isEmpty ? "?" : letters.uppercased()
    }

    public var info: TravelerInfo {
        TravelerInfo(
            id: id, name: name, birthday: birthYearKnown ? birthday : nil,
            napWindows: napWindows, bedtimeMinutes: bedtimeMinutes, isCarNapper: isCarNapper
        )
    }
}

/// Value copy of a traveler for pure rule functions (age math, assignment checks, overlays).
public struct TravelerInfo: Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var birthday: LocalDate?
    public var napWindows: [TimeWindow]
    public var bedtimeMinutes: Int?
    public var isCarNapper: Bool

    public init(
        id: UUID = UUID(), name: String, birthday: LocalDate? = nil,
        napWindows: [TimeWindow] = [], bedtimeMinutes: Int? = nil, isCarNapper: Bool = false
    ) {
        self.id = id
        self.name = name
        self.birthday = birthday
        self.napWindows = napWindows
        self.bedtimeMinutes = bedtimeMinutes
        self.isCarNapper = isCarNapper
    }

    /// Whole years on `date`; nil without a known birth date.
    public func age(on date: LocalDate) -> Int? {
        guard let birthday else { return nil }
        var years = date.year - birthday.year
        if (date.month, date.day) < (birthday.month, birthday.day) { years -= 1 }
        return max(0, years)
    }

    /// Travelers without a birth date are treated as adults.
    public func isChild(on date: LocalDate) -> Bool {
        (age(on: date) ?? 18) < 18
    }

    /// Airlines allow lap infants until the second birthday.
    public var lapInfantUntil: LocalDate? {
        guard let birthday else { return nil }
        return Self.sameDay(of: birthday, inYear: birthday.year + 2)
    }

    /// Feb 29 birthdays fall on Feb 28 in non-leap years.
    static func sameDay(of date: LocalDate, inYear year: Int) -> LocalDate {
        var candidate = LocalDate(year: year, month: date.month, day: date.day)
        if LocalDate(floating: candidate.floatingDate) != candidate {
            candidate = LocalDate(year: year, month: date.month, day: date.day - 1)
        }
        return candidate
    }
}

public struct TemplateItem: Hashable, Codable, Sendable {
    public var name: String
    public var category: String
    public var quantity: Int
    public var scale: PackingScale

    public init(name: String, category: String = "", quantity: Int = 1, scale: PackingScale = .fixed) {
        self.name = name
        self.category = category
        self.quantity = quantity
        self.scale = scale
    }

    /// Quantity for a trip of `days` days / `nights` nights.
    public func quantity(days: Int, nights: Int) -> Int {
        switch scale {
        case .fixed: quantity
        case .perDay: quantity * max(1, days)
        case .perNight: quantity * max(1, nights)
        }
    }
}

@Model
public final class PackingTemplate {
    public var id: UUID = UUID()
    public var createdAt: Date = Date.now
    public var modifiedAt: Date = Date.now

    public var name: String = ""
    public var symbolName: String = "checklist"
    public var items: [TemplateItem] = []
    /// Reference Pack template ID this was seeded from (nil for user-made templates).
    public var builtInID: String?
    public var sortOrder: Int = 0

    public init(name: String, symbolName: String = "checklist", items: [TemplateItem] = [], builtInID: String? = nil) {
        self.name = name
        self.symbolName = symbolName
        self.items = items
        self.builtInID = builtInID
    }
}

/// Household-wide settings (synced). Device-only settings live in UserDefaults.
@Model
public final class HouseholdSettings {
    public var id: UUID = UUID()
    public var createdAt: Date = Date.now
    public var modifiedAt: Date = Date.now

    public var homeAddress: String = ""
    public var homeLatitude: Double?
    public var homeLongitude: Double?
    public var homeAirports: [String] = []
    public var emergencyContactName: String = ""
    public var emergencyContactPhone: String = ""
    public var defaultExportCalendarID: String?
    public var hasCompletedOnboarding: Bool = false

    public init() {}
}

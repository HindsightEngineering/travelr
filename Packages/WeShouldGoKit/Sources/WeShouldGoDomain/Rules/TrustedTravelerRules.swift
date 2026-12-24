import Foundation

/// Per-program renewal rules, read from the Reference Pack (spec §4a, §6.11). CBP has changed these
/// before (the grace period was 6, then 18, now 24 months), so nothing here is hard-coded.
public struct TrustedTravelerRule: Codable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var termYears: Int
    public var expiresOnBirthday: Bool
    public var renewalWindowMonths: Int
    /// Benefits continue this long past expiry if renewal is submitted before expiry.
    public var gracePeriodMonths: Int
    public var nudgeMonthsBefore: [Int]
    public var finalWarningDaysBefore: Int
    public var renewURL: String

    public init(id: String, name: String, termYears: Int, expiresOnBirthday: Bool, renewalWindowMonths: Int,
                gracePeriodMonths: Int, nudgeMonthsBefore: [Int], finalWarningDaysBefore: Int, renewURL: String) {
        self.id = id
        self.name = name
        self.termYears = termYears
        self.expiresOnBirthday = expiresOnBirthday
        self.renewalWindowMonths = renewalWindowMonths
        self.gracePeriodMonths = gracePeriodMonths
        self.nudgeMonthsBefore = nudgeMonthsBefore
        self.finalWarningDaysBefore = finalWarningDaysBefore
        self.renewURL = renewURL
    }
}

public struct TrustedTravelerRuleSet: Codable, Sendable {
    public var lastVerified: String
    public var programs: [TrustedTravelerRule]

    public init(lastVerified: String, programs: [TrustedTravelerRule]) {
        self.lastVerified = lastVerified
        self.programs = programs
    }

    public func rule(for kind: TrustedTravelerKind) -> TrustedTravelerRule? {
        programs.first { $0.id == kind.rawValue }
    }
}

/// Value copy of a program membership for the pure engine.
public struct TrustedTravelerInfo: Sendable {
    public var id: UUID
    public var travelerID: UUID
    public var travelerName: String
    public var kind: TrustedTravelerKind
    public var expiresOn: LocalDate?
    public var status: RenewalStatus
    public var submittedOn: LocalDate?
    public var statusChangedAt: Date?
    public var interviewAt: Date?
    public var interviewLocation: String

    public init(id: UUID = UUID(), travelerID: UUID = UUID(), travelerName: String, kind: TrustedTravelerKind = .globalEntry,
                expiresOn: LocalDate?, status: RenewalStatus = .active, submittedOn: LocalDate? = nil,
                statusChangedAt: Date? = nil, interviewAt: Date? = nil, interviewLocation: String = "") {
        self.id = id
        self.travelerID = travelerID
        self.travelerName = travelerName
        self.kind = kind
        self.expiresOn = expiresOn
        self.status = status
        self.submittedOn = submittedOn
        self.statusChangedAt = statusChangedAt
        self.interviewAt = interviewAt
        self.interviewLocation = interviewLocation
    }

    public init(_ model: TrustedTravelerProgram, travelerName: String) {
        self.init(
            id: model.id, travelerID: model.travelerID, travelerName: travelerName, kind: model.program,
            expiresOn: model.expiry, status: model.renewalStatus,
            submittedOn: model.renewalSubmittedOn.map(LocalDate.init(floating:)),
            statusChangedAt: model.statusChangedAt, interviewAt: model.interviewAt, interviewLocation: model.interviewLocation
        )
    }
}

public enum TrustedTravelerEngine {
    /// Status as shown: stored status, upgraded to "window open" or "expired" by the calendar.
    public static func effectiveStatus(_ info: TrustedTravelerInfo, rule: TrustedTravelerRule, today: LocalDate) -> RenewalStatus {
        guard let expiry = info.expiresOn else { return info.status }
        switch info.status {
        case .active, .renewalWindowOpen:
            if today > expiry { return .expired }
            return today >= windowOpens(expiry: expiry, rule: rule) ? .renewalWindowOpen : .active
        default:
            return info.status
        }
    }

    public static func windowOpens(expiry: LocalDate, rule: TrustedTravelerRule) -> LocalDate {
        addMonths(-rule.renewalWindowMonths, to: expiry)
    }

    /// When benefits end if a renewal was submitted before expiry.
    public static func graceUntil(_ info: TrustedTravelerInfo, rule: TrustedTravelerRule) -> LocalDate? {
        guard let expiry = info.expiresOn, let submitted = info.submittedOn, submitted <= expiry, rule.gracePeriodMonths > 0,
              [.renewalSubmitted, .conditionallyApproved, .interviewScheduled].contains(info.status) else { return nil }
        return addMonths(rule.gracePeriodMonths, to: expiry)
    }

    /// Reminders for one membership (spec §6.11 schedule). Only future ones are returned.
    public static func reminders(
        _ info: TrustedTravelerInfo, rule: TrustedTravelerRule, now: Date,
        timeZone: TimeZone = .current, internationalTripStarts: [(tripID: UUID, title: String, start: LocalDate)] = []
    ) -> [PlannedReminder] {
        var result: [PlannedReminder] = []
        let name = info.travelerName
        let program = rule.name
        func at9(_ day: LocalDate) -> Date { day.date(atMinutes: 9 * 60, in: timeZone) }
        func add(_ key: String, _ fireAt: Date, _ message: String, sensitive: Bool = false, catchUp: Bool = false) {
            guard fireAt > now else { return }
            result.append(PlannedReminder(
                ruleKey: "ttp:\(info.id):\(key)", kind: .trustedTravelerRenewal, fireAt: fireAt, message: message,
                isTimeSensitive: sensitive, travelerID: info.travelerID, relatedRecordID: info.id, isCatchUp: catchUp
            ))
        }

        switch info.status {
        case .active, .renewalWindowOpen:
            guard let expiry = info.expiresOn else { return [] }
            add("window", at9(windowOpens(expiry: expiry, rule: rule)),
                String(localized: "You can renew \(name)'s \(program) now."))
            for months in rule.nudgeMonthsBefore where months < rule.renewalWindowMonths {
                add("nudge\(months)", at9(addMonths(-months, to: expiry)),
                    months == 1
                        ? String(localized: "\(name)'s \(program) expires in one month. Renew to avoid a gap.")
                        : String(localized: "\(name)'s \(program) expires in \(months) months. Renew to avoid a gap."))
            }
            let finalDay = expiry.adding(days: -rule.finalWarningDaysBefore)
            let deadline = Self.format(expiry)
            add("final", at9(finalDay),
                rule.gracePeriodMonths > 0
                    ? String(localized: "Submit \(name)'s \(program) renewal before \(deadline) to keep the grace period.")
                    : String(localized: "\(name)'s \(program) expires \(deadline)."),
                sensitive: true)

        case .renewalSubmitted, .conditionallyApproved, .interviewScheduled:
            if let grace = graceUntil(info, rule: rule), let expiry = info.expiresOn {
                for trip in internationalTripStarts where trip.start > expiry && trip.start <= grace {
                    add("proof:\(trip.tripID)", at9(trip.start.adding(days: -3)),
                        String(localized: "\(name)'s \(program) renewal is pending: carry proof of the pending renewal on \(trip.title)."))
                }
            }
            if info.status == .conditionallyApproved {
                let changed = info.statusChangedAt ?? now
                add("schedule", changed.addingTimeInterval(24 * 3600),
                    String(localized: "\(name) is conditionally approved: schedule the interview or use Enrollment on Arrival."),
                    catchUp: info.statusChangedAt == nil)
            }
            if info.status == .interviewScheduled, let interview = info.interviewAt {
                let place = info.interviewLocation.isEmpty ? "" : " · \(info.interviewLocation)"
                add("interview7", interview.addingTimeInterval(-7 * 24 * 3600),
                    String(localized: "\(name)'s \(program) interview is in a week\(place)."))
                add("interview1", interview.addingTimeInterval(-24 * 3600),
                    String(localized: "\(name)'s \(program) interview is tomorrow\(place)."))
            }

        case .approved:
            let changed = info.statusChangedAt ?? now
            add("newExpiry", changed.addingTimeInterval(24 * 3600),
                String(localized: "Enter \(name)'s new \(program) expiry date to restart renewal reminders."),
                catchUp: info.statusChangedAt == nil)

        case .expired:
            break
        }
        return result
    }

    static func addMonths(_ months: Int, to date: LocalDate) -> LocalDate {
        let calendar = Calendar.gregorian(in: .gmt)
        let shifted = calendar.date(byAdding: .month, value: months, to: date.floatingDate) ?? date.floatingDate
        return LocalDate(floating: shifted)
    }

    static func format(_ date: LocalDate) -> String {
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted)
        style.timeZone = .gmt
        return date.floatingDate.formatted(style)
    }
}

/// Passport and loyalty expiry reminders (spec §6.2).
public enum DocumentReminderRules {
    /// General renewal reminder 9 months before expiry, plus a warning when a passport expires within
    /// 6 months of an international trip's end.
    public static func passport(
        id: UUID, travelerID: UUID, travelerName: String, expiresOn: LocalDate?, now: Date,
        internationalTrips: [(tripID: UUID, title: String, start: LocalDate, end: LocalDate)], timeZone: TimeZone = .current
    ) -> [PlannedReminder] {
        guard let expiry = expiresOn else { return [] }
        var result: [PlannedReminder] = []
        let renewAt = TrustedTravelerEngine.addMonths(-9, to: expiry).date(atMinutes: 9 * 60, in: timeZone)
        if renewAt > now {
            result.append(PlannedReminder(
                ruleKey: "passport:\(id):renew", kind: .passportRenewal, fireAt: renewAt,
                message: String(localized: "\(travelerName)'s passport expires in 9 months. Time to renew."),
                travelerID: travelerID, relatedRecordID: id
            ))
        }
        for trip in internationalTrips where TrustedTravelerEngine.addMonths(-6, to: expiry) < trip.end {
            let ideal = trip.start.adding(days: -120).date(atMinutes: 9 * 60, in: timeZone)
            let isLate = ideal <= now
            let fireAt = isLate ? now.addingTimeInterval(3600) : ideal
            guard trip.start.date(atMinutes: 0, in: timeZone) > now else { continue }
            result.append(PlannedReminder(
                ruleKey: "passport:\(id):trip:\(trip.tripID)", kind: .passportRenewal, fireAt: fireAt,
                message: String(localized: "\(travelerName)'s passport expires within 6 months of \(trip.title). Many countries won't allow entry."),
                tripID: trip.tripID, travelerID: travelerID, relatedRecordID: id, isCatchUp: isLate
            ))
        }
        return result
    }

    /// Status / companion pass expiring: 60 days before.
    public static func loyalty(id: UUID, travelerID: UUID, travelerName: String, provider: String,
                               statusExpires: LocalDate?, companionExpires: LocalDate?, now: Date, timeZone: TimeZone = .current) -> [PlannedReminder] {
        var result: [PlannedReminder] = []
        if let statusExpires {
            let fireAt = statusExpires.adding(days: -60).date(atMinutes: 9 * 60, in: timeZone)
            if fireAt > now {
                result.append(PlannedReminder(
                    ruleKey: "loyalty:\(id):status", kind: .loyaltyExpiry, fireAt: fireAt,
                    message: String(localized: "\(travelerName)'s \(provider) status expires in 60 days."),
                    travelerID: travelerID, relatedRecordID: id
                ))
            }
        }
        if let companionExpires {
            let fireAt = companionExpires.adding(days: -60).date(atMinutes: 9 * 60, in: timeZone)
            if fireAt > now {
                result.append(PlannedReminder(
                    ruleKey: "loyalty:\(id):companion", kind: .loyaltyExpiry, fireAt: fireAt,
                    message: String(localized: "\(travelerName)'s \(provider) companion pass expires in 60 days."),
                    travelerID: travelerID, relatedRecordID: id
                ))
            }
        }
        return result
    }
}

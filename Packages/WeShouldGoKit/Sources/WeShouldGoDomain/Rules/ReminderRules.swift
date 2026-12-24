import Foundation

/// A reminder the rules want to exist. Stored as a `Reminder` record (keyed by `ruleKey`) so it
/// shows in the trip, syncs, and can be marked done.
public struct PlannedReminder: Hashable, Sendable {
    public var ruleKey: String
    public var kind: ReminderKind
    public var fireAt: Date
    /// Never includes ID numbers (spec §3).
    public var message: String
    public var isTimeSensitive: Bool
    public var tripID: UUID?
    public var travelerID: UUID?
    public var relatedRecordID: UUID?
    public var assigneeIDs: [UUID]
    /// The ideal time already passed, so `fireAt` is just "soon". An existing reminder keeps its
    /// time; otherwise every re-plan would push it back and it would never fire (or fire again).
    public var isCatchUp: Bool

    public init(
        ruleKey: String, kind: ReminderKind, fireAt: Date, message: String, isTimeSensitive: Bool = false,
        tripID: UUID? = nil, travelerID: UUID? = nil, relatedRecordID: UUID? = nil, assigneeIDs: [UUID] = [],
        isCatchUp: Bool = false
    ) {
        self.isCatchUp = isCatchUp
        self.ruleKey = ruleKey
        self.kind = kind
        self.fireAt = fireAt
        self.message = message
        self.isTimeSensitive = isTimeSensitive
        self.tripID = tripID
        self.travelerID = travelerID
        self.relatedRecordID = relatedRecordID
        self.assigneeIDs = assigneeIDs
    }
}

public struct ReminderPreferences: Sendable {
    public var disabledKinds: Set<ReminderKind>
    public var checkInLeadHours: Double
    public var cancellationLeadDays: Int

    public init(disabledKinds: Set<ReminderKind> = [], checkInLeadHours: Double = 24, cancellationLeadDays: Int = 2) {
        self.disabledKinds = disabledKinds
        self.checkInLeadHours = checkInLeadHours
        self.cancellationLeadDays = cancellationLeadDays
    }
}

/// Auto-created trip reminders (spec §6.2): check-in, free-cancellation deadline, booking checklist.
public enum TripReminderRules {
    public static func plan(for trip: Trip, preferences: ReminderPreferences = .init()) -> [PlannedReminder] {
        guard trip.status != .cancelled, trip.status != .completed else { return [] }
        var reminders: [PlannedReminder] = []

        for leg in trip.transports where leg.kind == .flight {
            guard let departAt = leg.departAt else { continue }
            let name = [leg.airline, leg.flightNumber].filter { !$0.isEmpty }.joined(separator: " ")
            let destination = leg.arriveAirport.isEmpty ? leg.arrivePlace.name : leg.arriveAirport
            if !preferences.disabledKinds.contains(.checkIn) {
                reminders.append(PlannedReminder(
                    ruleKey: "checkIn:\(leg.id)", kind: .checkIn,
                    fireAt: departAt.addingTimeInterval(-preferences.checkInLeadHours * 3600),
                    message: String(localized: "Check-in is open for \(name.isEmpty ? String(localized: "your flight") : name) to \(destination)."),
                    isTimeSensitive: true, tripID: trip.id, relatedRecordID: leg.id, assigneeIDs: leg.assigneeIDs
                ))
            }
            if !preferences.disabledKinds.contains(.bookingChecklist), !BookingChecklist.isComplete(leg, travelerIDs: leg.assigneeIDs.isEmpty ? trip.travelerIDs : leg.assigneeIDs) {
                reminders.append(PlannedReminder(
                    ruleKey: "checklist:\(leg.id)", kind: .bookingChecklist,
                    fireAt: departAt.addingTimeInterval(-72 * 3600),
                    message: String(localized: "Finish the booking checklist for \(name.isEmpty ? String(localized: "your flight") : name): Known Traveler and frequent flyer numbers, seats."),
                    tripID: trip.id, relatedRecordID: leg.id, assigneeIDs: leg.responsibleID.map { [$0] } ?? leg.assigneeIDs
                ))
            }
        }

        if !preferences.disabledKinds.contains(.cancellationDeadline) {
            for stay in trip.lodgings {
                guard let deadline = stay.freeCancellationUntil else { continue }
                var style = Date.FormatStyle(date: .abbreviated, time: .shortened)
                style.timeZone = stay.timeZone
                reminders.append(PlannedReminder(
                    ruleKey: "cancel:\(stay.id)", kind: .cancellationDeadline,
                    fireAt: deadline.addingTimeInterval(-Double(preferences.cancellationLeadDays) * 24 * 3600),
                    message: String(localized: "Free cancellation for \(stay.name) ends \(deadline.formatted(style))."),
                    tripID: trip.id, relatedRecordID: stay.id,
                    assigneeIDs: stay.responsibleID.map { [$0] } ?? stay.assigneeIDs
                ))
            }
        }
        return reminders
    }
}

/// Flight booking checklist (spec §6.11): per traveler, KTN added, frequent flyer added, seats.
public enum BookingChecklist {
    public enum Item: String, CaseIterable, Sendable {
        case ktn, frequentFlyer = "ff", seat
    }

    public static func key(_ travelerID: UUID, _ item: Item) -> String { "\(travelerID):\(item.rawValue)" }

    public static func isComplete(_ leg: Transport, travelerIDs: [UUID]) -> Bool {
        guard leg.kind == .flight else { return true }
        return travelerIDs.allSatisfy { id in
            Item.allCases.allSatisfy { leg.bookingChecklist[key(id, $0)] == true }
        }
    }

    public static func openCount(_ leg: Transport, travelerIDs: [UUID]) -> Int {
        travelerIDs.reduce(0) { total, id in
            total + Item.allCases.count(where: { leg.bookingChecklist[key(id, $0)] != true })
        }
    }
}

/// Value copy of a stored reminder for scheduling decisions.
public struct ReminderSnapshot: Hashable, Sendable, Identifiable {
    public var id: UUID
    public var fireAt: Date
    public var isDone: Bool
    public var assigneeIDs: [UUID]
    public var kind: ReminderKind

    public init(id: UUID, fireAt: Date, isDone: Bool, assigneeIDs: [UUID], kind: ReminderKind = .custom) {
        self.kind = kind
        self.id = id
        self.fireAt = fireAt
        self.isDone = isDone
        self.assigneeIDs = assigneeIDs
    }
}

/// iOS keeps at most 64 pending local notifications per app. Schedule only the soonest ~50,
/// leaving headroom, and only those meant for this device's "me" (spec §3, §6.22).
public enum ReminderSelection {
    public static let defaultLimit = 50

    /// `disabledKinds` is this device's choice, so it filters here. It must not change the synced
    /// records: two devices with different switches would keep deleting and re-creating them.
    public static func toSchedule(
        _ reminders: [ReminderSnapshot], now: Date, me: UUID?, disabledKinds: Set<ReminderKind> = [], limit: Int = defaultLimit
    ) -> [ReminderSnapshot] {
        reminders
            .filter { !$0.isDone && $0.fireAt > now && !disabledKinds.contains($0.kind) }
            .filter { reminder in
                guard let me else { return true }
                return reminder.assigneeIDs.isEmpty || reminder.assigneeIDs.contains(me)
            }
            .sorted { ($0.fireAt, $0.id.uuidString) < ($1.fireAt, $1.id.uuidString) }
            .prefix(limit)
            .map { $0 }
    }
}

extension Repository {
    /// Upserts automatic reminders by `ruleKey` and removes ones the rules no longer want.
    /// Custom reminders are never touched. Returns true if anything changed.
    @discardableResult
    public func reconcileAutomaticReminders(_ planned: [PlannedReminder], scope: [Reminder], trip: Trip? = nil) -> Bool {
        var changed = false
        // One reminder per rule. Extras come from two devices planning before they synced.
        var existing: [String: Reminder] = [:]
        for reminder in scope.filter(\.isAutomatic).sorted(by: { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }) {
            guard let key = reminder.ruleKey else { continue }
            if let kept = existing[key] {
                if reminder.isDone, !kept.isDone { kept.isDone = true }
                context.delete(reminder)
                changed = true
            } else {
                existing[key] = reminder
            }
        }
        let wanted = Dictionary(planned.map { ($0.ruleKey, $0) }, uniquingKeysWith: { first, _ in first })

        for (key, reminder) in existing where wanted[key] == nil {
            context.delete(reminder)
            changed = true
        }
        for (key, plan) in wanted {
            let reminder: Reminder
            if let found = existing[key] {
                reminder = found
            } else {
                reminder = Reminder(kind: plan.kind, fireAt: plan.fireAt, message: plan.message)
                reminder.isAutomatic = true
                reminder.ruleKey = key
                reminder.id = StableID.uuid("reminder:\(key)")
                context.insert(reminder)
                reminder.trip = trip
                changed = true
            }
            if Self.shouldMove(reminder, to: plan) { reminder.fireAt = plan.fireAt; changed = true }
            if reminder.message != plan.message { reminder.message = plan.message; changed = true }
            if reminder.isTimeSensitive != plan.isTimeSensitive { reminder.isTimeSensitive = plan.isTimeSensitive; changed = true }
            if reminder.assigneeIDs != plan.assigneeIDs { reminder.assigneeIDs = plan.assigneeIDs; changed = true }
            if reminder.travelerID != plan.travelerID { reminder.travelerID = plan.travelerID; changed = true }
            if reminder.relatedRecordID != plan.relatedRecordID { reminder.relatedRecordID = plan.relatedRecordID; changed = true }
        }
        return changed
    }

    /// Document reminders mean "9 AM that day" wherever the device is. Two family members in
    /// different time zones would otherwise keep correcting each other through iCloud.
    private static func shouldMove(_ reminder: Reminder, to plan: PlannedReminder) -> Bool {
        if plan.isCatchUp, reminder.fireAt <= plan.fireAt { return false }
        let difference = abs(reminder.fireAt.timeIntervalSince(plan.fireAt))
        switch plan.kind {
        case .trustedTravelerRenewal, .passportRenewal, .loyaltyExpiry: return difference >= 20 * 3600
        default: return difference > 0
        }
    }
}
